import SwiftUI
import UniformTypeIdentifiers
import LocalAuthentication
import QuickLook

/// UI native iOS polos: permukaan datar, satu warna aksen, tanpa
/// glassmorphism/gradient besar. Ikut Human Interface Guidelines.
struct ContentView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("app_lock_enabled") private var appLockEnabled = false
    @State private var locked = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            switch client.stage {
            case .needsApiCredentials:
                ApiSetupView()
            case .starting:
                VStack(spacing: 16) {
                    AppMark()
                    ProgressView()
                    Text("Menyiapkan TDLib…").foregroundStyle(.secondary)
                }
            case .closed:
                VStack(spacing: 16) {
                    AppMark()
                    Text("Sesi ditutup.").font(.headline)
                    Text("File di grup Telegram tidak terhapus.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Masuk Lagi") { client.restart() }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            case .waitPhone:
                PhoneView()
            case .waitCode(let hint):
                CodeView(hint: hint)
            case .waitPassword(let hint):
                PasswordView(hint: hint)
            case .ready:
                MainTabView()
            case .unsupported(let text):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle).foregroundStyle(.orange)
                    Text(text).multilineTextAlignment(.center).padding(.horizontal)
                }
            }

            // Penutup privasi di app switcher + kunci aplikasi.
            if appLockEnabled && (locked || scenePhase != .active) {
                ZStack {
                    Color(.systemBackground).ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("TeleDrive terkunci").font(.headline)
                        Button("Buka Kunci") { unlock() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .onAppear { if appLockEnabled { locked = true } }
        .onChange(of: scenePhase) { phase in
            if phase == .background && appLockEnabled { locked = true }
        }
        .alert("TeleDrive", isPresented: Binding(
            get: { client.errorText != nil },
            set: { if !$0 { client.errorText = nil } }
        )) {
            Button("OK", role: .cancel) { client.errorText = nil }
        } message: {
            Text(client.errorText ?? "")
        }
    }

    private func unlock() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            locked = false
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: "Buka kunci TeleDrive") { success, _ in
            DispatchQueue.main.async {
                if success { locked = false }
            }
        }
    }
}

private struct AppMark: View {
    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: 34))
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Setup & login

private struct AuthScaffold<Content: View>: View {
    let step: String
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                AppMark()
                VStack(alignment: .leading, spacing: 6) {
                    Text(step).font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary).textCase(.uppercase)
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                content
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ApiSetupView: View {
    @EnvironmentObject private var client: TDClient
    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var showHash = false

    var body: some View {
        AuthScaffold(step: "Langkah 1 dari 3", title: "TeleDrive",
                     subtitle: "Tanpa backend: app ini login langsung ke Telegram. Isi API ID & API Hash dari my.telegram.org. Keduanya tersimpan di Keychain HP ini, tidak dikirim ke server mana pun selain Telegram.") {
            VStack(spacing: 14) {
                TextField("API ID (angka)", text: $apiId)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    if showHash {
                        TextField("API Hash", text: $apiHash)
                    } else {
                        SecureField("API Hash", text: $apiHash)
                    }
                    Button {
                        showHash.toggle()
                    } label: {
                        Image(systemName: showHash ? "eye.slash" : "eye")
                    }
                    .accessibilityLabel(showHash ? "Sembunyikan API Hash" : "Tampilkan API Hash")
                }
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                Button("Simpan & Lanjut") {
                    client.saveApiCredentials(id: apiId, hash: apiHash)
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .disabled(apiId.isEmpty || apiHash.isEmpty)
                Text("Jangan bagikan API Hash ke siapa pun dan jangan commit ke repo.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct PhoneView: View {
    @EnvironmentObject private var client: TDClient
    @State private var phone = "+62"
    @State private var busy = false

    var body: some View {
        AuthScaffold(step: "Langkah 2 dari 3", title: "Login Telegram",
                     subtitle: "Nomor HP akun Telegram yang punya grup TeleDrive Storage. Kode OTP dikirim Telegram ke aplikasi Telegram kamu.") {
            VStack(spacing: 14) {
                TextField("Nomor HP (+62…)", text: $phone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                Button(busy ? "Mengirim…" : "Kirim Kode") {
                    busy = true
                    Task { await client.sendPhone(phone); busy = false }
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .disabled(busy || phone.count < 8)
                Button("Ganti API ID/Hash") { client.resetApiCredentials() }
                    .font(.footnote)
            }
        }
    }
}

private struct CodeView: View {
    @EnvironmentObject private var client: TDClient
    let hint: String
    @State private var code = ""
    @State private var busy = false

    var body: some View {
        AuthScaffold(step: "Langkah 3 dari 3", title: "Kode OTP",
                     subtitle: hint.isEmpty ? "Masukkan kode yang dikirim Telegram." : "Kode dikirim untuk \(hint).") {
            VStack(spacing: 14) {
                TextField("Kode OTP", text: $code)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospaced())
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendCode(code); busy = false }
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .disabled(busy || code.isEmpty)
                Text("Jangan berikan kode OTP ini ke siapa pun, termasuk yang mengaku dari Telegram.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PasswordView: View {
    @EnvironmentObject private var client: TDClient
    let hint: String
    @State private var password = ""
    @State private var busy = false

    var body: some View {
        AuthScaffold(step: "Verifikasi dua langkah", title: "Password 2FA",
                     subtitle: hint.isEmpty ? "Akun ini memakai verifikasi dua langkah." : "Petunjuk: \(hint)") {
            VStack(spacing: 14) {
                SecureField("Password 2FA", text: $password)
                    .textFieldStyle(.roundedBorder)
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendPassword(password); busy = false }
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .disabled(busy || password.isEmpty)
            }
        }
    }
}

// MARK: - Tab utama

private struct MainTabView: View {
    @State private var tab = 0
    @State private var category: DriveCategory = .all
    @State private var topic: DriveTopic?

    var body: some View {
        TabView(selection: $tab) {
            HomeView(category: $category, topic: $topic)
                .tabItem { Label("Beranda", systemImage: "folder") }
                .tag(0)
            CategoryView(tab: $tab, category: $category, topic: $topic)
                .tabItem { Label("Kategori", systemImage: "square.grid.2x2") }
                .tag(1)
            TransferView()
                .tabItem { Label("Transfer", systemImage: "arrow.up.arrow.down") }
                .tag(2)
            SettingsView()
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
                .tag(3)
        }
    }
}

private enum SortMode: String, CaseIterable {
    case newest = "Terbaru"
    case oldest = "Terlama"
    case nameAsc = "Nama A–Z"
    case nameDesc = "Nama Z–A"
    case largest = "Terbesar"
    case smallest = "Terkecil"
}

private struct HomeView: View {
    @EnvironmentObject private var client: TDClient
    @Binding var category: DriveCategory
    @Binding var topic: DriveTopic?
    @State private var query = ""
    @State private var sort: SortMode = .newest
    @State private var grid = false
    @State private var showImporter = false
    @State private var pendingUploads: [URL] = []
    @State private var showUploadSheet = false
    @State private var selected: DriveFile?
    @State private var pendingDelete: DriveFile?

    private var visible: [DriveFile] {
        var result = client.files
        if category != .all { result = result.filter { $0.category == category } }
        if let topic { result = result.filter { $0.topicId == topic.id } }
        if !query.isEmpty { result = result.filter { $0.name.localizedCaseInsensitiveContains(query) } }
        switch sort {
        case .newest: result.sort { $0.date > $1.date }
        case .oldest: result.sort { $0.date < $1.date }
        case .nameAsc: result.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .nameDesc: result.sort { $0.name.localizedCompare($1.name) == .orderedDescending }
        case .largest: result.sort { $0.size > $1.size }
        case .smallest: result.sort { $0.size < $1.size }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusHeader
                categoryChips
                topicChips
                Divider()
                content
            }
            .navigationTitle("TeleDrive")
            .searchable(text: $query, prompt: "Cari file")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Urutkan", selection: $sort) {
                            ForEach(SortMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                        .accessibilityLabel("Urutkan")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { grid.toggle() } label: {
                        Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(grid ? "Tampilan daftar" : "Tampilan grid")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImporter = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Upload file")
                }
            }
            .refreshable { await client.loadStorage() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result, !urls.isEmpty {
                    pendingUploads = urls
                    showUploadSheet = true
                }
            }
            .sheet(isPresented: $showUploadSheet) {
                UploadSheet(urls: pendingUploads, initialTopic: topic)
                    .environmentObject(client)
            }
            .sheet(item: $selected) { file in
                FileDetailView(file: file)
                    .environmentObject(client)
            }
            .confirmationDialog("Hapus file ini dari Telegram?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    if let pendingDelete { Task { await client.delete(pendingDelete) } }
                    pendingDelete = nil
                }
                Button("Batal", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete?.name ?? "")
            }
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(client.isConnected ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text("TeleDrive Storage • \(client.connectionText)")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text("\(client.files.count) file")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if client.isLoadingFiles {
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text(client.statusText.isEmpty ? "Memuat…" : client.statusText)
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
        } else if visible.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: query.isEmpty ? "folder" : "magnifyingglass")
                    .font(.system(size: 40)).foregroundStyle(.secondary)
                Text(query.isEmpty ? "Belum ada file di sini" : "Tidak ditemukan")
                    .font(.headline)
                Text(query.isEmpty
                     ? "Upload file pertama pakai tombol + di kanan atas."
                     : "Coba ubah kata kunci atau filter kategori/topic.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if query.isEmpty {
                    Button("Upload File") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
            }
            .padding(.horizontal, 32)
        } else if grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                    ForEach(visible) { file in
                        Button { selected = file } label: { GridCell(file: file) }
                            .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        } else {
            List(visible) { file in
                Button { selected = file } label: { FileRow(file: file) }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { pendingDelete = file } label: {
                            Label("Hapus", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button { selected = file } label: {
                            Label("Detail", systemImage: "info.circle")
                        }
                        if !file.isDownloaded {
                            Button { Task { await client.download(file) } } label: {
                                Label("Download", systemImage: "arrow.down.circle")
                            }
                        }
                        Button(role: .destructive) { pendingDelete = file } label: {
                            Label("Hapus", systemImage: "trash")
                        }
                    }
            }
            .listStyle(.plain)
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DriveCategory.allCases) { item in
                    chip(title: item.rawValue, active: category == item) { category = item }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Semua Topic", active: topic == nil) { topic = nil }
                ForEach(client.topics) { item in
                    chip(title: item.name, active: topic?.id == item.id) { topic = item }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    private func chip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(active ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.14),
                            in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : [.isButton])
    }
}

private struct FileRow: View {
    let file: DriveFile
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: file.category.icon)
                .font(.title3)
                .frame(width: 42, height: 42)
                .background(Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).lineLimit(2)
                Text("\(file.sizeText) • \(file.date.formatted(date: .abbreviated, time: .shortened)) • \(file.category.rawValue)")
                    .font(.caption).foregroundStyle(.secondary)
                if let progress = file.downloadProgress {
                    ProgressView(value: progress)
                }
            }
            Spacer()
            if file.isDownloaded {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Sudah terdownload")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct GridCell: View {
    let file: DriveFile
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: file.category.icon)
                .font(.system(size: 32)).foregroundStyle(.secondary)
                .frame(height: 50)
            Text(file.name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            Text(file.sizeText).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Kategori

private struct CategoryView: View {
    @EnvironmentObject private var client: TDClient
    @Binding var tab: Int
    @Binding var category: DriveCategory
    @Binding var topic: DriveTopic?

    var body: some View {
        NavigationStack {
            List {
                Section("Kategori") {
                    ForEach(DriveCategory.allCases.filter { $0 != .all }) { item in
                        Button {
                            category = item
                            tab = 0
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon)
                                    .frame(width: 32, height: 32)
                                    .background(Color.secondary.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .foregroundStyle(.secondary)
                                Text(item.rawValue).foregroundStyle(.primary)
                                Spacer()
                                Text("\(client.files.filter { $0.category == item }.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Topic Telegram") {
                    ForEach(client.topics) { item in
                        Button {
                            topic = item
                            category = .all
                            tab = 0
                        } label: {
                            HStack {
                                Label(item.name, systemImage: "number")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(client.files.filter { $0.topicId == item.id }.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Kategori")
        }
    }
}

// MARK: - Transfer

private struct TransferView: View {
    @EnvironmentObject private var client: TDClient

    var body: some View {
        NavigationStack {
            Group {
                if client.transfers.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Belum ada transfer").font(.headline)
                        Text("Upload dan download akan muncul di sini.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding()
                } else {
                    List(client.transfers) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: item.kind == .upload
                                      ? "arrow.up.circle" : "arrow.down.circle")
                                    .foregroundStyle(.secondary)
                                Text(item.name).lineLimit(1)
                                Spacer()
                                Text(item.state.rawValue)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text("\(item.kind.rawValue) • \(item.sizeText)")
                                .font(.caption).foregroundStyle(.secondary)
                            if item.state == .running, let progress = item.progress {
                                ProgressView(value: progress)
                            }
                            if !item.detail.isEmpty {
                                Text(item.detail).font(.caption).foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Transfer")
            .toolbar {
                if !client.transfers.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Bersihkan") { client.clearFinishedTransfers() }
                    }
                }
            }
        }
    }
}

// MARK: - Pengaturan

private struct SettingsView: View {
    @EnvironmentObject private var client: TDClient
    @AppStorage("app_lock_enabled") private var appLockEnabled = false
    @State private var confirmClearCache = false
    @State private var confirmLogout = false
    @State private var confirmWipe = false

    private var totalSize: Int64 { client.files.reduce(0) { $0 + $1.size } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Akun & Drive") {
                    LabeledContent("Status", value: client.connectionText)
                    LabeledContent("Grup", value: "TeleDrive Storage")
                    LabeledContent("Jumlah file", value: "\(client.files.count)")
                    LabeledContent("Total ukuran",
                                   value: ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))
                    Button {
                        Task { await client.loadStorage() }
                    } label: {
                        Label("Muat Ulang Daftar File", systemImage: "arrow.clockwise")
                    }
                }
                Section {
                    Toggle("Kunci Aplikasi (Face ID / PIN)", isOn: $appLockEnabled)
                } header: {
                    Text("Keamanan")
                } footer: {
                    Text("Sesi TeleDrive adalah sesi akun Telegram penuh. Aktifkan verifikasi dua langkah Telegram dan periksa Perangkat Terhubung secara berkala. API ID/Hash dan kunci database tersimpan di Keychain HP ini.")
                }
                Section {
                    Button {
                        confirmClearCache = true
                    } label: {
                        Label("Bersihkan Cache Download", systemImage: "trash")
                    }
                } header: {
                    Text("Penyimpanan")
                } footer: {
                    Text("Cache yang dibersihkan bisa diunduh ulang dari Telegram. File di grup tidak terhapus.")
                }
                Section {
                    Button(role: .destructive) {
                        confirmLogout = true
                    } label: {
                        Label("Keluar Telegram", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    Button(role: .destructive) {
                        confirmWipe = true
                    } label: {
                        Label("Keluar & Hapus API ID/Hash", systemImage: "key.slash")
                    }
                } footer: {
                    Text("Keluar menghapus sesi dan data lokal di HP ini. File di grup Telegram tetap ada.")
                }
                Section("Tentang") {
                    LabeledContent("Versi", value: "0.2.0")
                    LabeledContent("Mesin", value: "TDLib (tanpa backend)")
                }
            }
            .navigationTitle("Pengaturan")
            .confirmationDialog("Bersihkan cache download?",
                                isPresented: $confirmClearCache, titleVisibility: .visible) {
                Button("Bersihkan", role: .destructive) {
                    Task { await client.clearCache() }
                }
                Button("Batal", role: .cancel) {}
            }
            .confirmationDialog("Keluar dari Telegram di app ini?",
                                isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Keluar", role: .destructive) {
                    Task { await client.logout() }
                }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Sesi dan data lokal dihapus. File di grup Telegram tetap ada.")
            }
            .confirmationDialog("Keluar dan hapus API ID/Hash dari Keychain?",
                                isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Keluar & Hapus", role: .destructive) {
                    Task { await client.logout(removeCredentials: true) }
                }
                Button("Batal", role: .cancel) {}
            }
        }
    }
}

// MARK: - Upload

private struct UploadSheet: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.dismiss) private var dismiss
    let urls: [URL]
    let initialTopic: DriveTopic?
    @State private var selectedTopicId: Int = 0
    @State private var started = false

    private var totalSize: Int64 {
        urls.reduce(0) { sum, url in
            let accessed = url.startAccessingSecurityScopedResource()
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if accessed { url.stopAccessingSecurityScopedResource() }
            return sum + Int64(size)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("File (\(urls.count))") {
                    ForEach(urls, id: \.self) { url in
                        Label(url.lastPathComponent, systemImage: "doc")
                            .lineLimit(1)
                    }
                    LabeledContent("Total ukuran",
                                   value: ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))
                }
                Section("Upload ke topic") {
                    Picker("Topic", selection: $selectedTopicId) {
                        ForEach(client.topics) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button(started ? "Mengupload…" : "Upload") {
                        started = true
                        let target = client.topics.first(where: { $0.id == selectedTopicId })
                        Task {
                            await client.enqueueUploads(urls, topic: target)
                            dismiss()
                        }
                    }
                    .disabled(started)
                } footer: {
                    Text("Upload berjalan satu per satu untuk menghindari flood wait Telegram. Batas file 2 GB. Lihat progres di tab Transfer; jangan tutup app saat upload file besar.")
                }
            }
            .navigationTitle("Upload")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Batal") { dismiss() }.disabled(started)
                }
            }
            .onAppear {
                if let initialTopic { selectedTopicId = initialTopic.id }
                else if let general = client.topics.first(where: { $0.isGeneral }) {
                    selectedTopicId = general.id
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Detail & preview

private struct FileDetailView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.dismiss) private var dismiss
    let file: DriveFile
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var showPreview = false
    @State private var zoom: CGFloat = 1

    private var live: DriveFile {
        client.files.first(where: { $0.id == file.id }) ?? file
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    preview
                    VStack(alignment: .leading, spacing: 8) {
                        Text(live.name).font(.headline)
                        LabeledContent("Ukuran", value: live.sizeText)
                        LabeledContent("Kategori", value: live.category.rawValue)
                        LabeledContent("Tanggal", value: live.date.formatted(date: .long, time: .shortened))
                        if !live.mimeType.isEmpty {
                            LabeledContent("Tipe", value: live.mimeType)
                        }
                        LabeledContent("ID pesan", value: "\(live.id)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let progress = live.downloadProgress {
                        ProgressView(value: progress) {
                            Text("Mengunduh… \(Int(progress * 100))%")
                        }
                        Button("Batalkan Download", role: .destructive) {
                            Task { await client.cancelDownload(live); busy = false }
                        }
                        .buttonStyle(.bordered)
                    }

                    if live.isDownloaded, let path = live.localPath {
                        Button {
                            showPreview = true
                        } label: {
                            Label("Pratinjau", systemImage: "eye")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        ShareLink(item: URL(fileURLWithPath: path)) {
                            Label("Bagikan / Buka di App Lain", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    } else if live.downloadProgress == nil {
                        Button {
                            busy = true
                            Task { await client.download(live); busy = false }
                        } label: {
                            Label(busy ? "Mengunduh…" : "Download", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                    }

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Hapus dari Telegram", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            .navigationTitle("Detail File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tutup") { dismiss() }
                }
            }
            .confirmationDialog("Hapus file ini dari Telegram?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    Task { await client.delete(live); dismiss() }
                }
                Button("Batal", role: .cancel) {}
            } message: {
                Text(live.name)
            }
            .sheet(isPresented: $showPreview) {
                if let path = live.localPath {
                    QuickLookPreview(url: URL(fileURLWithPath: path))
                        .ignoresSafeArea()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var preview: some View {
        if live.category == .image, live.isDownloaded, let path = live.localPath,
           let image = UIImage(contentsOfFile: path) {
            Image(uiImage: image)
                .resizable().scaledToFit()
                .frame(maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .scaleEffect(zoom)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in zoom = min(max(value, 1), 4) }
                        .onEnded { _ in withAnimation { zoom = 1 } }
                )
                .accessibilityLabel("Pratinjau gambar \(live.name)")
        } else {
            Image(systemName: live.category.icon)
                .font(.system(size: 64)).foregroundStyle(.secondary)
                .frame(height: 130)
                .accessibilityHidden(true)
        }
    }
}

private struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
