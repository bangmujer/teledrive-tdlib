import SwiftUI
import UIKit
import UniformTypeIdentifiers
import LocalAuthentication
import QuickLook

/// UI native iOS polos: permukaan datar, satu warna aksen, tanpa
/// glassmorphism/gradient besar. Ikut Human Interface Guidelines.
struct ContentView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("app_lock_enabled") private var appLockEnabled = false
    @AppStorage("appearance") private var appearance = "system"
    @State private var locked = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            switch client.stage {
            case .needsApiCredentials:
                ApiSetupView()
            case .starting:
                VStack(spacing: 18) {
                    AppMark(size: 96)
                    ProgressView()
                    Text("Menyiapkan TDLib…").foregroundStyle(.secondary)
                    Text("Menghubungkan ke Telegram. Biasanya hanya beberapa detik.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if !client.statusText.isEmpty {
                        Text(client.statusText)
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Ganti API ID/Hash") { client.resetApiCredentials() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(24)
            case .closed:
                VStack(spacing: 16) {
                    AppMark()
                    Text("Sesi ditutup.").font(.headline)
                    Text("File di grup Telegram tidak terhapus.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Masuk Lagi") { client.restart() }
                        .primaryGlassButton()
                }
                .padding()
            case .waitPhone:
                PhoneView()
            case .waitCode(let hint):
                CodeView(hint: hint)
            case .waitPassword(let hint):
                PasswordView(hint: hint)
            case .needsStorageSetup:
                StorageSetupView()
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
                            .primaryGlassButton()
                    }
                }
            }
        }
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .onAppear { client.ensureStarted(); if appLockEnabled { locked = true } }
        .onChange(of: scenePhase) { phase in
            if phase == .background && appLockEnabled { locked = true }
            if phase == .active {
                Task { await client.syncFiles() }
            }
        }
        .task {
            // Auto-sync berkala selama app terbuka.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await client.syncFiles()
            }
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


// MARK: - Liquid Glass (iOS 26 native, fallback material lama)

extension View {
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 20) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    @ViewBuilder
    func glassCapsule(active: Bool) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(active ? .regular.tint(.accentColor).interactive()
                                    : .regular.interactive(),
                             in: .capsule)
        } else {
            self.background(active ? Color.accentColor : Color.secondary.opacity(0.14),
                            in: Capsule())
        }
    }

    @ViewBuilder
    func primaryGlassButton() -> some View {
        if #available(iOS 26, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    func secondaryGlassButton() -> some View {
        if #available(iOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }
}

private struct AppMark: View {
    var size: CGFloat = 84
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(red: 0, green: 0.216, blue: 0.525))
            Image(systemName: "cloud")
                .font(.system(size: size * 0.62, weight: .medium))
                .foregroundStyle(.white)
            Image(systemName: "paperplane.fill")
                .font(.system(size: size * 0.26, weight: .semibold))
                .foregroundStyle(.white)
                .offset(x: size * 0.03, y: size * 0.05)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Setup grup storage

/// Untuk akun yang belum punya grup TeleDrive Storage: buat grup forum
/// privat + topics standar otomatis, atau pilih grup yang sudah ada.
private struct StorageSetupView: View {
    @EnvironmentObject private var client: TDClient
    @State private var pendingGroup: StorageCandidate?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Siapkan Storage TeleDrive").font(.headline)
                        Text("TeleDrive menyimpan file langsung di akun Telegram kamu. Pilih tempat penyimpanannya; file tetap di Telegram, bukan di server TeleDrive.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    Button {
                        Task { await client.createStorageGroup() }
                    } label: {
                        Label("Buat Grup Baru — Direkomendasikan",
                              systemImage: "folder.badge.plus")
                    }
                    .disabled(client.isSettingUpStorage)
                    if client.isSettingUpStorage {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Menyiapkan grup dan topics…")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Grup privat khusus TeleDrive Storage dengan kategori Image, Document, Audio, Archive, Video, dan Other disiapkan otomatis. File terpisah dari chat pribadi.")
                }
                Section {
                    Button {
                        Task { await client.useSavedMessages() }
                    } label: {
                        Label("Pakai Pesan Tersimpan", systemImage: "bookmark")
                    }
                    .disabled(client.isSettingUpStorage)
                } header: {
                    Text("Tanpa Grup")
                } footer: {
                    Text("File disimpan di Pesan Tersimpan akun ini. Tidak ada topics di sana, kategori tetap dibaca dari tipe file, dan file lain di Pesan Tersimpan ikut tampil.")
                }
                if !client.candidateGroups.isEmpty {
                Section("Atau Pilih Grup Saya") {
                    ForEach(client.candidateGroups) { group in
                        Button {
                            pendingGroup = group
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title).foregroundStyle(.primary)
                                    Text(group.isOwner
                                         ? (group.isForum
                                            ? "Milik sendiri · Sudah forum/topics"
                                            : "Milik sendiri · Belum forum — akan diaktifkan")
                                         : "Admin · Sudah forum · Owner bisa mencabut hak sewaktu-waktu")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(client.isSettingUpStorage)
                    }
                }
                }
                Section {
                    Button {
                        Task { await client.loadStorage() }
                    } label: {
                        Label("Coba Cari Lagi", systemImage: "arrow.clockwise")
                    }
                }
            }
            .navigationTitle("TeleDrive")
            .confirmationDialog("Gunakan grup ini sebagai storage?",
                                isPresented: Binding(
                                    get: { pendingGroup != nil },
                                    set: { if !$0 { pendingGroup = nil } }),
                                titleVisibility: .visible) {
                Button("Gunakan Grup Ini") {
                    if let pendingGroup {
                        Task { await client.selectStorageGroup(pendingGroup) }
                    }
                    pendingGroup = nil
                }
                Button("Kembali", role: .cancel) { pendingGroup = nil }
            } message: {
                Text("TeleDrive akan memakai \(pendingGroup?.title ?? "grup ini") untuk menyimpan file, melengkapi topics standar yang belum ada. File yang sudah ada di grup mungkin ikut tampil.")
            }
        }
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
            VStack(spacing: 22) {
                AppMark(size: 92)
                    .padding(.top, 12)
                VStack(spacing: 8) {
                    Text(step).font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0, green: 0.216, blue: 0.525))
                        .textCase(.uppercase)
                        .tracking(1.2)
                    Text(title).font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                content
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ApiSetupView: View {
    @EnvironmentObject private var client: TDClient
    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var showHash = false
    @State private var showWelcome = true

    var body: some View {
        if showWelcome {
            AuthScaffold(step: "Selamat datang", title: "Storage Telegram kamu, terorganisir.",
                         subtitle: "TeleDrive memakai akun Telegram kamu sendiri untuk menyimpan file. Tidak ada akun TeleDrive dan tidak ada server perantara.") {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .foregroundStyle(Color(red: 0, green: 0.216, blue: 0.525))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Akun tetap milik kamu").font(.subheadline.weight(.semibold))
                                Text("Sesi login yang dibuat adalah sesi akun Telegram penuh di HP ini — hanya lanjutkan di perangkat yang kamu percaya, dan aktifkan verifikasi dua langkah Telegram.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lock.shield")
                                .foregroundStyle(Color(red: 0, green: 0.216, blue: 0.525))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Kredensial tersimpan di HP").font(.subheadline.weight(.semibold))
                                Text("API ID, API Hash, dan sesi tersimpan aman di HP ini dengan database terenkripsi. Tidak ada server TeleDrive yang menerima kredensialmu.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(18)
                    .glassCard(cornerRadius: 24)
                    Text("Sebelum lanjut, siapkan API ID & API Hash dari my.telegram.org.")
                        .font(.subheadline).multilineTextAlignment(.center)
                    Button("Hubungkan Telegram") { showWelcome = false }
                        .primaryGlassButton()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                    Text("Tidak perlu daftar akun TeleDrive.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else {
        AuthScaffold(step: "Langkah 1 dari 3", title: "Hubungkan akun Telegram",
                     subtitle: "Telegram mewajibkan API ID & API Hash untuk mengenali aplikasi yang terhubung. Keduanya diterbitkan Telegram, bukan TeleDrive, dan tersimpan di Keychain HP ini.") {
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
                .primaryGlassButton()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(apiId.isEmpty || apiHash.isEmpty)
                HStack(spacing: 12) {
                    VStack(spacing: 6) {
                        PasteButton(payloadType: String.self) { strings in
                            if let value = strings.first {
                                apiId = value.filter { $0.isNumber }
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        Text("Tempel API ID").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 6) {
                        PasteButton(payloadType: String.self) { strings in
                            if let value = strings.first {
                                apiHash = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        Text("Tempel API Hash").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                DisclosureGroup("Di mana saya mendapatkan API ID & Hash?") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Buka my.telegram.org, login dengan nomor HP Telegram, masuk menu API development tools, lalu buat aplikasi untuk mendapatkan API ID dan API Hash.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Link("Buka my.telegram.org",
                             destination: URL(string: "https://my.telegram.org")!)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
                Text("Jangan bagikan API Hash ke siapa pun dan jangan commit ke repo.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                     subtitle: "Nomor HP akun Telegram kamu, lengkap dengan kode negara (contoh +62 untuk Indonesia, tanpa angka 0 di depan nomor).") {
            VStack(spacing: 14) {
                TextField("Nomor HP (+62…)", text: $phone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                Button(busy ? "Mengirim…" : "Kirim Kode") {
                    busy = true
                    Task { await client.sendPhone(phone); busy = false }
                }
                .primaryGlassButton()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(busy || phone.count < 8)
                Text("Penting: ini menghubungkan akun Telegram kamu. TeleDrive membuat sesi login Telegram penuh di HP ini, bukan akun khusus storage. Kamu bisa memeriksa dan mengakhiri sesi aktif lewat Pengaturan Telegram.")
                    .font(.footnote).foregroundStyle(.secondary)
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
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospaced())
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendCode(code); busy = false }
                }
                .primaryGlassButton()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(busy || code.isEmpty)
                Text("Kode bisa masuk ke aplikasi Telegram di perangkat lain yang sudah login, bukan selalu lewat SMS.")
                    .font(.footnote).foregroundStyle(.secondary)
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
    @State private var showPassword = false

    var body: some View {
        AuthScaffold(step: "Verifikasi dua langkah", title: "Password 2FA",
                     subtitle: hint.isEmpty ? "Akun ini memakai verifikasi dua langkah." : "Petunjuk: \(hint)") {
            VStack(spacing: 14) {
                HStack {
                    if showPassword {
                        TextField("Password 2FA", text: $password)
                    } else {
                        SecureField("Password 2FA", text: $password)
                    }
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                    }
                    .accessibilityLabel(showPassword ? "Sembunyikan password" : "Tampilkan password")
                }
                .textFieldStyle(.roundedBorder)
                Text("Ini password verifikasi dua langkah Telegram, bukan PIN kunci HP. Password tidak disimpan TeleDrive.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendPassword(password); busy = false }
                }
                .primaryGlassButton()
                .controlSize(.large)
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
    @State private var specialFilter = ""

    var body: some View {
        TabView(selection: $tab) {
            HomeView(category: $category, topic: $topic, specialFilter: $specialFilter)
                .tabItem { Label("Beranda", systemImage: "folder") }
                .tag(0)
            CategoryView(tab: $tab, category: $category, topic: $topic, specialFilter: $specialFilter)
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
    @Binding var specialFilter: String
    @AppStorage("compact_rows") private var compactRows = false
    @State private var query = ""
    @State private var advancedFilter = ""
    @State private var selecting = false
    @State private var selectedIds: Set<Int64> = []
    @State private var confirmBatchDelete = false
    @State private var sort: SortMode = .newest
    @State private var grid = false
    @State private var showImporter = false
    @State private var pendingUploads: [URL] = []
    @State private var showUploadSheet = false
    @State private var selected: DriveFile?
    @State private var pendingDelete: DriveFile?
    @State private var renaming: DriveFile?
    @State private var renameText = ""

    private var visible: [DriveFile] {
        var result = client.files
        if specialFilter == "trash" {
            result = result.filter { client.trashIds.contains($0.id) }
        } else {
            result = result.filter { !client.trashIds.contains($0.id) }
        }
        if category != .all { result = result.filter { $0.category == category } }
        if let topic { result = result.filter { $0.topicId == topic.id } }
        switch specialFilter {
        case "favorite":
            result = result.filter { client.favorites.contains($0.id) }
        case "recent":
            result = result.filter { client.recent[$0.id] != nil }
                .sorted { (client.recent[$0.id] ?? .distantPast) > (client.recent[$1.id] ?? .distantPast) }
        case "offline":
            result = result.filter { client.keepOffline.contains($0.id) }
        case "smart:pdf-big":
            result = result.filter { $0.name.lowercased().hasSuffix(".pdf") && $0.size > 10_000_000 }
        case "smart:this-month":
            let start = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
            result = result.filter { $0.date >= start }
        case "smart:archive":
            result = result.filter { $0.category == .archive }
        case "smart:large":
            result = result.filter { $0.size > 100_000_000 }
        default:
            if specialFilter.hasPrefix("folder:"),
               let folderId = UUID(uuidString: String(specialFilter.dropFirst(7))),
               let folder = client.folders.first(where: { $0.id == folderId }) {
                result = result.filter { folder.fileIds.contains($0.id) }
            }
        }
        switch advancedFilter {
        case "size-10": result = result.filter { $0.size > 10_000_000 }
        case "size-100": result = result.filter { $0.size > 100_000_000 }
        case "ext-pdf": result = result.filter { $0.name.lowercased().hasSuffix(".pdf") }
        case "ext-zip": result = result.filter { $0.category == .archive }
        case "downloaded": result = result.filter { $0.isDownloaded }
        default: break
        }
        if !query.isEmpty {
            result = result.filter {
                client.displayName($0).localizedCaseInsensitiveContains(query)
                || $0.name.localizedCaseInsensitiveContains(query)
                || $0.fileExtension.localizedCaseInsensitiveContains(query)
                || $0.category.rawValue.localizedCaseInsensitiveContains(query)
            }
        }
        if specialFilter == "recent" { return result }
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
                storageSummary
                categoryChips
                Divider()
                content
            }
            .navigationTitle("TeleDrive")
            .safeAreaInset(edge: .bottom) {
                if selecting { batchBar }
            }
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
                    Menu {
                        Picker("Topic", selection: $topic) {
                            Text("Semua Topic").tag(DriveTopic?.none)
                            ForEach(client.topics) { item in
                                Text(item.name).tag(DriveTopic?.some(item))
                            }
                        }
                        Picker("Koleksi", selection: $specialFilter) {
                            Text("Semua").tag("")
                            Text("Favorit").tag("favorite")
                            Text("Terakhir Dibuka").tag("recent")
                            Text("Offline").tag("offline")
                            Text("Sampah").tag("trash")
                        }
                        Picker("Filter lanjutan", selection: $advancedFilter) {
                            Text("Tanpa filter").tag("")
                            Text("Ukuran > 10 MB").tag("size-10")
                            Text("Ukuran > 100 MB").tag("size-100")
                            Text("Hanya PDF").tag("ext-pdf")
                            Text("Hanya arsip").tag("ext-zip")
                            Text("Sudah terdownload").tag("downloaded")
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                        .accessibilityLabel("Filter lanjutan")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selecting.toggle()
                        if !selecting { selectedIds = [] }
                    } label: {
                        Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
                    }
                    .accessibilityLabel(selecting ? "Selesai memilih" : "Pilih banyak file")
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
            .confirmationDialog("Pindah ke Sampah?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    if let pendingDelete { client.moveToTrash(pendingDelete) }
                    pendingDelete = nil
                }
                Button("Batal", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("File tetap ada di Telegram sampai dihapus permanen dari Sampah.")
            }
            .alert("Rename Tampilan", isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Nama tampilan", text: $renameText)
                Button("Simpan") {
                    if let renaming { client.renameDisplay(renaming, name: renameText) }
                    renaming = nil
                }
                Button("Batal", role: .cancel) { renaming = nil }
            } message: {
                Text("Hanya nama tampilan di app ini. Nama asli di Telegram tidak berubah.")
            }
        }
    }

    private func tapFile(_ file: DriveFile) {
        if selecting {
            if selectedIds.contains(file.id) { selectedIds.remove(file.id) }
            else { selectedIds.insert(file.id) }
        } else {
            client.markRecent(file)
            selected = file
        }
    }

    private var batchFiles: [DriveFile] {
        client.files.filter { selectedIds.contains($0.id) }
    }

    private var batchBar: some View {
        HStack(spacing: 4) {
            Text("\(selectedIds.count) dipilih").font(.subheadline)
            Spacer()
            Button("Favorit") { client.favoriteBatch(batchFiles, favorite: true) }
            Button("Download") { Task { await client.downloadBatch(batchFiles) } }
            Button("Hapus", role: .destructive) { confirmBatchDelete = true }
                .disabled(selectedIds.isEmpty)
            Button("Selesai") { selecting = false; selectedIds = [] }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassCard(cornerRadius: 28)
        .padding(.horizontal, 12).padding(.bottom, 6)
        .confirmationDialog("Pindah \(selectedIds.count) file ke Sampah?",
                            isPresented: $confirmBatchDelete, titleVisibility: .visible) {
            Button("Hapus", role: .destructive) {
                let batch = batchFiles
                Task { await client.deleteBatch(batch) }
                selecting = false
                selectedIds = []
            }
            Button("Batal", role: .cancel) {}
        }
    }

    private var specialChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Semua", active: specialFilter.isEmpty) { specialFilter = "" }
                chip(title: "Favorit", active: specialFilter == "favorite") { specialFilter = "favorite" }
                chip(title: "Terakhir Dibuka", active: specialFilter == "recent") { specialFilter = "recent" }
                chip(title: "Offline", active: specialFilter == "offline") { specialFilter = "offline" }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
    }

    private var storageSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(client.isConnected ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("\(client.storageChatTitle) • \(client.connectionText)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text("Unlimited")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(client.totalSizeText)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                Text("dari total tidak terbatas")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("\(client.files.count) file tersimpan · Maks. 2 GB per file")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                        .primaryGlassButton()
                }
                Spacer()
            }
            .padding(.horizontal, 32)
        } else if grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                    ForEach(visible) { file in
                        Button { tapFile(file) } label: {
                            GridCell(file: file)
                                .overlay(alignment: .topTrailing) {
                                    if selecting {
                                        Image(systemName: selectedIds.contains(file.id)
                                              ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(Color.accentColor)
                                            .padding(6)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        } else {
            List(visible) { file in
                Button { tapFile(file) } label: {
                    HStack(spacing: 10) {
                        if selecting {
                            Image(systemName: selectedIds.contains(file.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(Color.accentColor)
                        }
                        FileRow(file: file, compact: compactRows,
                                isFavorite: client.favorites.contains(file.id),
                                isOffline: client.keepOffline.contains(file.id))
                    }
                }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { pendingDelete = file } label: {
                            Label("Hapus", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button { tapFile(file) } label: {
                            Label("Detail", systemImage: "info.circle")
                        }
                        Button { client.toggleFavorite(file) } label: {
                            Label(client.favorites.contains(file.id) ? "Hapus Favorit" : "Favorit",
                                  systemImage: "star")
                        }
                        if !file.isDownloaded {
                            Button { Task { await client.download(file) } } label: {
                                Label("Download", systemImage: "arrow.down.circle")
                            }
                        }
                        Button {
                            renaming = file
                            renameText = client.displayName(file)
                        } label: { Label("Rename Tampilan", systemImage: "pencil") }
                        Button {
                            Task {
                                if let link = await client.messageLink(file) {
                                    UIPasteboard.general.string = link
                                }
                            }
                        } label: { Label("Salin Link Telegram", systemImage: "link") }
                        if client.trashIds.contains(file.id) {
                            Button { client.restoreFromTrash(file) } label: {
                                Label("Pulihkan", systemImage: "arrow.uturn.backward")
                            }
                            Button(role: .destructive) {
                                Task { await client.deletePermanently(file) }
                            } label: { Label("Hapus Permanen", systemImage: "trash.slash") }
                        } else {
                            Button(role: .destructive) { pendingDelete = file } label: {
                                Label("Pindah ke Sampah", systemImage: "trash")
                            }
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
                .glassCapsule(active: active)
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : [.isButton])
    }
}


private struct FileThumbnail: View {
    @EnvironmentObject private var client: TDClient
    let file: DriveFile
    var size: CGFloat = 42
    @State private var image: UIImage?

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
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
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
            if let data = file.thumbnailData, let img = UIImage(data: data) {
                image = img
            }
            if file.thumbnailFileId != 0,
               let path = await client.downloadThumbnail(fileId: file.thumbnailFileId),
               let img = UIImage(contentsOfFile: path) {
                image = img
            }
        }
    }
}

private struct FileRow: View {
    let file: DriveFile
    var compact: Bool = false
    var isFavorite: Bool = false
    var isOffline: Bool = false
    var body: some View {
        HStack(spacing: 12) {
            FileThumbnail(file: file, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).lineLimit(2)
                Text("\(file.sizeText) • \(file.date.formatted(date: .abbreviated, time: .shortened)) • \(file.category.rawValue)")
                    .font(.caption).foregroundStyle(.secondary)
                if let progress = file.downloadProgress {
                    ProgressView(value: progress)
                }
            }
            Spacer()
            if isFavorite {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
                    .accessibilityLabel("Favorit")
            }
            if isOffline {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Tersimpan offline")
            }
            if file.isDownloaded {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Sudah terdownload")
            }
        }
        .padding(.vertical, compact ? 1 : 4)
        .contentShape(Rectangle())
    }
}

private struct GridCell: View {
    @EnvironmentObject private var client: TDClient
    let file: DriveFile
    var body: some View {
        VStack(spacing: 6) {
            FileThumbnail(file: file, size: 72)
            Text(client.displayName(file))
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .multilineTextAlignment(.center)
            Text(file.sizeText).font(.caption2).foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

// MARK: - Kategori

private struct CategoryView: View {
    @EnvironmentObject private var client: TDClient
    @Binding var tab: Int
    @Binding var category: DriveCategory
    @Binding var topic: DriveTopic?
    @Binding var specialFilter: String
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var renamingFolder: VirtualFolder?
    @State private var renameText = ""
    @State private var showDuplicates = false

    private func open(filter: String) {
        specialFilter = filter
        category = .all
        topic = nil
        tab = 0
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Ringkasan Storage") {
                    LabeledContent("Total file", value: "\(client.files.count)")
                    LabeledContent("Total ukuran",
                                   value: ByteCountFormatter.string(
                                       fromByteCount: client.files.reduce(0) { $0 + $1.size },
                                       countStyle: .file))
                    LabeledContent("Terdownload",
                                   value: "\(client.files.filter { $0.isDownloaded }.count)")
                    LabeledContent("Favorit", value: "\(client.favorites.count)")
                    LabeledContent("Offline", value: "\(client.keepOffline.count)")
                    ForEach(DriveCategory.allCases.filter { $0 != .all }) { item in
                        let size = client.files.filter { $0.category == item }
                            .reduce(Int64(0)) { $0 + $1.size }
                        if size > 0 {
                            LabeledContent(item.rawValue,
                                           value: ByteCountFormatter.string(
                                               fromByteCount: size, countStyle: .file))
                        }
                    }
                    if let largest = client.files.max(by: { $0.size < $1.size }) {
                        LabeledContent("File terbesar",
                                       value: "\(client.displayName(largest)) · \(largest.sizeText)")
                    }
                    Button {
                        showDuplicates = true
                    } label: {
                        HStack {
                            Label("File Duplikat", systemImage: "doc.on.doc")
                            Spacer()
                            Text("\(client.duplicateGroups.count) grup")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Kategori") {
                    ForEach(DriveCategory.allCases.filter { $0 != .all }) { item in
                        Button {
                            category = item
                            specialFilter = ""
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
                                let items = client.files.filter { $0.category == item }
                                Text("\(items.count) · \(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.size }, countStyle: .file))")
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
                Section("Topic Telegram") {
                    ForEach(client.topics) { item in
                        Button {
                            topic = item
                            category = .all
                            specialFilter = ""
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
                Section {
                    ForEach(client.folders) { folder in
                        Button {
                            open(filter: "folder:\(folder.id.uuidString)")
                        } label: {
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(folder.fileIds.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                client.deleteFolder(folder)
                            } label: { Label("Hapus", systemImage: "trash") }
                            Button {
                                renamingFolder = folder
                                renameText = folder.name
                            } label: { Label("Ubah Nama", systemImage: "pencil") }
                        }
                    }
                    Button {
                        showNewFolder = true
                    } label: {
                        Label("Folder Virtual Baru", systemImage: "folder.badge.plus")
                    }
                } header: {
                    Text("Folder Virtual")
                } footer: {
                    Text("Folder virtual hanya ada di HP ini, tidak tersinkron ke perangkat lain. Backup metadata di Pengaturan supaya tidak hilang.")
                }
                Section("Smart Collection") {
                    smartRow("PDF > 10 MB", icon: "doc.text", filter: "smart:pdf-big")
                    smartRow("Bulan Ini", icon: "calendar", filter: "smart:this-month")
                    smartRow("Semua Arsip", icon: "archivebox", filter: "smart:archive")
                    smartRow("File Besar > 100 MB", icon: "externaldrive", filter: "smart:large")
                    smartRow("Favorit", icon: "star", filter: "favorite")
                    smartRow("Terakhir Dibuka", icon: "clock", filter: "recent")
                    smartRow("Offline", icon: "arrow.down.circle", filter: "offline")
                }
            }
            .navigationTitle("Kategori")
            .alert("Folder Virtual Baru", isPresented: $showNewFolder) {
                TextField("Nama folder", text: $newFolderName)
                Button("Buat") {
                    client.createFolder(name: newFolderName)
                    newFolderName = ""
                }
                Button("Batal", role: .cancel) { newFolderName = "" }
            }
            .alert("Ubah Nama Folder", isPresented: Binding(
                get: { renamingFolder != nil },
                set: { if !$0 { renamingFolder = nil } }
            )) {
                TextField("Nama folder", text: $renameText)
                Button("Simpan") {
                    if let renamingFolder {
                        client.renameFolder(renamingFolder, name: renameText)
                    }
                    renamingFolder = nil
                }
                Button("Batal", role: .cancel) { renamingFolder = nil }
            }
            .sheet(isPresented: $showDuplicates) {
                DuplicatesView().environmentObject(client)
            }
        }
    }

    private func smartRow(_ title: String, icon: String, filter: String) -> some View {
        Button {
            open(filter: filter)
        } label: {
            Label(title, systemImage: icon).foregroundStyle(.primary)
        }
    }
}

private struct DuplicatesView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: DriveFile?

    var body: some View {
        NavigationStack {
            Group {
                if client.duplicateGroups.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 40)).foregroundStyle(.green)
                        Text("Tidak ada duplikat").font(.headline)
                        Text("Tidak ditemukan file dengan nama, ukuran, dan tipe yang sama.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    List {
                        ForEach(Array(client.duplicateGroups.enumerated()), id: \.offset) { _, group in
                            Section(group.first?.name ?? "Duplikat") {
                                ForEach(group) { file in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.sizeText).font(.subheadline)
                                            Text(file.date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(role: .destructive) {
                                            pendingDelete = file
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("File Duplikat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tutup") { dismiss() }
                }
            }
            .confirmationDialog("Hapus salinan ini dari Telegram?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    if let pendingDelete { client.moveToTrash(pendingDelete) }
                    pendingDelete = nil
                }
                Button("Batal", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete?.name ?? "")
            }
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
                            if item.kind == .upload, item.state == .failed,
                               item.sourcePath != nil {
                                Button("Retry Upload") {
                                    Task { await client.retryUpload(item) }
                                }
                                .font(.subheadline)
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
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("compact_rows") private var compactRows = false
    @State private var showBackupImporter = false
    @State private var backupURL: URL?
    @State private var confirmClearCache = false
    @State private var confirmLogout = false
    @State private var confirmWipe = false
    @State private var confirmDeleteLocal = false

    private var totalSize: Int64 { client.files.reduce(0) { $0 + $1.size } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Profil") {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.15))
                                .frame(width: 56, height: 56)
                            if let path = client.profilePhotoPath,
                               let image = UIImage(contentsOfFile: path) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 56)
                                    .clipShape(Circle())
                            } else {
                                Text(client.profileInitials)
                                    .font(.title3.bold()).foregroundStyle(Color.accentColor)
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(client.profileName.isEmpty ? "Pengguna Telegram" : client.profileName)
                                .font(.headline)
                            Text(client.profileUsername.isEmpty
                                 ? "Username belum diatur"
                                 : "@\(client.profileUsername)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(client.maskedPhone)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    LabeledContent("ID Telegram",
                                   value: client.profileUserId == 0 ? "Tidak tersedia" : "\(client.profileUserId)")
                        .contextMenu {
                            if client.profileUserId != 0 {
                                Button {
                                    UIPasteboard.general.string = "\(client.profileUserId)"
                                } label: { Label("Salin ID Telegram", systemImage: "doc.on.doc") }
                            }
                        }
                    LabeledContent("Koneksi", value: client.connectionText)
                    LabeledContent("Kunci aplikasi", value: appLockEnabled ? "Aktif" : "Nonaktif")
                    LabeledContent("API ID", value: client.maskedApiId)
                    LabeledContent("Sesi Telegram aktif",
                                   value: client.activeSessionCount < 0
                                       ? "Tidak tersedia"
                                       : "\(client.activeSessionCount) perangkat")
                    Text("API Hash tidak pernah ditampilkan. Periksa sesi aktif lewat Pengaturan Telegram.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Akun & Drive") {
                    LabeledContent("Status", value: client.connectionText)
                    LabeledContent("Grup", value: client.storageChatTitle)
                    LabeledContent("Jenis storage",
                                   value: client.isSavedMessagesStorage
                                       ? "Pesan Tersimpan" : "Grup privat · Forum")
                    if !client.storageWarning.isEmpty {
                        Text(client.storageWarning)
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    LabeledContent("Jumlah file", value: "\(client.files.count)")
                    LabeledContent("Total ukuran", value: client.totalSizeText)
                    LabeledContent("Kapasitas total", value: "Unlimited")
                    LabeledContent("Maks. per file", value: "2 GB")
                    Button {
                        Task { await client.loadStorage() }
                    } label: {
                        Label("Muat Ulang Daftar File", systemImage: "arrow.clockwise")
                    }
                    Button {
                        Task { await client.changeStorageGroup() }
                    } label: {
                        Label("Ganti Grup Storage (file lama tidak ikut pindah)", systemImage: "folder.badge.gearshape")
                    }
                    Button {
                        Task { await client.startMigration() }
                    } label: {
                        Label("Pindah Storage + Migrasi File", systemImage: "arrow.right.doc.on.clipboard")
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
                    Button(role: .destructive) {
                        confirmDeleteLocal = true
                    } label: {
                        Label("Hapus Data Lokal TeleDrive", systemImage: "trash")
                    }
                    Text("Keluar menghapus sesi dan data lokal di HP ini. File di grup Telegram tetap ada.")
                }
                Section("Kesehatan Storage") {
                    LabeledContent("Total file", value: "\(client.files.count)")
                    LabeledContent("Terdownload",
                                   value: "\(client.files.filter { $0.isDownloaded }.count)")
                    LabeledContent("Grup duplikat", value: "\(client.duplicateGroups.count)")
                    LabeledContent("Folder virtual", value: "\(client.folders.count)")
                    Button {
                        Task { await client.loadStorage() }
                    } label: {
                        Label("Periksa Ulang dari Telegram", systemImage: "arrow.triangle.2.circlepath")
                    }
                    ForEach(DriveCategory.allCases.filter { $0 != .all }) { item in
                        let downloaded = client.files.filter { $0.category == item && $0.isDownloaded }
                        if !downloaded.isEmpty {
                            LabeledContent("Cache \(item.rawValue)",
                                           value: ByteCountFormatter.string(
                                               fromByteCount: downloaded.reduce(0) { $0 + $1.size },
                                               countStyle: .file))
                        }
                    }
                }
                Section {
                    Button {
                        backupURL = client.exportBackup()
                    } label: {
                        Label("Buat File Backup Metadata", systemImage: "square.and.arrow.up")
                    }
                    if let backupURL {
                        ShareLink(item: backupURL) {
                            Label("Bagikan Backup", systemImage: "doc.badge.arrow.up")
                        }
                    }
                    Button {
                        showBackupImporter = true
                    } label: {
                        Label("Pulihkan dari Backup", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Backup Metadata")
                } footer: {
                    Text("Backup berisi folder virtual, favorit, riwayat terakhir dibuka, dan tanda offline. Tidak berisi API Hash, OTP, password, atau sesi Telegram.")
                }
                Section("Tampilan") {
                    Picker("Tema", selection: $appearance) {
                        Text("Ikut Sistem").tag("system")
                        Text("Terang").tag("light")
                        Text("Gelap").tag("dark")
                    }
                    Toggle("Baris Kompak", isOn: $compactRows)
                }
                Section("Tentang") {
                    LabeledContent("Versi", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.5.1")
                    LabeledContent("Mesin", value: "TDLib (tanpa backend)")
                }
            }
            .navigationTitle("Pengaturan")
            .fileImporter(isPresented: $showBackupImporter,
                          allowedContentTypes: [.json]) { result in
                if case .success(let url) = result {
                    client.importBackup(from: url)
                }
            }
            .confirmationDialog("Bersihkan cache download?",
                                isPresented: $confirmClearCache, titleVisibility: .visible) {
                Button("Bersihkan", role: .destructive) {
                    Task { await client.clearCache() }
                }
                Button("Batal", role: .cancel) {}
            }
            .confirmationDialog("Hapus data lokal TeleDrive?",
                                isPresented: $confirmDeleteLocal, titleVisibility: .visible) {
                Button("Hapus Data Lokal", role: .destructive) {
                    Task { await client.deleteLocalData() }
                }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Metadata lokal, antrean transfer, dan cache di HP ini dihapus permanen. File di Telegram, sesi login, dan API ID/Hash tidak terhapus.")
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

/// Daftar nama isi ZIP dari central directory (tanpa ekstrak).
private func zipEntries(path: String) -> [String] {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          data.count > 22 else { return [] }
    let bytes = [UInt8](data)
    func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
    func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
    var eocd = -1
    var i = bytes.count - 22
    while i >= 0 {
        if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
            eocd = i; break
        }
        i -= 1
    }
    guard eocd >= 0 else { return [] }
    var offset = u32(eocd + 16)
    var names: [String] = []
    while offset + 46 <= bytes.count,
          bytes[offset] == 0x50, bytes[offset + 1] == 0x4B,
          bytes[offset + 2] == 0x01, bytes[offset + 3] == 0x02 {
        let nameLen = u16(offset + 28)
        let extraLen = u16(offset + 30)
        let commentLen = u16(offset + 32)
        let start = offset + 46
        guard start + nameLen <= bytes.count else { break }
        names.append(String(bytes: bytes[start..<start + nameLen], encoding: .utf8) ?? "?")
        offset = start + nameLen + extraLen + commentLen
    }
    return names
}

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
                        Text(client.displayName(live)).font(.headline)
                        LabeledContent("Ukuran", value: live.sizeText)
                        LabeledContent("Kategori", value: live.category.rawValue)
                        LabeledContent("Tanggal", value: live.date.formatted(date: .long, time: .shortened))
                        if !live.mimeType.isEmpty {
                            LabeledContent("Tipe", value: live.mimeType)
                        }
                        LabeledContent("ID pesan", value: "\(live.id)")
                        LabeledContent("ID file TDLib", value: "\(live.fileId)")
                        LabeledContent("Topic",
                                       value: client.topics.first(where: { $0.id == live.topicId })?.name ?? "General")
                        LabeledContent("Status lokal",
                                       value: client.keepOffline.contains(live.id) ? "Offline"
                                           : live.isDownloaded ? "Terdownload" : "Belum terdownload")
                        if client.isSavedMessagesStorage {
                            LabeledContent("Asal file",
                                           value: live.isManaged
                                               ? "Dari TeleDrive"
                                               : "Sudah ada di Pesan Tersimpan")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if live.fileExtension == "zip", let path = client.effectivePath(for: live) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Isi Arsip").font(.headline)
                            ForEach(zipEntries(path: path).prefix(100), id: \.self) { entry in
                                Label(entry, systemImage: "doc").font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let progress = live.downloadProgress {
                        ProgressView(value: progress) {
                            Text("Mengunduh… \(Int(progress * 100))%")
                        }
                        Button("Batalkan Download", role: .destructive) {
                            Task { await client.cancelDownload(live); busy = false }
                        }
                        .secondaryGlassButton()
                    }

                    HStack(spacing: 10) {
                        Button {
                            client.toggleFavorite(live)
                        } label: {
                            Label(client.favorites.contains(live.id) ? "Favorit" : "Jadikan Favorit",
                                  systemImage: client.favorites.contains(live.id) ? "star.fill" : "star")
                                .frame(maxWidth: .infinity)
                        }
                        .secondaryGlassButton()
                        Button {
                            Task { await client.toggleKeepOffline(live) }
                        } label: {
                            Label(client.keepOffline.contains(live.id) ? "Offline Aktif" : "Simpan Offline",
                                  systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .secondaryGlassButton()
                    }

                    if !client.folders.isEmpty {
                        Menu {
                            ForEach(client.folders) { folder in
                                Button {
                                    client.toggleFile(live, in: folder)
                                } label: {
                                    Label(folder.name,
                                          systemImage: folder.fileIds.contains(live.id)
                                              ? "checkmark.circle.fill" : "folder")
                                }
                            }
                        } label: {
                            Label("Folder Virtual", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .secondaryGlassButton()
                    }

                    if let path = client.effectivePath(for: live) {
                        Button {
                            showPreview = true
                        } label: {
                            Label("Pratinjau", systemImage: "eye")
                                .frame(maxWidth: .infinity)
                        }
                        .secondaryGlassButton()
                        ShareLink(item: URL(fileURLWithPath: path)) {
                            Label("Bagikan / Buka di App Lain", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .primaryGlassButton()
                    } else if live.downloadProgress == nil {
                        Button {
                            busy = true
                            Task { await client.download(live); busy = false }
                        } label: {
                            Label(busy ? "Mengunduh…" : "Download", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .primaryGlassButton()
                        .disabled(busy)
                    }

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label(client.canDelete(live)
                              ? "Hapus dari Telegram"
                              : "Hapus Dinonaktifkan",
                              systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .secondaryGlassButton()
                    .disabled(!client.canDelete(live))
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
            .confirmationDialog("Pindah ke Sampah?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    Task { await client.deletePermanently(live); dismiss() }
                }
                Button("Batal", role: .cancel) {}
            } message: {
                Text(live.name)
            }
            .sheet(isPresented: $showPreview) {
                if let path = client.effectivePath(for: live) {
                    QuickLookPreview(url: URL(fileURLWithPath: path))
                        .ignoresSafeArea()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var preview: some View {
        if live.category == .image, let path = client.effectivePath(for: live),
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
