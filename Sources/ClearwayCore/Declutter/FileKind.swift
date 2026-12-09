import Foundation

/// Broad file categories used by Large & Old Files filters and pills.
public enum FileKind: String, CaseIterable, Sendable, Hashable {
    case diskImage, archive, video, audio, image, document, installer, other

    public var label: String {
        switch self {
        case .diskImage: return "Disk image"
        case .archive: return "Archive"
        case .video: return "Video"
        case .audio: return "Audio"
        case .image: return "Image"
        case .document: return "Document"
        case .installer: return "Installer"
        case .other: return "Other"
        }
    }

    /// Plural label for filter menus.
    public var filterLabel: String {
        switch self {
        case .diskImage: return "Disk images"
        case .archive: return "Archives"
        case .video: return "Videos"
        case .audio: return "Audio"
        case .image: return "Images"
        case .document: return "Documents"
        case .installer: return "Apps & installers"
        case .other: return "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .diskImage: return "opticaldiscdrive"
        case .archive: return "archivebox"
        case .video: return "film"
        case .audio: return "waveform"
        case .image: return "photo"
        case .document: return "doc.text"
        case .installer: return "shippingbox"
        case .other: return "doc"
        }
    }

    static let table: [FileKind: Set<String>] = [
        .diskImage: ["dmg", "iso", "img", "sparseimage", "sparsebundle", "toast", "vmdk", "qcow2", "vdi", "raw"],
        .archive: ["zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "7z", "rar", "xpi", "zst", "lz", "lzma", "cab", "jar"],
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "wmv", "flv", "webm", "mpg", "mpeg", "3gp", "mts", "m2ts", "prores"],
        .audio: ["mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "ogg", "opus", "caf", "alac", "logicx", "band"],
        .image: ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "raw", "cr2", "cr3", "nef", "arw", "dng", "psd", "ai", "sketch", "fig", "exr"],
        .document: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "txt", "rtf", "csv", "epub", "md", "json", "sqlite", "db", "log"],
        .installer: ["pkg", "mpkg", "app", "ipa", "xip", "apk", "exe", "msi"],
    ]

    /// Classifies a file by its extension (a "tar.gz" counts as an archive).
    public static func classify(_ url: URL) -> FileKind {
        classify(name: url.lastPathComponent)
    }

    public static func classify(name: String) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }
        // Order matters for ambiguous extensions ("raw"): disk images first.
        for kind in [FileKind.diskImage, .installer, .archive, .video, .audio, .image, .document] {
            if table[kind]?.contains(ext) == true { return kind }
        }
        return .other
    }
}
