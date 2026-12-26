import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var client: TDClient

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.teal.opacity(0.25), Color.blue.opacity(0.12), Color(.systemBackground)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            switch client.stage {
            case .needsApiCredentials:
                ApiSetupView()
            case .starting, .closed:
                VStack(spacing: 16) {
                    Image(systemName: "cloud.fill").font(.system(size: 56)).foregroundStyle(.teal)
                    ProgressView()
                    Text(client.stage == .closed ? "Sesi ditutup. Tutup lalu buka lagi app-nya." : "Menyiapkan TDLib…")
                        .foregroundStyle(.secondary)
                }
            case .waitPhone:
                PhoneView()
            case .waitCode(let hint):
                CodeView(hint: hint)
            case .waitPassword(let hint):
                PasswordView(hint: hint)
            case .ready:
                HomeView()
            case .unsupported(let text):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                    Text(text).multilineTextAlignment(.center).padding(.horizontal)
                }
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
}

// MARK: - Setup & login

private struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.35)))
            .shadow(color: .black.opacity(0.12), radius: 24, y: 10)
            .padding(.horizontal, 20)
    }
}

private struct Header: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "cloud.fill").font(.system(size: 52)).foregroundStyle(.teal)
            Text(title).font(.title.bold())
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

private struct ApiSetupView: View {
    @EnvironmentObject private var client: TDClient
    @State private var apiId = ""
    @State private var apiHash = ""

    var body: some View {
        GlassCard {
            VStack(spacing: 18) {
                Header(title: "TeleDrive",
                       subtitle: "Tanpa backend. Isi API ID & API Hash dari my.telegram.org — tersimpan hanya di HP ini, tidak dikirim ke server mana pun selain Telegram.")
                TextField("API ID (angka)", text: $apiId)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                SecureField("API Hash", text: $apiHash)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Simpan & Lanjut") {
                    client.saveApiCredentials(id: apiId, hash: apiHash)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(apiId.isEmpty || apiHash.isEmpty)
            }
        }
    }
}

private struct PhoneView: View {
    @EnvironmentObject private var client: TDClient
    @State private var phone = "+62"
    @State private var busy = false

    var body: some View {
        GlassCard {
            VStack(spacing: 18) {
                Header(title: "Login Telegram",
                       subtitle: "Nomor HP akun Telegram yang punya grup TeleDrive Storage. Kode OTP dikirim Telegram ke app Telegram kamu.")
                TextField("Nomor HP (+62…)", text: $phone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                Button(busy ? "Mengirim…" : "Kirim Kode") {
                    busy = true
                    Task { await client.sendPhone(phone); busy = false }
                }
                .buttonStyle(.borderedProminent).tint(.teal)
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
        GlassCard {
            VStack(spacing: 18) {
                Header(title: "Kode OTP",
                       subtitle: hint.isEmpty ? "Masukkan kode yang dikirim Telegram." : "Kode dikirim untuk \(hint).")
                TextField("Kode OTP", text: $code)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospaced())
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendCode(code); busy = false }
                }
                .buttonStyle(.borderedProminent).tint(.teal)
                .disabled(busy || code.isEmpty)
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
        GlassCard {
            VStack(spacing: 18) {
                Header(title: "Password 2FA",
                       subtitle: hint.isEmpty ? "Akun ini memakai verifikasi dua langkah." : "Petunjuk: \(hint)")
                SecureField("Password 2FA", text: $password)
                    .textFieldStyle(.roundedBorder)
                Button(busy ? "Memeriksa…" : "Masuk") {
                    busy = true
                    Task { await client.sendPassword(password); busy = false }
                }
                .buttonStyle(.borderedProminent).tint(.teal)
                .disabled(busy || password.isEmpty)
            }
        }
    }
}

// MARK: - Home

private enum SortMode: String, CaseIterable {
    case newest = "Terbaru"
    case oldest = "Terlama"
    case name = "Nama"
    case largest = "Terbesar"
    case smallest = "Terkecil"
}

private struct HomeView: View {
    @EnvironmentObject private var client: TDClient
    @State private var category: DriveCategory = .all
    @State private var topic: DriveTopic?
    @State private var query = ""
    @State private var sort: SortMode = .newest
    @State private var grid = false
    @State private var showImporter = false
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
        case .name: result.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .largest: result.sort { $0.size > $1.size }
        case .smallest: result.sort { $0.size < $1.size }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                header
                categoryChips
                topicChips
                if client.isLoadingFiles {
                    Spacer()
                    ProgressView(client.statusText.isEmpty ? "Memuat…" : client.statusText)
                    Spacer()
                } else if visible.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "folder").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Belum ada file di sini").font(.headline)
                        Text("Upload file pertama pakai tombol + di bawah.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                } else if grid {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                            ForEach(visible) { file in
                                Button { selected = file } label: { GridCell(file: file) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else {
                    List(visible) { file in
                        Button { selected = file } label: { FileRow(file: file) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingDelete = file } label: {
                                    Label("Hapus", systemImage: "trash")
                                }
                            }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("TeleDrive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Urutkan", selection: $sort) {
                            ForEach(SortMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { grid.toggle() } label: {
                        Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { Task { await client.loadStorage() } } label: {
                            Label("Muat Ulang", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) { Task { await client.logout() } } label: {
                            Label("Keluar Telegram", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Spacer()
                    Button { showImporter = true } label: {
                        Label("Upload", systemImage: "plus")
                            .font(.headline)
                            .padding(.horizontal, 22).padding(.vertical, 14)
                            .background(.teal, in: Capsule())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    }
                    .padding(.trailing, 20).padding(.bottom, 12)
                }
            }
            .refreshable { await client.loadStorage() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    Task {
                        for url in urls { await client.upload(fileURL: url, topic: topic) }
                    }
                }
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

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Text("TeleDrive Storage").font(.title3.bold())
                Spacer()
                Text("\(client.files.count) file")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Cari file…", text: $query)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            if !client.statusText.isEmpty && !client.isLoadingFiles {
                Text(client.statusText).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DriveCategory.allCases) { item in
                    chip(title: item.rawValue, icon: item.icon, active: category == item) {
                        category = item
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Semua Topic", icon: "tray.full", active: topic == nil) { topic = nil }
                ForEach(client.topics) { item in
                    chip(title: item.name, icon: "number", active: topic?.id == item.id) { topic = item }
                }
            }
            .padding(.horizontal)
        }
    }

    private func chip(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(active ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(active ? Color.teal : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

private struct FileRow: View {
    let file: DriveFile
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: file.category.icon)
                .font(.title3)
                .frame(width: 42, height: 42)
                .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).lineLimit(1)
                Text("\(file.sizeText) • \(file.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                if let progress = file.downloadProgress {
                    ProgressView(value: progress).tint(.teal)
                }
            }
            Spacer()
            if file.isDownloaded {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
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
                .font(.system(size: 34)).foregroundStyle(.teal)
                .frame(height: 54)
            Text(file.name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            Text(file.sizeText).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Detail & preview

private struct FileDetailView: View {
    @EnvironmentObject private var client: TDClient
    @Environment(\.dismiss) private var dismiss
    let file: DriveFile
    @State private var busy = false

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
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let progress = live.downloadProgress {
                        ProgressView(value: progress) {
                            Text("Mengunduh… \(Int(progress * 100))%")
                        }
                        .tint(.teal)
                    }

                    if live.isDownloaded, let path = live.localPath {
                        ShareLink(item: URL(fileURLWithPath: path)) {
                            Label("Bagikan / Buka di App Lain", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(.teal)
                    } else {
                        Button {
                            busy = true
                            Task { await client.download(live); busy = false }
                        } label: {
                            Label(busy ? "Mengunduh…" : "Download", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(.teal)
                        .disabled(busy)
                    }

                    Button(role: .destructive) {
                        Task { await client.delete(live); dismiss() }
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
                .clipShape(RoundedRectangle(cornerRadius: 18))
        } else {
            Image(systemName: live.category.icon)
                .font(.system(size: 72)).foregroundStyle(.teal)
                .frame(height: 140)
        }
    }
}
