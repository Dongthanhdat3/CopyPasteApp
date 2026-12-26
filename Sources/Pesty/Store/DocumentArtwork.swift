import Foundation
import ImageIO
import CryptoKit

// Link previews share FinderMedia's local lifetime and reference counting.
// No browser window, URL, account details or thumbnail bytes in sync records.
enum DocumentArtwork {
    private static func file(_ folder: URL, _ url: URL) -> URL {
        let hash = SHA256.hash(data:Data(url.absoluteString.utf8))
        let name = hash.map { String(format:"%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".jpg")
    }

    static func write(_ image: CGImage, for url: URL, in root: URL) -> UUID? {
        guard !Task.isCancelled, max(image.width, image.height) <= 1280,
              root.standardizedFileURL.path == root.resolvingSymlinksInPath().standardizedFileURL.path else { return nil }
        let bytes = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality:0.86] as CFDictionary)
        guard CGImageDestinationFinalize(out), bytes.length <= 512 * 1024 else { return nil }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString, isDirectory:true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at:root, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
            try fm.createDirectory(at:folder, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        } catch { return nil }
        do {
            let target = file(folder,url)
            try (bytes as Data).write(to:target,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:target.path)
            return id
        } catch {
            FinderMedia.discard(id, in:root)
            return nil
        }
    }

    static func read(_ id:UUID, for url: URL, in root:URL = FinderMedia.root) -> CGImage? {
        let target = file(root.appendingPathComponent(id.uuidString),url)
        guard !Task.isCancelled, target.standardizedFileURL.path == target.resolvingSymlinksInPath().path,
              let info = try? target.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              info.isRegularFile == true, let length = info.fileSize, length <= 512 * 1024,
              let source = CGImageSourceCreateWithURL(target as CFURL,nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceThumbnailMaxPixelSize:820,
            kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
    }
}
