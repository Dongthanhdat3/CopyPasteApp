import UniformTypeIdentifiers
import SwiftUI

enum ClipType: String, Codable, CaseIterable {
    case text
    case richText
    case table
    case link
    case image
    case file
    case color

    var label: String {
        switch self {
        case .text:     return String(localized: "Văn bản")
        case .richText: return String(localized: "Văn bản định dạng")
        case .table:    return String(localized: "Bảng")
        case .link:     return String(localized: "Link")
        case .image:    return String(localized: "Ảnh")
        case .file:     return String(localized: "File")
        case .color:    return String(localized: "Màu sắc")
        }
    }

    var accent: Color {
        switch self {
        case .text:     return Color(red: 0.39, green: 0.55, blue: 0.98)
        case .richText: return Color(red: 0.60, green: 0.46, blue: 0.98)
        case .table:    return Color.green
        case .link:     return Color(red: 0.20, green: 0.74, blue: 0.62)
        case .image:    return Color(red: 0.96, green: 0.62, blue: 0.26)
        case .file:     return Color(red: 0.91, green: 0.44, blue: 0.47)
        case .color:    return Color(red: 0.55, green: 0.78, blue: 0.34)
        }
    }

    var symbol: String {
        switch self {
        case .text:     return "text.alignleft"
        case .richText: return "doc.richtext"
        case .table:    return "tablecells"
        case .link:     return "link"
        case .image:    return "photo"
        case .file:     return "doc"
        case .color:    return "paintpalette"
        }
    }
}

// Filters are presentation only. Keep Finder file URLs intact for paste, sync and drag.
enum ClipCategory: String, CaseIterable {
    case text, richText, table, link, image, file, video

    private var stored: ClipType? { ClipType(rawValue: rawValue) }
    var label: String { stored?.label ?? "Video" }
    var symbol: String { stored?.symbol ?? "video" }
    var accent: Color { stored?.accent ?? .blue }
}

extension ClipItem {
    var category: ClipCategory? {
        guard type == .file, fileURLs.count == 1, let url = URL(string: fileURLs[0]),
              url.isFileURL, !url.hasDirectoryPath else { return ClipCategory(rawValue: type.rawValue) }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "jpg","jpeg","png","gif","bmp","heif","heic","tiff","tif","webp","avif": return .image
        case "mov","mp4","m4v","mkv","avi","webm","mpg","mpeg","3gp": return .video
        default:
            guard let format = UTType(filenameExtension: ext) else { return .file }
            if format.conforms(to: .image) { return .image }
            if format.conforms(to: .movie) || format.conforms(to: .video) { return .video }
            return .file
        }
    }
}
