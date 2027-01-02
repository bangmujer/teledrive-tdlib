import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#endif
import TDLibFramework

/// Klien TDLib JSON langsung (tanpa backend).
/// Semua request memakai "@extra" untuk mencocokkan respons.
@MainActor
final class TDClient: ObservableObject {
    static var deviceModel: String {
        #if os(iOS)
        return UIDevice.current.model
        #else
        return "Mac"
        #endif
    }
    static var systemVersion: String {
        #if os(iOS)
        return UIDevice.current.systemVersion
        #else
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        #endif
    }
    @Published var stage: AuthStage = .needsApiCredentials
    @Published var topics: [DriveTopic] = []
    @Published var files: [DriveFile] = []
    @Published var isLoadingFiles = false
    @Published var statusText = ""
    @Published var errorText: String?
    @Published var transfers: [TransferItem] = []
    @Published var connectionText = "Menghubungkan…"
    @Published var isConnected = false
    @Published var favorites: Set<Int64> = []
    @Published var aliases: [Int64: String] = [:]
    @Published var trashIds: Set<Int64> = []
    @Published var recent: [Int64: Date] = [:]
    @Published var folders: [VirtualFolder] = []
    @Published var keepOffline: Set<Int64> = []
    @Published var candidateGroups: [StorageCandidate] = []
    @Published var storageChatTitle = "TeleDrive Storage"
    @Published var isSettingUpStorage = false
    @Published var isSavedMessagesStorage = false
    @Published var storageWarning = ""
    @Published var storageCanDelete = true
    @Published var storageRole = "Owner"
    @Published var managedIds: Set<Int64> = []
    @Published var profileName = ""
    @Published var profileUsername = ""
    @Published var profilePhone = ""
    @Published var profileUserId: Int64 = 0
    @Published var activeSessionCount = -1
    @Published var profilePhotoPath: String?

    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
    var totalSizeText: String {
        ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
    }
    var maskedPhone: String {
        let digits = profilePhone.filter { $0.isNumber }
        guard digits.count > 6 else { return profilePhone.isEmpty ? "-" : "••••" }
        return "+\(digits.prefix(2)) •••• •••• \(digits.suffix(4))"
    }
    var maskedApiId: String {
        let id = SecureStore.get("td_api_id") ?? ""
        guard id.count > 4 else { return id.isEmpty ? "Belum diatur" : "••••" }
        return "•••••\(id.suffix(4))"
    }
    var profileInitials: String {
        let parts = profileName.split(separator: " ").prefix(2)
        let initials = parts.compactMap { $0.first }.map(String.init).joined()
        return initials.isEmpty ? "T" : initials.uppercased()
    }

    func loadProfile() async {
        if let me = try? await request(["@type": "getMe"]) {
            profileUserId = me.int64("id")
            profileName = [me.str("first_name"), me.str("last_name")]
                .filter { !$0.isEmpty }.joined(separator: " ")
            let usernames = me.obj("usernames")?["active_usernames"] as? [String] ?? []
            profileUsername = usernames.first ?? me.str("username")
            profilePhone = me.str("phone_number")
            if let photo = me.obj("profile_photo"),
               let small = photo.obj("small") {
                let local = small.obj("local")
                if local?.bool("is_downloading_completed") == true {
                    profilePhotoPath = local?.str("path")
                } else if let downloaded = try? await request([
                    "@type": "downloadFile",
                    "file_id": small.int("id"),
                    "priority": 16,
                    "offset": 0,
                    "limit": 0,
                    "synchronous": true,
                ]) {
                    let downloadedLocal = downloaded.obj("local")
                    if downloadedLocal?.bool("is_downloading_completed") == true {
                        profilePhotoPath = downloadedLocal?.str("path")
                    }
                }
            }
        }
        if let sessions = try? await request(["@type": "getActiveSessions"]) {
            activeSessionCount = sessions.arr("sessions").count
        }
    }

    /// Hapus data lokal TeleDrive (metadata, antrean, cache) tanpa
    /// menyentuh file Telegram, sesi, atau kredensial.
    func deleteLocalData() async {
        favorites = []
        recent = [:]
        folders = []
        keepOffline = []
        managedIds = []
        transfers = []
        saveMetadata()
        saveTransfers()
        await clearCache()
        statusText = "Data lokal dihapus. File Telegram tidak terhapus."
    }
    private var pendingMigration: (fromChatId: Int64, files: [DriveFile])?
    private var myUserId: Int64 = 0

    private(set) var storageChatId: Int64 = 0
    private var clientId: Int32 = 0
    private var pending: [String: CheckedContinuation<TDObject, Error>] = [:]
    private static var receiveThreadStarted = false
    private var started = false
    private var parametersSent = false

    // API ID/Hash disimpan di Keychain HP ini saja, tidak pernah masuk repo.
    private var apiId: Int { Int(SecureStore.get("td_api_id") ?? "") ?? 0 }
    private var apiHash: String { SecureStore.get("td_api_hash") ?? "" }
    var hasApiCredentials: Bool { apiId > 0 && !apiHash.isEmpty }

    init() {
        migrateCredentialsFromDefaults()
        loadMetadata()
        loadPersistedTransfers()
        if hasApiCredentials {
            stage = .starting
        }
        // JANGAN start() di init: @StateObject bisa mengevaluasi
        // initializer beberapa kali, instance bocor yang ikut start
        // akan mencuri update td_receive dari instance yang tampil.
    }

    /// Dipanggil root view saat tampil; hanya instance yang benar-benar
    /// dipakai UI yang memulai TDLib.
    func ensureStarted() {
        if hasApiCredentials, stage == .starting {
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
        let okId = SecureStore.set(String(value), for: "td_api_id")
        let okHash = SecureStore.set(trimmedHash, for: "td_api_hash")
        guard okId, okHash, hasApiCredentials else {
            errorText = "Kredensial gagal disimpan di HP ini. Coba lagi; kalau tetap gagal, install ulang app-nya."
            return
        }
        errorText = nil
        stage = .starting
        start()
    }

    func resetApiCredentials() {
        if clientId != 0 {
            td_send(clientId, #"{"@type":"close"}"#)
        }
        started = false
        parametersSent = false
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
            SecureStore.set(String(oldId), for: "td_api_id")
            SecureStore.set(oldHash, for: "td_api_hash")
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
        guard !Self.receiveThreadStarted else {
            // Thread penerima global sudah jalan (restart): langsung
            // minta status otorisasi client baru ini.
            Task {
                if let state = try? await request(["@type": "getAuthorizationState"]) {
                    handleAuthState(state)
                }
            }
            return
        }
        Self.receiveThreadStarted = true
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
        // Instance TDLib tidak mengirim update sebelum request pertama;
        // tanya status otorisasi langsung dan ulangi selama masih starting.
        statusText = "Client TDLib dibuat, meminta status login…"
        Task {
            for attempt in 1...4 {
                if stage != .starting { break }
                statusText = "Meminta status login ke TDLib (percobaan \(attempt))…"
                if let state = try? await request(["@type": "getAuthorizationState"]) {
                    handleAuthState(state)
                    if stage != .starting { break }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        // Timeout: jangan stuck di "Menyiapkan" tanpa jalan keluar.
        Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if stage == .starting {
                errorText = "TDLib tidak merespons dalam 20 detik (\(statusText)). Periksa koneksi internet, lalu coba lagi atau ganti API ID/Hash."
            }
        }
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
        statusText = "Status TDLib: \(state.tdType)"
        switch state.tdType {
        case "authorizationStateWaitTdlibParameters":
            // Respons lama tidak boleh menimpa state yang sudah maju.
            if stage == .starting {
                Task { await sendTdlibParameters() }
            }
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
        // Update + respons getAuthorizationState bisa sama-sama
        // WaitTdlibParameters; kirim parameter sekali saja per client,
        // panggilan kedua membuat TDLib mengunci td.binlog sendiri.
        guard !parametersSent else { return }
        parametersSent = true
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let base = support.appendingPathComponent("tdlib", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
#if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: base.path)
#endif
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
                "device_model": Self.deviceModel,
                "system_version": Self.systemVersion,
                "application_version": "0.6.0",
            ])
        } catch {
            if error.localizedDescription.contains("Can't lock file") {
                // Client yang sama sudah memegang database; bukan error
                // kredensial. Minta status otorisasi lagi saja.
                parametersSent = true
                if let state = try? await request(["@type": "getAuthorizationState"]) {
                    handleAuthState(state)
                }
                return
            }
            parametersSent = false
            errorText = "Gagal menyiapkan TDLib: \(error.localizedDescription) Periksa API ID/Hash lalu coba lagi."
            stage = .needsApiCredentials
            started = false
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

    // MARK: - Metadata lokal

    private var metadataURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("metadata.json")
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode(LocalMetadata.self, from: data)
        else { return }
        favorites = Set(decoded.favorites)
        recent = Dictionary(uniqueKeysWithValues: decoded.recent.compactMap { key, value in
            Int64(key).map { ($0, Date(timeIntervalSince1970: value)) }
        })
        folders = decoded.folders
        keepOffline = Set(decoded.keepOffline)
        managedIds = Set(decoded.managedIds)
        aliases = Dictionary(uniqueKeysWithValues: decoded.aliases.compactMap { k, v in Int64(k).map { ($0, v) } })
        trashIds = Set(decoded.trashIds)
    }

    private func saveMetadata() {
        let metadata = LocalMetadata(
            favorites: Array(favorites),
            recent: Dictionary(uniqueKeysWithValues: recent.map { (String($0.key), $0.value.timeIntervalSince1970) }),
            folders: folders,
            keepOffline: Array(keepOffline),
            managedIds: Array(managedIds),
            aliases: Dictionary(uniqueKeysWithValues: aliases.map { (String($0.key), $0.value) }),
            trashIds: Array(trashIds)
        )
        if let data = try? JSONEncoder().encode(metadata) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }

    func toggleFavorite(_ file: DriveFile) {
        if favorites.contains(file.id) { favorites.remove(file.id) }
        else { favorites.insert(file.id) }
        saveMetadata()
    }

    func displayName(_ file: DriveFile) -> String { aliases[file.id] ?? file.name }
    func renameDisplay(_ file: DriveFile, name: String) {
        let t = name.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == file.name { aliases[file.id] = nil } else { aliases[file.id] = t }
        saveMetadata()
    }
    func moveToTrash(_ file: DriveFile) { trashIds.insert(file.id); saveMetadata() }
    func restoreFromTrash(_ file: DriveFile) { trashIds.remove(file.id); saveMetadata() }
    func messageLink(_ file: DriveFile) async -> String? {
        guard let r = try? await request(["@type": "getMessageLink", "chat_id": storageChatId,
                                          "message_id": file.id, "media_timestamp": 0,
                                          "for_album": false]) else { return nil }
        let link = r.str("link")
        return link.isEmpty ? nil : link
    }
    /// Backup metadata otomatis ke grup storage (General), penanda caption.
    func backupMetadataToStorage() async {
        guard stage == .ready, let url = exportBackup() else { return }
        let caption: TDObject = ["@type": "formattedText",
                                 "text": "[tdrive:backup:v1] Backup metadata TeleDrive",
                                 "entities": [] as [TDObject]]
        _ = try? await request(["@type": "sendMessage", "chat_id": storageChatId,
            "input_message_content": ["@type": "inputMessageDocument",
                "document": ["@type": "inputDocument",
                             "document": ["@type": "inputFileLocal", "path": url.path],
                             "thumbnail": nil as TDObject?, "disable_content_type_detection": true] as TDObject,
                "caption": caption] as TDObject])
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "last_metadata_backup")
    }
    func notifyTransferDone(name: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Transfer selesai"
            content.body = name
            center.add(UNNotificationRequest(identifier: UUID().uuidString,
                                             content: content, trigger: nil))
        }
    }

    func markRecent(_ file: DriveFile) {
        recent[file.id] = Date()
        saveMetadata()
    }

    func createFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        folders.append(VirtualFolder(name: trimmed))
        saveMetadata()
    }

    func renameFolder(_ folder: VirtualFolder, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = trimmed
        saveMetadata()
    }

    func deleteFolder(_ folder: VirtualFolder) {
        folders.removeAll { $0.id == folder.id }
        saveMetadata()
    }

    func toggleFile(_ file: DriveFile, in folder: VirtualFolder) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        if folders[index].fileIds.contains(file.id) {
            folders[index].fileIds.removeAll { $0 == file.id }
        } else {
            folders[index].fileIds.append(file.id)
        }
        saveMetadata()
    }

    /// Salinan offline dikelola app sendiri, terpisah dari cache TDLib,
    /// jadi tidak ikut terhapus saat cache dibersihkan.
    func offlineURL(for file: DriveFile) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("offline", isDirectory: true)
        return dir.appendingPathComponent("\(file.id)-\(file.name)")
    }

    func effectivePath(for file: DriveFile) -> String? {
        let offline = offlineURL(for: file).path
        if keepOffline.contains(file.id), FileManager.default.fileExists(atPath: offline) {
            return offline
        }
        return file.isDownloaded ? file.localPath : nil
    }

    func toggleKeepOffline(_ file: DriveFile) async {
        if keepOffline.contains(file.id) {
            keepOffline.remove(file.id)
            try? FileManager.default.removeItem(at: offlineURL(for: file))
            saveMetadata()
            return
        }
        var current = files.first(where: { $0.id == file.id }) ?? file
        if !current.isDownloaded {
            await download(current)
            current = files.first(where: { $0.id == file.id }) ?? current
        }
        guard let path = current.localPath, current.isDownloaded else {
            errorText = "File belum terdownload, belum bisa disimpan offline."
            return
        }
        let destination = offlineURL(for: current)
        try? FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.copyItem(atPath: path, toPath: destination.path)
            keepOffline.insert(file.id)
            saveMetadata()
            statusText = "Disimpan untuk offline."
        } catch {
            errorText = "Gagal menyimpan offline: \(error.localizedDescription)"
        }
    }

    /// Grup file yang kemungkinan duplikat: nama + ukuran + tipe sama.
    var duplicateGroups: [[DriveFile]] {
        let grouped = Dictionary(grouping: files) { "\($0.name.lowercased())|\($0.size)|\($0.mimeType)" }
        return grouped.values.filter { $0.count > 1 }
            .map { $0.sorted { $0.date > $1.date } }
            .sorted { ($0.first?.name ?? "") < ($1.first?.name ?? "") }
    }

    // MARK: Backup / restore metadata (tanpa kredensial)

    func exportBackup() -> URL? {
        let metadata = LocalMetadata(
            favorites: Array(favorites),
            recent: Dictionary(uniqueKeysWithValues: recent.map { (String($0.key), $0.value.timeIntervalSince1970) }),
            folders: folders,
            keepOffline: Array(keepOffline),
            managedIds: Array(managedIds),
            aliases: Dictionary(uniqueKeysWithValues: aliases.map { (String($0.key), $0.value) }),
            trashIds: Array(trashIds)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(metadata) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("teledrive-backup.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    func importBackup(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(LocalMetadata.self, from: data)
            favorites = Set(decoded.favorites)
            recent = Dictionary(uniqueKeysWithValues: decoded.recent.compactMap { key, value in
                Int64(key).map { ($0, Date(timeIntervalSince1970: value)) }
            })
            folders = decoded.folders
            keepOffline = Set(decoded.keepOffline)
            managedIds = Set(decoded.managedIds)
        aliases = Dictionary(uniqueKeysWithValues: decoded.aliases.compactMap { k, v in Int64(k).map { ($0, v) } })
        trashIds = Set(decoded.trashIds)
            saveMetadata()
            statusText = "Backup metadata dipulihkan."
        } catch {
            errorText = "File backup tidak valid."
        }
    }

    // MARK: Batch

    func deleteBatch(_ batch: [DriveFile]) async {
        for file in batch { moveToTrash(file) }
    }

    func favoriteBatch(_ batch: [DriveFile], favorite: Bool) {
        for file in batch {
            if favorite { favorites.insert(file.id) } else { favorites.remove(file.id) }
        }
        saveMetadata()
    }

    func downloadBatch(_ batch: [DriveFile]) async {
        for file in batch where !file.isDownloaded { await download(file) }
    }

    // MARK: Transfer persisten + retry upload

    private var transfersURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("transfers.json")
    }

    private func saveTransfers() {
        if let data = try? JSONEncoder().encode(transfers) {
            try? data.write(to: transfersURL, options: .atomic)
        }
    }

    private func loadPersistedTransfers() {
        guard let data = try? Data(contentsOf: transfersURL),
              let decoded = try? JSONDecoder().decode([TransferItem].self, from: data)
        else { return }
        transfers = decoded.map { item in
            var copy = item
            if copy.state == .running || copy.state == .queued {
                copy.state = .failed
                copy.detail = "Terputus. Pakai Retry untuk mengulang."
            }
            return copy
        }
    }

    func retryUpload(_ item: TransferItem) async {
        guard item.kind == .upload, let path = item.sourcePath,
              FileManager.default.fileExists(atPath: path) else {
            errorText = "File sumber upload sudah tidak ada di HP."
            return
        }
        let topic = DriveTopic(id: item.topicId ?? 0,
                               name: item.topicName ?? "General",
                               isGeneral: item.topicIsGeneral ?? true)
        await uploadStaged(path: path, name: item.name, size: item.size, topic: topic)
    }

    // MARK: - Storage chat

    func loadStorage() async {
        isLoadingFiles = true
        statusText = "Mencari grup storage…"
        defer { isLoadingFiles = false }
        do {
            storageChatId = try await findStorageChat()
            guard storageChatId != 0 else {
                // Akun baru / belum punya grup: tawarkan buat otomatis
                // atau pilih grup yang sudah ada, jangan mentok error.
                statusText = ""
                stage = .needsStorageSetup
                await loadCandidateGroups()
                return
            }
            UserDefaults.standard.set(storageChatId, forKey: "storage_chat_id")
            isSavedMessagesStorage =
                UserDefaults.standard.bool(forKey: "storage_is_saved_messages")
            if isSavedMessagesStorage { storageChatTitle = "Pesan Tersimpan" }
            stage = .ready
            await loadProfile()
            if !isSavedMessagesStorage {
                // Topic standar yang terhapus dibuat ulang (kosong);
                // file lama di topic lama tidak ikut berpindah.
                try? await ensureStandardTopics()
                await checkStoragePrivacy()
            }
            await loadTopics()
            try await loadFiles()
            statusText = ""
        } catch {
            errorText = error.localizedDescription
            statusText = ""
        }
    }

    private func rememberStorageOwner() async {
        if myUserId == 0, let me = try? await request(["@type": "getMe"]) {
            myUserId = me.int64("id")
        }
        if myUserId != 0 {
            UserDefaults.standard.set(myUserId, forKey: "storage_owner_user_id")
        }
    }

    /// Buat grup forum privat baru + topics standar, lalu pakai jadi storage.
    func createStorageGroup() async {
        isSettingUpStorage = true
        defer { isSettingUpStorage = false }
        do {
            let chat = try await request([
                "@type": "createNewSupergroupChat",
                "title": "TeleDrive Storage",
                "is_forum": true,
                "is_channel": false,
                "description": "Storage pribadi TeleDrive. Jangan bagikan grup ini.",
                "message_auto_delete_time": 0,
                "for_import": false,
            ])
            let chatId = chat.int64("id")
            guard chatId != 0 else { throw TDError(message: "Grup gagal dibuat.") }
            storageChatId = chatId
            storageChatTitle = chat.str("title").isEmpty ? "TeleDrive Storage" : chat.str("title")
            storageRole = "Owner"
            storageCanDelete = true
            isSavedMessagesStorage = false
            UserDefaults.standard.set(chatId, forKey: "storage_chat_id")
            UserDefaults.standard.set(false, forKey: "storage_is_saved_messages")
            await rememberStorageOwner()
            try await ensureStandardTopics()
            stage = .ready
            await loadStorage()
            await runPendingMigrationIfNeeded()
        } catch {
            errorText = "Gagal membuat grup storage: \(error.localizedDescription)"
        }
    }

    /// Pakai grup yang sudah ada. Kalau belum forum, coba aktifkan forum
    /// (perlu hak owner), lalu lengkapi topics standar yang belum ada.
    func selectStorageGroup(_ candidate: StorageCandidate) async {
        isSettingUpStorage = true
        defer { isSettingUpStorage = false }
        do {
            if !candidate.isForum {
                _ = try await request([
                    "@type": "toggleSupergroupIsForum",
                    "supergroup_id": candidate.supergroupId,
                    "is_forum": true,
                    "has_forum_tabs": true,
                ])
            }
            storageChatId = candidate.id
            storageChatTitle = candidate.title
            storageRole = candidate.isOwner ? "Owner" : "Admin"
            storageCanDelete = candidate.canDelete
            isSavedMessagesStorage = false
            UserDefaults.standard.set(candidate.id, forKey: "storage_chat_id")
            UserDefaults.standard.set(false, forKey: "storage_is_saved_messages")
            await rememberStorageOwner()
            try await ensureStandardTopics()
            stage = .ready
            await loadStorage()
            await runPendingMigrationIfNeeded()
        } catch {
            errorText = "Grup ini tidak bisa dipakai: \(error.localizedDescription). "
                + "Mengaktifkan forum perlu hak owner grup."
        }
    }

    /// Pakai Pesan Tersimpan (Saved Messages) sebagai storage.
    /// Tidak ada topics di sana; kategori tetap dari tipe file.
    func useSavedMessages() async {
        isSettingUpStorage = true
        defer { isSettingUpStorage = false }
        do {
            let me = try await request(["@type": "getMe"])
            let myId = me.int64("id")
            guard myId != 0 else { throw TDError(message: "Akun tidak terbaca.") }
            let chat = try await request([
                "@type": "createPrivateChat", "user_id": myId, "force": false,
            ])
            let chatId = chat.int64("id")
            guard chatId != 0 else { throw TDError(message: "Pesan Tersimpan tidak terbuka.") }
            storageChatId = chatId
            storageChatTitle = "Pesan Tersimpan"
            storageRole = "Pribadi"
            storageCanDelete = true
            isSavedMessagesStorage = true
            UserDefaults.standard.set(chatId, forKey: "storage_chat_id")
            UserDefaults.standard.set(true, forKey: "storage_is_saved_messages")
            await rememberStorageOwner()
            stage = .ready
            await loadStorage()
            await runPendingMigrationIfNeeded()
        } catch {
            errorText = "Gagal memakai Pesan Tersimpan: \(error.localizedDescription)"
        }
    }

    /// Pindah storage sekaligus menyalin semua file ke tujuan.
    func startMigration() async {
        pendingMigration = (fromChatId: storageChatId, files: files)
        stage = .needsStorageSetup
        await loadCandidateGroups()
    }

    private func runPendingMigrationIfNeeded() async {
        guard let pending = pendingMigration,
              pending.fromChatId != storageChatId else {
            pendingMigration = nil
            return
        }
        pendingMigration = nil
        await migrate(files: pending.files, fromChatId: pending.fromChatId)
    }

    /// Salin file per kategori ke topic tujuan. Ledger persisten
    /// mencegah salinan ganda; file lama tidak dihapus.
    private func migrate(files sourceFiles: [DriveFile], fromChatId: Int64) async {
        let transferId = UUID()
        transfers.insert(TransferItem(
            id: transferId, kind: .upload, name: "Migrasi storage",
            size: sourceFiles.reduce(0) { $0 + $1.size },
            state: .running, progress: 0,
            detail: "0/\(sourceFiles.count) file"), at: 0)
        saveTransfers()
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first!
        let ledgerURL = support.appendingPathComponent("migration-ledger.json")
        var ledger: [String: Int64] = [:]
        if let data = try? Data(contentsOf: ledgerURL),
           let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) {
            ledger = decoded
        }
        func saveLedger() {
            if let data = try? JSONEncoder().encode(ledger) {
                try? data.write(to: ledgerURL, options: .atomic)
            }
        }
        var done = 0
        var failed = 0
        var idMap: [Int64: Int64] = [:]
        let grouped = Dictionary(grouping: sourceFiles) { $0.category }
        for (category, group) in grouped {
            let topicName = category == .all ? "General" : category.rawValue
            let targetTopic = topics.first {
                $0.name.lowercased() == topicName.lowercased()
            }
            let sorted = group.sorted { $0.id < $1.id }
            for chunkStart in stride(from: 0, to: sorted.count, by: 100) {
                let chunk = Array(sorted[chunkStart..<min(chunkStart + 100, sorted.count)])
                let todo = chunk.filter {
                    ledger["\(fromChatId):\($0.id)"] == nil
                }
                for file in chunk {
                    if let mapped = ledger["\(fromChatId):\(file.id)"] {
                        idMap[file.id] = mapped
                        done += 1
                    }
                }
                if todo.isEmpty { continue }
                var payload: TDObject = [
                    "@type": "forwardMessages",
                    "chat_id": storageChatId,
                    "from_chat_id": fromChatId,
                    "message_ids": todo.map { $0.id },
                    "send_copy": true,
                    "remove_caption": false,
                ]
                if !isSavedMessagesStorage, let targetTopic, !targetTopic.isGeneral {
                    payload["topic_id"] = [
                        "@type": "messageTopicForum",
                        "forum_topic_id": targetTopic.id,
                    ]
                }
                do {
                    let response = try await request(payload)
                    let rawMessages = response["messages"] as? [Any] ?? []
                    for (index, file) in todo.enumerated() {
                        let newId = index < rawMessages.count
                            ? (rawMessages[index] as? TDObject)?.int64("id") ?? 0 : 0
                        if newId != 0 {
                            ledger["\(fromChatId):\(file.id)"] = newId
                            idMap[file.id] = newId
                            done += 1
                        } else {
                            failed += 1
                        }
                    }
                    saveLedger()
                } catch {
                    failed += todo.count
                }
                if let index = transfers.firstIndex(where: { $0.id == transferId }) {
                    transfers[index].progress =
                        Double(done + failed) / Double(max(sourceFiles.count, 1))
                    transfers[index].detail =
                        "\(done) berhasil, \(failed) gagal dari \(sourceFiles.count) file"
                    saveTransfers()
                }
            }
        }
        // Metadata lokal mengikuti ID baru.
        favorites = Set(favorites.map { idMap[$0] ?? $0 })
        keepOffline = Set(keepOffline.map { idMap[$0] ?? $0 })
        managedIds = Set(managedIds.map { idMap[$0] ?? $0 })
        recent = Dictionary(uniqueKeysWithValues: recent.map {
            (idMap[$0.key] ?? $0.key, $0.value)
        })
        for index in folders.indices {
            folders[index].fileIds = folders[index].fileIds.map { idMap[$0] ?? $0 }
        }
        saveMetadata()
        finishTransfer(transferId,
                       state: failed == 0 ? .done : .failed,
                       detail: "\(done) berhasil, \(failed) gagal. File lama tidak dihapus.")
        statusText = "Migrasi selesai: \(done) file tersalin."
        await loadStorage()
    }

    /// Ganti grup storage dari Pengaturan.
    func changeStorageGroup() async {
        stage = .needsStorageSetup
        await loadCandidateGroups()
    }

    private func ensureStandardTopics() async throws {
        await loadTopics()
        let existing = Set(topics.map { $0.name.lowercased() })
        for name in ["Image", "Document", "Audio", "Archive", "Video", "Other"]
        where !existing.contains(name.lowercased()) {
            _ = try await request([
                "@type": "createForumTopic",
                "chat_id": storageChatId,
                "name": name,
                "icon": ["@type": "forumTopicIcon", "color": 7322096,
                         "custom_emoji_id": 0],
            ])
        }
        await loadTopics()
    }

    private func checkStoragePrivacy() async {
        storageWarning = ""
        guard let chat = try? await request(["@type": "getChat", "chat_id": storageChatId]),
              let type = chat.obj("type"),
              type.str("@type") == "chatTypeSupergroup",
              let supergroup = try? await request([
                  "@type": "getSupergroup",
                  "supergroup_id": type.int64("supergroup_id"),
              ])
        else { return }
        let usernames = supergroup.obj("usernames")
        let active = (usernames?["active_usernames"] as? [String]) ?? []
        if !active.isEmpty {
            storageWarning = "Grup storage ini publik (@\(active[0])). "
                + "Disarankan pakai grup privat untuk file pribadi."
        }
    }

    func loadCandidateGroups() async {
        _ = try? await request(["@type": "loadChats",
                                "chat_list": ["@type": "chatListMain"], "limit": 100])
        guard let main = try? await request([
            "@type": "getChats",
            "chat_list": ["@type": "chatListMain"], "limit": 100,
        ]) else { return }
        let ids = (main["chat_ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
        var result: [StorageCandidate] = []
        for id in ids.prefix(60) {
            guard let chat = try? await request(["@type": "getChat", "chat_id": id]),
                  let type = chat.obj("type"),
                  type.str("@type") == "chatTypeSupergroup"
            else { continue }
            let supergroupId = type.int64("supergroup_id")
            var isForum = false
            var isOwner = false
            var isAdmin = false
            var canDelete = true
            var canManageTopics = true
            if let supergroup = try? await request([
                "@type": "getSupergroup", "supergroup_id": supergroupId,
            ]) {
                isForum = supergroup.bool("is_forum")
                let status = supergroup.obj("status")
                isOwner = status?.str("@type") == "chatMemberStatusCreator"
                isAdmin = status?.str("@type") == "chatMemberStatusAdministrator"
                if isAdmin, let rights = status?.obj("rights") {
                    canDelete = rights.bool("can_delete_messages")
                    canManageTopics = rights.bool("can_manage_topics")
                }
            }
            // Owner selalu boleh. Admin non-owner hanya kalau grupnya
            // sudah forum (app tidak mengaktifkan forum grup orang).
            // Member biasa ditolak.
            guard isOwner || (isAdmin && isForum) else { continue }
            result.append(StorageCandidate(
                id: id, title: chat.str("title").isEmpty ? "Grup" : chat.str("title"),
                supergroupId: supergroupId, isForum: isForum,
                isOwner: isOwner, canDelete: canDelete,
                canManageTopics: canManageTopics))
        }
        candidateGroups = result
    }

    private func findStorageChat() async throws -> Int64 {
        // Grup pilihan pengguna yang tersimpan menang, apa pun namanya.
        let savedId = Int64(UserDefaults.standard.integer(forKey: "storage_chat_id"))
        let ownerId = Int64(UserDefaults.standard.integer(forKey: "storage_owner_user_id"))
        if ownerId != 0 {
            if let me = try? await request(["@type": "getMe"]) {
                myUserId = me.int64("id")
            }
            if myUserId != 0 && myUserId != ownerId {
                // Akun Telegram berganti: jangan pakai storage akun lama.
                return 0
            }
        }
        if savedId != 0,
           let chat = try? await request(["@type": "getChat", "chat_id": savedId]) {
            if !chat.str("title").isEmpty { storageChatTitle = chat.str("title") }
            return savedId
        }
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
                storageChatTitle = "TeleDrive Storage"
                return id
            }
        }
        return 0
    }

    private func loadTopics() async {
        var result: [DriveTopic] = [DriveTopic(id: 0, name: "General", isGeneral: true)]
        if isSavedMessagesStorage {
            topics = result
            return
        }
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
        statusText = "Menyinkronkan file dari semua topic…"
        var collected: [DriveFile] = []
        func collect(_ messages: [TDObject]) {
            for message in messages {
                if let file = parseFile(message: message),
                   !collected.contains(where: { $0.id == file.id }) {
                    collected.append(file)
                }
            }
        }
        // History utama (General / tanpa topic).
        var fromMessageId: Int64 = 0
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
            collect(messages)
            let lastId = messages.last?.int64("id") ?? 0
            if lastId == 0 || lastId == fromMessageId { break }
            fromMessageId = lastId
            if messages.count < 2 { break }
        }
        // File lama tersimpan per topic: history utama tidak memuatnya,
        // ambil tiap topic dengan getForumTopicHistory lalu gabung.
        if !isSavedMessagesStorage {
            for topic in topics where !topic.isGeneral {
                var topicFrom: Int64 = 0
                for _ in 0..<20 {
                    guard let page = try? await request([
                        "@type": "getForumTopicHistory",
                        "chat_id": storageChatId,
                        "forum_topic_id": topic.id,
                        "from_message_id": topicFrom,
                        "offset": 0,
                        "limit": 100,
                    ]) else { break }
                    let messages = page.arr("messages")
                    if messages.isEmpty { break }
                    collect(messages)
                    let lastId = messages.last?.int64("id") ?? 0
                    if lastId == 0 || lastId == topicFrom { break }
                    topicFrom = lastId
                    if messages.count < 2 { break }
                }
            }
        }
        files = collected.sorted { $0.date > $1.date }
    }

    /// Sinkron ulang diam-diam (auto-sync saat app aktif / berkala).
    func syncFiles() async {
        guard stage == .ready, storageChatId != 0, !isLoadingFiles else { return }
        isLoadingFiles = true
        defer { isLoadingFiles = false }
        try? await loadFiles()
        statusText = ""
        let last = UserDefaults.standard.double(forKey: "last_metadata_backup")
        if Date().timeIntervalSince1970 - last > 86_400 {
            await backupMetadataToStorage()
        }
    }

    private func parseFile(message: TDObject) -> DriveFile? {
        guard let content = message.obj("content") else { return nil }
        let contentType = content.tdType
        var name = ""
        var mime = ""
        var fileObject: TDObject?
        var thumbnailFileId = 0
        var thumbnailData: Data?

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
        // Thumbnail: minithumbnail (data JPEG kecil) + file thumbnail
        // untuk preview gambar/video langsung di daftar.
        let media = content.obj("document") ?? content.obj("video")
            ?? content.obj("audio") ?? content.obj("animation")
        if let mini = media?.obj("minithumbnail"),
           let b64 = mini["data"] as? String {
            thumbnailData = Data(base64Encoded: b64)
        }
        if let thumb = media?.obj("thumbnail")?.obj("file") {
            thumbnailFileId = thumb.int("id")
        }
        if contentType == "messagePhoto",
           let photo = content.obj("photo") {
            if let mini = photo.obj("minithumbnail"),
               let b64 = mini["data"] as? String {
                thumbnailData = Data(base64Encoded: b64)
            }
            if let smallest = photo.arr("sizes").first?.obj("photo") {
                thumbnailFileId = smallest.int("id")
            }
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
            downloadProgress: nil,
            isManaged: (content.obj("caption")?.str("text") ?? "")
                .contains("[tdrive:v1:")
                || managedIds.contains(message.int64("id")),
            thumbnailFileId: thumbnailFileId,
            thumbnailData: thumbnailData
        )
    }

    // MARK: - Download / upload / delete

    private var thumbnailCache: [Int: String] = [:]
    func downloadThumbnail(fileId: Int) async -> String? {
        if let cached = thumbnailCache[fileId] { return cached }
        guard fileId != 0,
              let response = try? await request([
                  "@type": "downloadFile",
                  "file_id": fileId,
                  "priority": 16,
                  "offset": 0,
                  "limit": 0,
                  "synchronous": true,
              ]),
              let local = response.obj("local"),
              local.bool("is_downloading_completed") else { return nil }
        let path = local.str("path")
        thumbnailCache[fileId] = path
        return path
    }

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
        if state == .done { transfers[index].progress = 1; notifyTransferDone(name: transfers[index].name) }
        saveTransfers()
    }

    func clearFinishedTransfers() {
        transfers.removeAll { $0.state == .done || $0.state == .failed || $0.state == .cancelled }
        saveTransfers()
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
        // Subfolder per transfer: file gagal tidak tertimpa upload lain
        // dan tetap bisa di-retry setelah app ditutup.
        let staging = support.appendingPathComponent("uploads", isDirectory: true)
            .appendingPathComponent(transferId.uuidString, isDirectory: true)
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
        if let index = transfers.firstIndex(where: { $0.id == transferId }) {
            transfers[index].sourcePath = destination.path
            transfers[index].topicId = topic?.id
            transfers[index].topicName = topic?.name
            transfers[index].topicIsGeneral = topic?.isGeneral
            saveTransfers()
        }
        await sendStaged(transferId: transferId, path: destination.path, topic: topic)
    }

    /// Upload ulang file staging yang sudah ada (retry setelah gagal/terputus).
    func uploadStaged(path: String, name: String, size: Int64, topic: DriveTopic?) async {
        let transferId = UUID()
        transfers.insert(TransferItem(id: transferId, kind: .upload, name: name,
                                      size: size, state: .running, progress: nil,
                                      detail: "", sourcePath: path,
                                      topicId: topic?.id, topicName: topic?.name,
                                      topicIsGeneral: topic?.isGeneral), at: 0)
        saveTransfers()
        await sendStaged(transferId: transferId, path: path, topic: topic)
    }

    private func sendStaged(transferId: UUID, path: String, topic: DriveTopic?) async {
        var payload: TDObject = [
            "@type": "sendMessage",
            "chat_id": storageChatId,
            "input_message_content": [
                "@type": "inputMessageDocument",
                "document": [
                    "@type": "inputDocument",
                    "document": ["@type": "inputFileLocal", "path": path],
                    "disable_content_type_detection": false,
                ],
                "caption": ["@type": "formattedText",
                            "text": isSavedMessagesStorage
                                ? "[tdrive:v1:\(UUID().uuidString.prefix(8).lowercased())]"
                                : "",
                            "entities": [Any]()],
            ],
        ]
        if let topic, !topic.isGeneral {
            payload["topic_id"] = ["@type": "messageTopicForum", "forum_topic_id": topic.id]
        }
        do {
            let sent = try await request(payload)
            let sentId = sent.int64("id")
            if sentId != 0 {
                managedIds.insert(sentId)
                saveMetadata()
            }
            finishTransfer(transferId, state: .done, detail: "")
            statusText = "Upload terkirim."
        } catch {
            finishTransfer(transferId, state: .failed, detail: error.localizedDescription)
            errorText = error.localizedDescription
        }
    }

    /// File boleh dihapus dari app hanya bila haknya ada dan, khusus
    /// Pesan Tersimpan, file itu memang asal TeleDrive (fail-safe).
    func canDelete(_ file: DriveFile) -> Bool {
        if !storageCanDelete { return false }
        if isSavedMessagesStorage && !file.isManaged { return false }
        return true
    }

    func deletePermanently(_ file: DriveFile) async {
        guard canDelete(file) else {
            errorText = isSavedMessagesStorage && !file.isManaged
                ? "File ini tidak dapat dipastikan berasal dari TeleDrive. Penghapusan dinonaktifkan untuk melindungi pesan pribadi kamu."
                : "Hak menghapus file tidak tersedia di grup ini."
            return
        }
        await run {
            _ = try await request([
                "@type": "deleteMessages",
                "chat_id": storageChatId,
                "message_ids": [file.id],
                "revoke": true,
            ])
            files.removeAll { $0.id == file.id }
            trashIds.remove(file.id); saveMetadata()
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
