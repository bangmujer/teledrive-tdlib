import Foundation
import UIKit
import TDLibFramework

/// Klien TDLib JSON langsung (tanpa backend).
/// Semua request memakai "@extra" untuk mencocokkan respons.
@MainActor
final class TDClient: ObservableObject {
    @Published var stage: AuthStage = .needsApiCredentials
    @Published var topics: [DriveTopic] = []
    @Published var files: [DriveFile] = []
    @Published var isLoadingFiles = false
    @Published var statusText = ""
    @Published var errorText: String?
    @Published var transfers: [TransferItem] = []
    @Published var connectionText = "Menghubungkan…"
    @Published var isConnected = false

    private(set) var storageChatId: Int64 = 0
    private var clientId: Int32 = 0
    private var pending: [String: CheckedContinuation<TDObject, Error>] = [:]
    private var receiveThread: Thread?
    private var started = false

    // API ID/Hash disimpan di Keychain HP ini saja, tidak pernah masuk repo.
    private var apiId: Int { Int(SecureStore.get("td_api_id") ?? "") ?? 0 }
    private var apiHash: String { SecureStore.get("td_api_hash") ?? "" }
    var hasApiCredentials: Bool { apiId > 0 && !apiHash.isEmpty }

    init() {
        migrateCredentialsFromDefaults()
        if hasApiCredentials {
            stage = .starting
            start()
        }
    }

    func saveApiCredentials(id: String, hash: String) {
        let trimmedId = id.trimmingCharacters(in: .whitespaces)
        let trimmedHash = hash.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmedId), value > 0, !trimmedHash.isEmpty else {
            errorText = "API ID harus angka dan API Hash tidak boleh kosong."
            return
        }
        SecureStore.set(String(value), forKey: "td_api_id")
        SecureStore.set(trimmedHash, forKey: "td_api_hash")
        errorText = nil
        stage = .starting
        start()
    }

    func resetApiCredentials() {
        SecureStore.remove("td_api_id")
        SecureStore.remove("td_api_hash")
        stage = .needsApiCredentials
    }

    /// Versi awal menyimpan kredensial di UserDefaults; pindahkan ke
    /// Keychain sekali lalu hapus salinan lamanya.
    private func migrateCredentialsFromDefaults() {
        let oldId = UserDefaults.standard.integer(forKey: "td_api_id")
        let oldHash = UserDefaults.standard.string(forKey: "td_api_hash") ?? ""
        if oldId > 0, !oldHash.isEmpty, SecureStore.get("td_api_hash") == nil {
            SecureStore.set(String(oldId), forKey: "td_api_id")
            SecureStore.set(oldHash, forKey: "td_api_hash")
        }
        UserDefaults.standard.removeObject(forKey: "td_api_id")
        UserDefaults.standard.removeObject(forKey: "td_api_hash")
    }

    /// Mulai ulang client setelah sesi ditutup (mis. habis logout).
    func restart() {
        guard stage == .closed else { return }
        stage = hasApiCredentials ? .starting : .needsApiCredentials
        if hasApiCredentials { start() }
    }

    // MARK: - Lifecycle

    private func start() {
        guard !started else { return }
        started = true
        // Verbosity log rendah supaya tidak membanjiri console.
        _ = td_execute(#"{"@type":"setLogVerbosityLevel","new_verbosity_level":1}"#)
        clientId = td_create_client_id()
        // td_receive tidak boleh dipanggil bersamaan dari dua thread;
        // thread penerima dibuat sekali dan dipakai ulang setelah restart.
        guard receiveThread == nil else { return }
        let thread = Thread { [weak self] in
            while true {
                guard let raw = td_receive(1.0) else { continue }
                let text = String(cString: raw)
                guard let data = text.data(using: .utf8),
                      let object = (try? JSONSerialization.jsonObject(with: data)) as? TDObject
                else { continue }
                Task { @MainActor [weak self] in
                    self?.handle(object)
                }
            }
        }
        thread.name = "tdlib-receive"
        thread.start()
        receiveThread = thread
    }

    private func handle(_ object: TDObject) {
        if let extra = object["@extra"] as? String, let continuation = pending.removeValue(forKey: extra) {
            if object.tdType == "error" {
                continuation.resume(throwing: TDError(message: friendly(object.str("message"))))
            } else {
                continuation.resume(returning: object)
            }
            return
        }
        switch object.tdType {
        case "updateAuthorizationState":
            if let state = object.obj("authorization_state") {
                handleAuthState(state)
            }
        case "updateFile":
            if let file = object.obj("file") {
                applyFileUpdate(file)
            }
        case "updateNewMessage":
            if let message = object.obj("message"), message.int64("chat_id") == storageChatId,
               let parsed = parseFile(message: message) {
                if !files.contains(where: { $0.id == parsed.id }) {
                    files.insert(parsed, at: 0)
                }
            }
        case "updateConnectionState":
            if let state = object.obj("state") {
                switch state.tdType {
                case "connectionStateReady":
                    isConnected = true
                    connectionText = "Terhubung"
                case "connectionStateConnecting", "connectionStateConnectingToProxy":
                    isConnected = false
                    connectionText = "Menghubungkan…"
                case "connectionStateUpdating":
                    isConnected = false
                    connectionText = "Memperbarui…"
                case "connectionStateWaitingForNetwork":
                    isConnected = false
                    connectionText = "Menunggu jaringan"
                default:
                    isConnected = false
                    connectionText = "Tidak terhubung"
                }
            }
        case "updateDeleteMessages":
            if object.int64("chat_id") == storageChatId {
                let ids = (object["message_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
                files.removeAll { ids.contains($0.id) }
            }
        default:
            break
        }
    }

    private func handleAuthState(_ state: TDObject) {
        switch state.tdType {
        case "authorizationStateWaitTdlibParameters":
            Task { await sendTdlibParameters() }
        case "authorizationStateWaitPhoneNumber":
            stage = .waitPhone
        case "authorizationStateWaitCode":
            let info = state.obj("code_info")
            let hint = info?.str("phone_number") ?? ""
            stage = .waitCode(hint: hint)
        case "authorizationStateWaitPassword":
            stage = .waitPassword(hint: state.str("password_hint"))
        case "authorizationStateReady":
            stage = .ready
            Task { await loadStorage() }
        case "authorizationStateClosed":
            stage = .closed
            started = false
        case "authorizationStateWaitOtherDeviceConfirmation":
            stage = .unsupported("Konfirmasi login dari perangkat Telegram lain: \(state.str("link"))")
        default:
            stage = .unsupported("Status login belum didukung: \(state.tdType)")
        }
    }

    private func sendTdlibParameters() async {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let base = support.appendingPathComponent("tdlib", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: base.path)
        do {
            _ = try await request([
                "@type": "setTdlibParameters",
                "use_test_dc": false,
                "database_directory": base.appendingPathComponent("db").path,
                "files_directory": base.appendingPathComponent("files").path,
                "database_encryption_key": SecureStore.databaseEncryptionKey(),
                "use_file_database": true,
                "use_chat_info_database": true,
                "use_message_database": true,
                "use_secret_chats": false,
                "api_id": apiId,
                "api_hash": apiHash,
                "system_language_code": "id",
                "device_model": UIDevice.current.model,
                "system_version": UIDevice.current.systemVersion,
                "application_version": "0.2.0",
            ])
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: - Request plumbing

    @discardableResult
    func request(_ payload: TDObject) async throws -> TDObject {
        var body = payload
        let extra = UUID().uuidString
        body["@extra"] = extra
        let data = try JSONSerialization.data(withJSONObject: body)
        let text = String(decoding: data, as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            pending[extra] = continuation
            td_send(clientId, text)
        }
    }

    func sendPhone(_ phone: String) async {
        await run {
            _ = try await request([
                "@type": "setAuthenticationPhoneNumber",
                "phone_number": phone.trimmingCharacters(in: .whitespaces),
                "settings": [
                    "@type": "phoneNumberAuthenticationSettings",
                    "allow_flash_call": false,
                    "allow_missed_call": false,
                    "is_current_phone_number": true,
                    "has_unknown_phone_number": false,
                    "allow_sms_retriever_api": false,
                ],
            ])
        }
    }

    func sendCode(_ code: String) async {
        await run {
            _ = try await request(["@type": "checkAuthenticationCode",
                                   "code": code.trimmingCharacters(in: .whitespaces)])
        }
    }

    func sendPassword(_ password: String) async {
        await run {
            _ = try await request(["@type": "checkAuthenticationPassword", "password": password])
        }
    }

    /// Logout TDLib menghapus sesi + database lokal; file di grup Telegram
    /// tidak ikut terhapus. API ID/Hash tetap di Keychain kecuali diminta hapus.
    func logout(removeCredentials: Bool = false) async {
        await run { _ = try await request(["@type": "logOut"]) }
        files = []
        topics = []
        transfers = []
        storageChatId = 0
        statusText = ""
        clearStagingUploads()
        if removeCredentials {
            SecureStore.remove("td_api_id")
            SecureStore.remove("td_api_hash")
            SecureStore.remove("td_db_key")
        }
    }

    /// Bersihkan cache unduhan lewat TDLib + folder staging upload.
    /// File di Telegram tidak terpengaruh; yang sudah terdownload bisa
    /// diunduh ulang.
    func clearCache() async {
        clearStagingUploads()
        await run {
            _ = try await request([
                "@type": "optimizeStorage",
                "size": 0,
                "ttl": 0,
                "count": 0,
                "immunity_delay": 0,
                "file_types": [Any](),
                "chat_ids": [Any](),
                "exclude_chat_ids": [Any](),
                "return_deleted_file_statistics": false,
                "chat_limit": 0,
            ])
            for index in files.indices {
                files[index].localPath = nil
                files[index].downloadProgress = nil
            }
            statusText = "Cache dibersihkan."
        }
    }

    private func clearStagingUploads() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let staging = support.appendingPathComponent("uploads", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
    }

    private func run(_ work: () async throws -> Void) async {
        errorText = nil
        do { try await work() } catch { errorText = error.localizedDescription }
    }

    // MARK: - Storage chat

    func loadStorage() async {
        isLoadingFiles = true
        statusText = "Mencari grup TeleDrive Storage…"
        defer { isLoadingFiles = false }
        do {
            storageChatId = try await findStorageChat()
            guard storageChatId != 0 else {
                errorText = "Grup \"TeleDrive Storage\" tidak ketemu di akun ini. Buat grup privat dengan topics dulu, atau periksa nama grupnya persis."
                statusText = ""
                return
            }
            await loadTopics()
            try await loadFiles()
            statusText = ""
        } catch {
            errorText = error.localizedDescription
            statusText = ""
        }
    }

    private func findStorageChat() async throws -> Int64 {
        // Muat daftar chat utama dulu, lalu cari berdasarkan nama.
        _ = try? await request(["@type": "loadChats",
                                "chat_list": ["@type": "chatListMain"], "limit": 100])
        let searched = try await request(["@type": "searchChats",
                                          "query": "TeleDrive Storage", "limit": 20])
        var ids = (searched["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
        if ids.isEmpty {
            let main = try await request(["@type": "getChats",
                                          "chat_list": ["@type": "chatListMain"], "limit": 100])
            ids = (main["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
        }
        for id in ids {
            if let chat = try? await request(["@type": "getChat", "chat_id": id]),
               chat.str("title") == "TeleDrive Storage" {
                return id
            }
        }
        return 0
    }

    private func loadTopics() async {
        var result: [DriveTopic] = [DriveTopic(id: 0, name: "General", isGeneral: true)]
        if let response = try? await request([
            "@type": "getForumTopics",
            "chat_id": storageChatId,
            "query": "",
            "icon_custom_emoji_id": 0,
            "exclude_open": false,
            "exclude_closed": false,
            "offset_date": 0,
            "offset_message_id": 0,
            "offset_forum_topic_id": 0,
            "limit": 100,
        ]) {
            for topic in response.arr("topics") {
                guard let info = topic.obj("info") else { continue }
                let topicId = info.int("forum_topic_id")
                if info.bool("is_general") {
                    result[0] = DriveTopic(id: topicId, name: info.str("name").isEmpty ? "General" : info.str("name"), isGeneral: true)
                } else if !result.contains(where: { $0.id == topicId }) {
                    result.append(DriveTopic(id: topicId, name: info.str("name"), isGeneral: false))
                }
            }
        }
        topics = result
    }

    func loadFiles() async throws {
        statusText = "Memuat daftar file…"
        var collected: [DriveFile] = []
        var fromMessageId: Int64 = 0
        // Ambil history bertahap; berhenti saat halaman kosong / berulang.
        for _ in 0..<20 {
            let page = try await request([
                "@type": "getChatHistory",
                "chat_id": storageChatId,
                "from_message_id": fromMessageId,
                "offset": 0,
                "limit": 100,
                "only_local": false,
            ])
            let messages = page.arr("messages")
            if messages.isEmpty { break }
            for message in messages {
                if let file = parseFile(message: message),
                   !collected.contains(where: { $0.id == file.id }) {
                    collected.append(file)
                }
            }
            let lastId = messages.last?.int64("id") ?? 0
            if lastId == 0 || lastId == fromMessageId { break }
            fromMessageId = lastId
            if messages.count < 2 { break }
        }
        files = collected.sorted { $0.date > $1.date }
    }

    private func parseFile(message: TDObject) -> DriveFile? {
        guard let content = message.obj("content") else { return nil }
        let contentType = content.tdType
        var name = ""
        var mime = ""
        var fileObject: TDObject?

        switch contentType {
        case "messageDocument":
            guard let doc = content.obj("document") else { return nil }
            name = doc.str("file_name")
            mime = doc.str("mime_type")
            fileObject = doc.obj("document")
        case "messagePhoto":
            guard let photo = content.obj("photo"),
                  let largest = photo.arr("sizes").last else { return nil }
            name = "Foto \(message.int("date")).jpg"
            mime = "image/jpeg"
            fileObject = largest.obj("photo")
        case "messageVideo":
            guard let video = content.obj("video") else { return nil }
            name = video.str("file_name").isEmpty ? "Video \(message.int("date")).mp4" : video.str("file_name")
            mime = video.str("mime_type")
            fileObject = video.obj("video")
        case "messageAudio":
            guard let audio = content.obj("audio") else { return nil }
            name = audio.str("file_name").isEmpty ? "\(audio.str("title")).mp3" : audio.str("file_name")
            mime = audio.str("mime_type")
            fileObject = audio.obj("audio")
        case "messageAnimation":
            guard let animation = content.obj("animation") else { return nil }
            name = animation.str("file_name").isEmpty ? "Animasi \(message.int("date")).mp4" : animation.str("file_name")
            mime = animation.str("mime_type")
            fileObject = animation.obj("animation")
        case "messageVoiceNote":
            guard let voice = content.obj("voice_note") else { return nil }
            name = "Voice \(message.int("date")).ogg"
            mime = voice.str("mime_type")
            fileObject = voice.obj("voice")
        default:
            return nil
        }
        guard let fileObject else { return nil }
        let local = fileObject.obj("local")
        let topic = message.obj("topic_id")
        let topicId = topic?.tdType == "messageTopicForum" ? (topic?.int("forum_topic_id") ?? 0) : 0
        return DriveFile(
            id: message.int64("id"),
            fileId: fileObject.int("id"),
            name: name.isEmpty ? "File \(message.int64("id"))" : name,
            size: fileObject.int64("size"),
            mimeType: mime,
            date: Date(timeIntervalSince1970: TimeInterval(message.int("date"))),
            topicId: topicId,
            category: categoryFor(name: name, mimeType: mime, contentType: contentType),
            localPath: local?.bool("is_downloading_completed") == true ? local?.str("path") : nil,
            downloadProgress: nil
        )
    }

    // MARK: - Download / upload / delete

    func download(_ file: DriveFile) async {
        let transferId = UUID()
        transfers.insert(TransferItem(id: transferId, kind: .download, name: file.name,
                                      size: file.size, state: .running, progress: 0, detail: ""),
                         at: 0)
        do {
            let response = try await request([
                "@type": "downloadFile",
                "file_id": file.fileId,
                "priority": 16,
                "offset": 0,
                "limit": 0,
                "synchronous": true,
            ])
            applyFileUpdate(response)
            finishTransfer(transferId, state: .done, detail: "")
        } catch {
            finishTransfer(transferId, state: .failed, detail: error.localizedDescription)
            errorText = error.localizedDescription
        }
    }

    func cancelDownload(_ file: DriveFile) async {
        await run {
            _ = try await request([
                "@type": "cancelDownloadFile",
                "file_id": file.fileId,
                "only_if_pending": false,
            ])
            if let index = files.firstIndex(where: { $0.id == file.id }) {
                files[index].downloadProgress = nil
            }
        }
    }

    private func finishTransfer(_ id: UUID, state: TransferItem.State, detail: String) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[index].state = state
        transfers[index].detail = detail
        if state == .done { transfers[index].progress = 1 }
    }

    func clearFinishedTransfers() {
        transfers.removeAll { $0.state == .done || $0.state == .failed || $0.state == .cancelled }
    }

    private func applyFileUpdate(_ file: TDObject) {
        let fileId = file.int("id")
        guard let index = files.firstIndex(where: { $0.fileId == fileId }) else { return }
        let local = file.obj("local")
        if local?.bool("is_downloading_completed") == true {
            files[index].localPath = local?.str("path")
            files[index].downloadProgress = nil
        } else if local?.bool("is_downloading_active") == true, files[index].size > 0 {
            let done = Double(local?.int64("downloaded_size") ?? 0)
            let progress = min(done / Double(files[index].size), 1)
            files[index].downloadProgress = progress
            if let tIndex = transfers.firstIndex(where: {
                $0.kind == .download && $0.state == .running && $0.name == files[index].name
            }) {
                transfers[tIndex].progress = progress
            }
        }
    }

    /// Antrean upload: satu per satu supaya tidak kena flood wait.
    func enqueueUploads(_ urls: [URL], topic: DriveTopic?) async {
        for url in urls {
            await upload(fileURL: url, topic: topic)
        }
    }

    func upload(fileURL: URL, topic: DriveTopic?) async {
        let transferId = UUID()
        let accessedSize = fileURL.startAccessingSecurityScopedResource()
        let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if accessedSize { fileURL.stopAccessingSecurityScopedResource() }
        transfers.insert(TransferItem(id: transferId, kind: .upload,
                                      name: fileURL.lastPathComponent,
                                      size: Int64(fileSize), state: .running,
                                      progress: nil, detail: ""), at: 0)
        // Batas Telegram 2 GB dan file kosong ditolak sebelum dikirim.
        if fileSize == 0 {
            finishTransfer(transferId, state: .failed, detail: "File kosong.")
            errorText = "File kosong tidak bisa diupload."
            return
        }
        if fileSize > 2_000_000_000 {
            finishTransfer(transferId, state: .failed, detail: "Melebihi batas 2 GB Telegram.")
            errorText = "File melebihi batas 2 GB Telegram."
            return
        }
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
        // Salin ke folder app supaya TDLib bisa membacanya selama upload.
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let staging = support.appendingPathComponent("uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let destination = staging.appendingPathComponent(fileURL.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.copyItem(at: fileURL, to: destination)
        } catch {
            finishTransfer(transferId, state: .failed, detail: "Gagal menyiapkan file.")
            errorText = "Gagal menyiapkan file: \(error.localizedDescription)"
            return
        }
        var payload: TDObject = [
            "@type": "sendMessage",
            "chat_id": storageChatId,
            "input_message_content": [
                "@type": "inputMessageDocument",
                "document": [
                    "@type": "inputDocument",
                    "document": ["@type": "inputFileLocal", "path": destination.path],
                    "disable_content_type_detection": false,
                ],
                "caption": ["@type": "formattedText", "text": "", "entities": [Any]()],
            ],
        ]
        if let topic, !topic.isGeneral {
            payload["topic_id"] = ["@type": "messageTopicForum", "forum_topic_id": topic.id]
        }
        do {
            _ = try await request(payload)
            finishTransfer(transferId, state: .done, detail: "")
            statusText = "Upload terkirim."
        } catch {
            finishTransfer(transferId, state: .failed, detail: error.localizedDescription)
            errorText = error.localizedDescription
        }
    }

    func delete(_ file: DriveFile) async {
        await run {
            _ = try await request([
                "@type": "deleteMessages",
                "chat_id": storageChatId,
                "message_ids": [file.id],
                "revoke": true,
            ])
            files.removeAll { $0.id == file.id }
        }
    }

    private func friendly(_ message: String) -> String {
        switch message {
        case "PHONE_NUMBER_INVALID": return "Nomor HP tidak valid. Pakai format internasional, contoh +62812…"
        case "PHONE_CODE_INVALID": return "Kode OTP salah."
        case "PHONE_CODE_EXPIRED": return "Kode OTP sudah kedaluwarsa, minta kode baru."
        case "PASSWORD_HASH_INVALID": return "Password 2FA salah."
        case "API_ID_INVALID": return "API ID / API Hash tidak valid. Periksa lagi dari my.telegram.org."
        default:
            // FLOOD_WAIT_<detik>: hormati waktu tunggu Telegram, jangan retry agresif.
            if message.hasPrefix("FLOOD_WAIT_"),
               let seconds = Int(message.dropFirst("FLOOD_WAIT_".count)) {
                return "Telegram membatasi sementara (flood wait). Coba lagi dalam \(seconds) detik."
            }
            return message
        }
    }
}
