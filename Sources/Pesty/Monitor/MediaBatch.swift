// Paste routing for grouped media and individual history cards.
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Keep file groups and selections in strip order, including snapshots for removed originals.
@MainActor
enum MediaBatch {
    static func urls(_ steps: [ClipItem]) -> [URL]? {
        var result: [URL] = []
        for item in steps {
            switch item.type {
            case .file:
                let files = FinderMedia.resolved(item)
                guard !files.isEmpty else { return nil }
                for path in files {
                    guard let url = URL(string: path), FinderMedia.local(url) else { return nil }
                    result.append(url)
                }
            case .image:
                guard let url = ClipboardStore.shared.imageURL(for: item) else { return nil }
                result.append(url)
            default: return nil
            }
        }
        return result.count > 1 ? result : nil
    }

    static func isChat(_ id: String?) -> Bool {
        ["com.openai.codex", "com.openai.chat", "com.openai.chatgpt"].contains(id?.lowercased() ?? "")
    }

    // Word accepts a single RTF fragment containing multiple inline pictures.
    // No external links or filenames are embedded. Bound all reads and expansion.
    static func wordPictures(_ urls: [URL]) -> Data? {
        guard urls.count > 1, urls.count <= 100 else { return nil }
        var budget = 48 * 1024 * 1024
        var rtf = Data("{\\rtf1\\ansi\\deff0 ".utf8)
        let hex = Array("0123456789abcdef".utf8)
        for (index, url) in urls.enumerated() {
            guard let image = picture(url, budget: budget) else { return nil }
            let (bytes, kind, width, height) = image
            budget -= bytes.count
            let ratio = min(15, 8640.0 / Double(width), 12240.0 / Double(height))
            let w = max(1, Int(Double(width) * ratio)), h = max(1, Int(Double(height) * ratio))
            if index != 0 { rtf.append(contentsOf: "\\par\n".utf8) }
            rtf.append(contentsOf: "{\\pict\\\(kind)\\picw\(width)\\pich\(height)\\picwgoal\(w)\\pichgoal\(h)\n".utf8)
            // Encode in fixed blocks. Command-down must not perform a Data
            // append per byte for full-resolution screenshots.
            var block = [UInt8](repeating: 0, count: 129 * 256)
            bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                var offset = 0
                for byte in raw {
                    block[offset] = hex[Int(byte >> 4)]
                    block[offset + 1] = hex[Int(byte & 15)]
                    offset += 2
                    if offset % 129 == 128 {
                        block[offset] = 10
                        offset += 1
                        if offset == block.count {
                            rtf.append(contentsOf: block)
                            offset = 0
                        }
                    }
                }
                rtf.append(contentsOf: block.prefix(offset))
            }
            rtf.append(125)
        }
        rtf.append(125)
        return rtf
    }

    private static func picture(_ url: URL, budget: Int) -> (Data, String, Int, Int)? {
        guard FinderMedia.local(url), UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.ubiquitousItemDownloadingStatus != .notDownloaded,
              let size = info.fileSize, size > 0, size <= budget,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == size,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) > 0, CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40_000_000 / height else { return nil }
        switch CGImageSourceGetType(src) as String? {
        case UTType.png.identifier: return (data, "pngblip", width, height)
        case UTType.jpeg.identifier: return (data, "jpegblip", width, height)
        default:
            let png = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImageFromSource(dest, src, 0, nil)
            guard CGImageDestinationFinalize(dest), png.length <= budget else { return nil }
            return (png as Data, "pngblip", width, height)
        }
    }

    // Each editor gets the representations it knows how to consume. Other
    // applications, including Finder, keep a single native multi-file paste.
    static func delivery(_ steps: [ClipItem], to id: String?, direct: Bool) -> [ClipItem] {
        let word = id?.lowercased() == "com.microsoft.word"
        let slides = id?.lowercased() == "com.microsoft.powerpoint"
        guard word || slides || isChat(id), let files = urls(steps) else { return steps }
        if word, let data = wordPictures(files) {
            return [ClipItem(type: .richText, rtfData: data)]
        }
        if slides || !direct {
            return [ClipItem(type: .file, fileURLs: files.map(\.absoluteString))]
        }
        return files.map { ClipItem(type: .file, fileURLs: [$0.absoluteString]) }
    }

    static func writeAttachment(_ step: ClipItem, to board: NSPasteboard) -> Int? {
        guard step.type == .file, step.fileURLs.count == 1,
              let url = URL(string: step.fileURLs[0]), FinderMedia.local(url) else { return nil }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return board.changeCount }
        guard let (bytes, kind, _, _) = picture(url, budget: 48 * 1024 * 1024) else { return nil }
        let item = NSPasteboardItem()
        item.setData(bytes, forType: kind == "pngblip" ? .png : .init("public.jpeg"))
        if kind != "pngblip", let image = NSImage(data: bytes), let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        item.setString("vn.cp.clipboard", forType: .init("org.nspasteboard.source"))
        board.clearContents()
        board.writeObjects([item])
        return board.changeCount
    }
}
