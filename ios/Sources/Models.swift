import Foundation

struct DriveTopic: Identifiable, Hashable {
    let id: Int          // forum_topic_id, 0 = General / tanpa topic
    let name: String
    let isGeneral: Bool
}

enum DriveCategory: String, CaseIterable, Identifiable {
    case all = "Semua"
    case image = "Image"
    case document = "Document"
    case audio = "Audio"
    case archive = "Archive"
    case video = "Video"
    case other = "Other"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "folder.fill"
        case .image: return "photo.fill"
        case .document: return "doc.text.fill"
        case .audio: return "music.note"
        case .archive: return "archivebox.fill"
        case .video: return "play.rectangle.fill"
        case .other: return "doc.fill"
        }
    }
}

struct DriveFile: Identifiable, Hashable {
    let id: Int64            // message id
    let fileId: Int          // TDLib file id
    let name: String
    let size: Int64
    let mimeType: String
    let date: Date
    let topicId: Int
    let category: DriveCategory
    var localPath: String?
    var downloadProgress: Double?
    var isManaged: Bool = false
    var thumbnailFileId: Int = 0
    var thumbnailData: Data? = nil

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }
    /// Ikon + warna menyesuaikan jenis file.
    var typeIcon: String {
        switch fileExtension {
        case "zip", "rar", "7z", "tar", "gz", "xz", "bz2": return "archivebox.fill"
        case "mp3", "m4a", "flac", "wav", "ogg", "aac": return "music.note"
        case "mp4", "mov", "mkv", "avi", "webm": return "play.rectangle.fill"
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return "photo.fill"
        case "pdf": return "doc.richtext.fill"
        case "deb", "ipa", "apk", "dmg", "pkg", "exe": return "app.fill"
        case "doc", "docx", "txt", "md", "rtf": return "doc.text.fill"
        case "xls", "xlsx", "csv": return "tablecells.fill"
        case "ppt", "pptx": return "rectangle.on.rectangle.fill"
        default: return category.icon
        }
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
    var isDownloaded: Bool {
        guard let localPath, !localPath.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: localPath)
    }
}

enum AuthStage: Equatable {
    case needsApiCredentials
    case starting
    case waitPhone
    case waitCode(hint: String)
    case waitPassword(hint: String)
    case needsStorageSetup
    case ready
    case closed
    case unsupported(String)
}

struct TDError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - JSON helpers

typealias TDObject = [String: Any]

extension Dictionary where Key == String, Value == Any {
    var tdType: String { self["@type"] as? String ?? "" }
    func obj(_ key: String) -> TDObject? { self[key] as? TDObject }
    func arr(_ key: String) -> [TDObject] { self[key] as? [TDObject] ?? [] }
    func str(_ key: String) -> String { self[key] as? String ?? "" }
    func int(_ key: String) -> Int {
        if let v = self[key] as? Int { return v }
        if let v = self[key] as? NSNumber { return v.intValue }
        return 0
    }
    func int64(_ key: String) -> Int64 {
        if let v = self[key] as? Int64 { return v }
        if let v = self[key] as? NSNumber { return v.int64Value }
        if let v = self[key] as? String { return Int64(v) ?? 0 }
        return 0
    }
    func bool(_ key: String) -> Bool { self[key] as? Bool ?? false }
}

func categoryFor(name: String, mimeType: String, contentType: String) -> DriveCategory {
    switch contentType {
    case "messagePhoto": return .image
    case "messageVideo", "messageAnimation": return .video
    case "messageAudio", "messageVoiceNote": return .audio
    default: break
    }
    let ext = (name as NSString).pathExtension.lowercased()
    if ["jpg", "jpeg", "png", "gif", "webp", "heic", "bmp"].contains(ext) || mimeType.hasPrefix("image/") { return .image }
    if ["mp4", "mov", "mkv", "avi", "webm", "m4v"].contains(ext) || mimeType.hasPrefix("video/") { return .video }
    if ["mp3", "m4a", "aac", "ogg", "flac", "wav", "opus"].contains(ext) || mimeType.hasPrefix("audio/") { return .audio }
    if ["zip", "rar", "7z", "tar", "gz", "xz", "bz2"].contains(ext) { return .archive }
    if ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "csv", "rtf", "odt"].contains(ext)
        || mimeType.hasPrefix("text/") || mimeType.contains("pdf") || mimeType.contains("document") {
        return .document
    }
    return .other
}


// MARK: - Transfer

struct TransferItem: Identifiable, Hashable, Codable {
    enum Kind: String, Codable { case upload = "Upload", download = "Download" }
    enum State: String, Codable {
        case queued = "Mengantre"
        case running = "Berjalan"
        case done = "Selesai"
        case failed = "Gagal"
        case cancelled = "Dibatalkan"
    }
    let id: UUID
    let kind: Kind
    let name: String
    let size: Int64
    var state: State
    var progress: Double?
    var detail: String
    var sourcePath: String? = nil
    var topicId: Int? = nil
    var topicName: String? = nil
    var topicIsGeneral: Bool? = nil

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}


// MARK: - Metadata lokal (folder virtual, favorit, recent, offline)

struct VirtualFolder: Identifiable, Hashable, Codable {
    var id: UUID = UUID()
    var name: String
    var fileIds: [Int64] = []
}

/// Metadata buatan app, terpisah dari data Telegram. Backup file ini
/// tidak berisi API Hash, OTP, password, atau sesi TDLib.
struct LocalMetadata: Codable {
    var version: Int = 1
    var favorites: [Int64] = []
    var recent: [String: Double] = [:]
    var folders: [VirtualFolder] = []
    var keepOffline: [Int64] = []
    var managedIds: [Int64] = []
    var aliases: [String: String] = [:]
    var trashIds: [Int64] = []
}


/// Grup supergroup milik pengguna yang bisa dipilih jadi storage.
struct StorageCandidate: Identifiable, Hashable {
    let id: Int64
    let title: String
    let supergroupId: Int64
    let isForum: Bool
    var isOwner: Bool = true
    var canDelete: Bool = true
    var canManageTopics: Bool = true
}
