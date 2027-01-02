import SwiftUI
import AppKit
import UniformTypeIdentifiers

// TeleDrive macOS native (bukan Catalyst): sidebar + grid/list,
// berbagi Models/TDClient/SecureStore yang sama dengan iOS.

private enum MacSection: String, CaseIterable, Identifiable {
    case home = "Beranda"
    case categories = "Kategori"
    case transfers = "Transfer"
    case settings = "Pengaturan"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "folder.fill"
        case .categories: return "square.grid.2x2.fill"
        case .transfers: return "arrow.up.arrow.down"
        case .settings: return "gearshape.fill"
        }
    }
}

struct MacContentView: View {
    @EnvironmentObject private var client: TDClient
    @State private var section: MacSection = .home
    @State private var category: DriveCategory = .all
    @State private var query = ""
    @State private var grid = true
    @State private var showImporter = false
    @State private var selected: DriveFile?
    @State private var specialFilter = ""

    var body: some View {
        Group {
            switch client.stage {
            case .ready:
                mainView
            case .needsStorageSetup:
                MacStorageSetupView()
            default:
                MacAuthView()
            }
        }
        .alert("TeleDrive", isPresented: Binding(
            get: { client.errorText != nil },
            set: { if !$0 { client.errorText = nil } })) {
            Button("OK", role: .cancel) { client.errorText = nil }
        } message: {
            Text(client.errorText ?? "")
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await client.syncFiles()
            }
        }
    }

    private var visible: [DriveFile] {
        var result = client.files
        if specialFilter == "trash" {
            result = result.filter { client.trashIds.contains($0.id) }
        } else {
            result = result.filter { !client.trashIds.contains($0.id) }
        }
        if category != .all { result = result.filter { $0.category == category } }
        switch specialFilter {
        case "favorite": result = result.filter { client.favorites.contains($0.id) }
        case "offline": result = result.filter { client.keepOffline.contains($0.id) }
        default: break
        }
        if !query.isEmpty {
            result = result.filter {
                client.displayName($0).localizedCaseInsensitiveContains(query)
                || $0.name.localizedCaseInsensitiveContains(query)
                || $0.fileExtension.localizedCaseInsensitiveContains(query)
            }
        }
        return result.sorted { $0.date > $1.date }
    }

    private var mainView: some View {
        NavigationSplitView {
            List(MacSection.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(client.storageChatTitle).font(.caption.weight(.semibold))
                    Text("\(client.files.count) file · \(client.totalSizeText)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Unlimited · Maks. 2 GB/file")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        } detail: {
            switch section {
            case .home: homeView
            case .categories: categoriesView
            case .transfers: transfersView
            case .settings: settingsView
            }
        }
        .searchable(text: $query, prompt: "Cari file di semua topic")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await client.enqueueUploads(urls, topic: nil) }
            }
        }
        .sheet(item: $selected) { file in
            MacFileDetailView(file: file).environmentObject(client)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            var urls: [URL] = []
            let group = DispatchGroup()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { urls.append(url) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                if !urls.isEmpty {
                    Task { await client.enqueueUploads(urls, topic: nil) }
                }
            }
            return true
        }
    }

    private var homeView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(DriveCategory.allCases) { item in
                    Button(item.rawValue) { category = item }
                        .buttonStyle(.bordered)
                        .tint(category == item ? .accentColor : .secondary)
                }
                Spacer()
                Picker("", selection: $specialFilter) {
                    Text("Semua").tag("")
                    Text("Favorit").tag("favorite")
                    Text("Offline").tag("offline")
                    Text("Sampah").tag("trash")
                }
                .frame(width: 130)
                Button { grid.toggle() } label: {
                    Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                }
                Button { showImporter = true } label: {
                    Label("Upload", systemImage: "plus")
                }
                .keyboardShortcut("u", modifiers: .command)
            }
            .padding(12)
            Divider()
            if visible.isEmpty {
                ContentUnavailableView("Belum ada file",
                                       systemImage: "folder",
                                       description: Text("Upload file atau tarik file ke jendela ini."))
            } else if grid {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16)],
                              spacing: 16) {
                        ForEach(visible) { file in
                            Button { selected = file } label: {
                                VStack(spacing: 6) {
                                    MacThumbnail(file: file, size: 72)
                                    Text(client.displayName(file))
                                        .font(.caption).lineLimit(1).truncationMode(.middle)
                                    Text(file.sizeText).font(.caption2)
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { fileMenu(file) }
                        }
                    }
                    .padding(16)
                }
            } else {
                List(visible) { file in
                    Button { selected = file } label: {
                        HStack(spacing: 10) {
                            MacThumbnail(file: file, size: 36)
                            VStack(alignment: .leading) {
                                Text(client.displayName(file)).lineLimit(1)
                                Text("\(file.sizeText) · \(file.date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if client.favorites.contains(file.id) {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { fileMenu(file) }
                }
            }
        }
        .navigationTitle("TeleDrive")
        .toolbar {
            ToolbarItem {
                Button { Task { await client.syncFiles() } } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .help("Sinkronkan sekarang")
            }
            ToolbarItem {
                Button { FinderFolder.open() } label: {
                    Image(systemName: "folder")
                }
                .help("Buka folder TeleDrive di Finder")
            }
        }
    }

    @ViewBuilder
    private func fileMenu(_ file: DriveFile) -> some View {
        Button("Detail") { selected = file }
        Button(client.favorites.contains(file.id) ? "Hapus Favorit" : "Favorit") {
            client.toggleFavorite(file)
        }
        if !file.isDownloaded {
            Button("Download") { Task { await client.download(file) } }
        }
        Button("Salin Link Telegram") {
            Task {
                if let link = await client.messageLink(file) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link, forType: .string)
                }
            }
        }
        if client.trashIds.contains(file.id) {
            Button("Pulihkan") { client.restoreFromTrash(file) }
            Button("Hapus Permanen", role: .destructive) {
                Task { await client.deletePermanently(file) }
            }
        } else {
            Button("Pindah ke Sampah", role: .destructive) { client.moveToTrash(file) }
        }
    }

    private var categoriesView: some View {
        List {
            Section("Ringkasan Storage") {
                LabeledContent("Total file", value: "\(client.files.count)")
                LabeledContent("Total ukuran", value: client.totalSizeText)
                LabeledContent("Kapasitas", value: "Unlimited")
                LabeledContent("Maks. per file", value: "2 GB")
            }
            Section("Kategori") {
                ForEach(DriveCategory.allCases.filter { $0 != .all }) { item in
                    let items = client.files.filter { $0.category == item }
                    Button {
                        category = item
                        section = .home
                    } label: {
                        HStack {
                            Label(item.rawValue, systemImage: item.icon)
                            Spacer()
                            Text("\(items.count) · \(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.size }, countStyle: .file))")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Topic Telegram") {
                ForEach(client.topics) { topic in
                    LabeledContent(topic.name,
                                   value: "\(client.files.filter { $0.topicId == topic.id }.count)")
                }
            }
        }
        .navigationTitle("Kategori")
    }

    private var transfersView: some View {
        Group {
            if client.transfers.isEmpty {
                ContentUnavailableView("Belum ada transfer",
                                       systemImage: "arrow.up.arrow.down",
                                       description: Text("Upload dan download akan muncul di sini."))
            } else {
                List(client.transfers) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: item.kind == .upload
                                  ? "arrow.up.circle" : "arrow.down.circle")
                            Text(item.name).lineLimit(1)
                            Spacer()
                            Text(item.state.rawValue).foregroundStyle(.secondary)
                        }
                        if item.state == .running || item.state == .queued {
                            ProgressView(value: item.progress ?? 0)
                        }
                        if !item.detail.isEmpty {
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Transfer")
        .toolbar {
            ToolbarItem {
                Button("Bersihkan Selesai") { client.clearFinishedTransfers() }
            }
        }
    }

    private var settingsView: some View {
        Form {
            Section("Profil") {
                LabeledContent("Nama", value: client.profileName.isEmpty
                               ? "Tidak tersedia" : client.profileName)
                LabeledContent("Username", value: client.profileUsername.isEmpty
                               ? "Tidak tersedia" : "@\(client.profileUsername)")
                LabeledContent("ID Telegram", value: client.profileUserId == 0
                               ? "Tidak tersedia" : "\(client.profileUserId)")
                LabeledContent("Nomor", value: client.maskedPhone)
                LabeledContent("Koneksi", value: client.connectionText)
                LabeledContent("API ID", value: client.maskedApiId)
                LabeledContent("Sesi Telegram aktif",
                               value: client.activeSessionCount < 0
                               ? "Tidak tersedia" : "\(client.activeSessionCount)")
            }
            Section("Storage") {
                LabeledContent("Grup", value: client.storageChatTitle)
                LabeledContent("Jenis", value: client.isSavedMessagesStorage
                               ? "Pesan Tersimpan" : "Grup privat · Forum")
                LabeledContent("Kapasitas total", value: "Unlimited")
                LabeledContent("Maks. per file", value: "2 GB")
                if !client.storageWarning.isEmpty {
                    Text(client.storageWarning).foregroundStyle(.orange)
                }
                Button("Muat Ulang Daftar File") { Task { await client.syncFiles() } }
                Button("Ganti Grup Storage") { Task { await client.changeStorageGroup() } }
            }
            Section("Finder") {
                Button("Buka Folder TeleDrive di Finder") { FinderFolder.open() }
                Button("Salin File Terdownload ke Folder Finder") {
                    FinderFolder.syncDownloaded(client: client)
                }
                Text("File yang sudah terdownload/offline disalin ke ~/TeleDrive "
                     + "supaya bisa dibuka langsung dari Finder. Tarik file ke "
                     + "jendela TeleDrive untuk upload.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Data Lokal") {
                Button("Backup Metadata ke Storage") {
                    Task { await client.backupMetadataToStorage() }
                }
                Button("Bersihkan Cache") { Task { await client.clearCache() } }
                Button("Hapus Data Lokal", role: .destructive) {
                    Task { await client.deleteLocalData() }
                }
            }
            Section("Akun") {
                Button("Logout", role: .destructive) { Task { await client.logout() } }
                Button("Logout + Hapus Kredensial", role: .destructive) {
                    Task { await client.logout(removeCredentials: true) }
                }
            }
            Section("Tentang") {
                LabeledContent("Versi", value: "0.6.0")
                LabeledContent("Mesin", value: "TDLib (tanpa backend) · macOS native")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Pengaturan")
    }
}

/// Folder Finder ~/TeleDrive: cermin file terdownload/offline.
enum FinderFolder {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("TeleDrive", isDirectory: true)
    }
    static func open() {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
    @MainActor
    static func syncDownloaded(client: TDClient) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for file in client.files {
            guard let path = client.effectivePath(for: file) else { continue }
            let dest = url.appendingPathComponent(client.displayName(file))
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.copyItem(atPath: path, toPath: dest.path)
            }
        }
        open()
    }
}

private struct MacThumbnail: View {
    @EnvironmentObject private var client: TDClient
    let file: DriveFile
    var size: CGFloat = 48
    @State private var image: NSImage?

    private var typeColor: Color {
        switch file.category {
        case .image: return .green
        case .video: return .purple
        case .audio: return .pink
        case .archive: return .orange
        case .document: return .blue
        default: return .gray
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(typeColor.opacity(0.14))
            if let image {
                Image(nsImage: image)
                    .resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            } else {
                Image(systemName: file.typeIcon)
                    .font(.system(size: size * 0.44))
                    .foregroundStyle(typeColor)
            }
        }
        .frame(width: size, height: size)
        .task(id: file.id) {
            if let data = file.thumbnailData { image = NSImage(data: data) }
            if file.thumbnailFileId != 0,
               let path = await client.downloadThumbnail(fileId: file.thumbnailFileId) {
                image = NSImage(contentsOfFile: path)
            }
        }
    }
}

private struct MacFileDetailView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.dismiss) private var dismiss
    let file: DriveFile

    private var live: DriveFile {
        client.files.first(where: { $0.id == file.id }) ?? file
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                MacThumbnail(file: live, size: 64)
                VStack(alignment: .leading) {
                    Text(client.displayName(live)).font(.headline)
                    Text("\(live.sizeText) · \(live.category.rawValue)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Tutup") { dismiss() }
            }
            Form {
                LabeledContent("Tanggal",
                               value: live.date.formatted(date: .long, time: .shortened))
                if !live.mimeType.isEmpty {
                    LabeledContent("Tipe", value: live.mimeType)
                }
                LabeledContent("ID pesan", value: "\(live.id)")
                LabeledContent("Topic",
                               value: client.topics.first(where: { $0.id == live.topicId })?.name ?? "General")
                LabeledContent("Status lokal",
                               value: client.keepOffline.contains(live.id) ? "Offline"
                               : live.isDownloaded ? "Terdownload" : "Belum terdownload")
            }
            .formStyle(.grouped)
            HStack {
                if let path = client.effectivePath(for: live) {
                    Button("Buka") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    Button("Tampilkan di Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [URL(fileURLWithPath: path)])
                    }
                } else {
                    Button("Download") { Task { await client.download(live) } }
                        .buttonStyle(.borderedProminent)
                }
                Button(client.favorites.contains(live.id) ? "Hapus Favorit" : "Favorit") {
                    client.toggleFavorite(live)
                }
                Button(client.keepOffline.contains(live.id) ? "Hapus Offline" : "Simpan Offline") {
                    Task { await client.toggleKeepOffline(live) }
                }
                Spacer()
                Button("Pindah ke Sampah", role: .destructive) {
                    client.moveToTrash(live)
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

private struct MacAuthView: View {
    @EnvironmentObject private var client: TDClient
    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cloud.fill")
                .font(.system(size: 56)).foregroundStyle(.blue)
            Text("TeleDrive").font(.largeTitle.bold())
            Text("Storage Telegram kamu, terorganisir — tanpa backend.")
                .foregroundStyle(.secondary)
            switch client.stage {
            case .needsApiCredentials:
                VStack(spacing: 10) {
                    TextField("API ID", text: $apiId).frame(width: 320)
                    SecureField("API Hash", text: $apiHash).frame(width: 320)
                    Button("Simpan & Lanjut") {
                        client.saveApiCredentials(id: apiId, hash: apiHash)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiId.isEmpty || apiHash.isEmpty)
                    Link("Dapatkan API ID & Hash di my.telegram.org",
                         destination: URL(string: "https://my.telegram.org")!)
                        .font(.caption)
                    Text("Jangan bagikan API Hash ke siapa pun.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .starting:
                ProgressView()
                Text(client.statusText.isEmpty ? "Menyiapkan TDLib…" : client.statusText)
                Button("Ganti API ID/Hash") { client.resetApiCredentials() }
            case .waitPhone:
                VStack(spacing: 10) {
                    TextField("Nomor HP (+62…)", text: $phone).frame(width: 320)
                    Button("Kirim Kode") { Task { await client.sendPhone(phone) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(phone.isEmpty)
                }
            case .waitCode(let hint):
                VStack(spacing: 10) {
                    Text("Kode dikirim ke \(hint)").foregroundStyle(.secondary)
                    TextField("Kode OTP", text: $code).frame(width: 320)
                    Button("Verifikasi") { Task { await client.sendCode(code) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(code.isEmpty)
                }
            case .waitPassword(let hint):
                VStack(spacing: 10) {
                    if !hint.isEmpty {
                        Text("Petunjuk: \(hint)").foregroundStyle(.secondary)
                    }
                    SecureField("Password 2FA", text: $password).frame(width: 320)
                    Button("Masuk") { Task { await client.sendPassword(password) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(password.isEmpty)
                }
            case .closed:
                Text("Sesi tertutup.")
                Button("Mulai Lagi") { client.restart() }
                    .buttonStyle(.borderedProminent)
            case .unsupported(let message):
                Text(message).foregroundStyle(.secondary)
            case .ready, .needsStorageSetup:
                ProgressView()
            }
        }
        .padding(40)
        .frame(minWidth: 560, minHeight: 480)
    }
}

private struct MacStorageSetupView: View {
    @EnvironmentObject private var client: TDClient
    @State private var confirmCandidate: StorageCandidate?

    var body: some View {
        VStack(spacing: 16) {
            Text("Siapkan Storage TeleDrive").font(.title.bold())
            Text("File tersimpan di grup forum privat milikmu, per topic. "
                 + "Total unlimited, maks. 2 GB per file.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Buat Grup Baru — Direkomendasikan") {
                Task { await client.createStorageGroup() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(client.isSettingUpStorage)
            Button("Pakai Pesan Tersimpan") {
                Task { await client.useSavedMessages() }
            }
            .disabled(client.isSettingUpStorage)
            if !client.candidateGroups.isEmpty {
                Text("Atau Pilih Grup Saya").font(.headline)
                List(client.candidateGroups) { candidate in
                    Button {
                        confirmCandidate = candidate
                    } label: {
                        HStack {
                            Text(candidate.title)
                            Spacer()
                            Text(candidate.isOwner ? "Milik sendiri" : "Admin · Sudah forum")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: 420, height: 180)
            }
            Button("Coba Cari Lagi") { Task { await client.loadCandidateGroups() } }
        }
        .padding(40)
        .frame(minWidth: 560, minHeight: 480)
        .confirmationDialog("Pakai grup ini sebagai storage?",
                            isPresented: Binding(
                                get: { confirmCandidate != nil },
                                set: { if !$0 { confirmCandidate = nil } })) {
            Button("Pakai Grup Ini") {
                if let confirmCandidate {
                    Task { await client.selectStorageGroup(confirmCandidate) }
                }
                confirmCandidate = nil
            }
            Button("Batal", role: .cancel) { confirmCandidate = nil }
        }
    }
}
