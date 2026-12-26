import Foundation
import UniformTypeIdentifiers
import Darwin

// Private, device-only copies. History still contains the original paths and
// a random directory ID. Never use a path in JSON as a deletion target.
enum FinderMedia {
    #if MEDIA_TEST
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(UUID().uuidString).appendingPathComponent("FinderMedia")
    #else
    static let root: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CP/FinderMedia", isDirectory: true)
    }()
    #endif
    static func local(_ url: URL) -> Bool {
        url.isFileURL && (url.host?.isEmpty != false || url.host == "localhost")
            && !["", ".", ".."].contains(url.lastPathComponent)
            && !url.lastPathComponent.contains("/")
    }
    static func supports(_ url: URL) -> Bool {
        guard local(url), let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }
    private static func location(_ base: URL, _ id: UUID, _ index: Int, _ source: URL) -> URL {
        base.appendingPathComponent(id.uuidString).appendingPathComponent(String(index))
            .appendingPathComponent(source.lastPathComponent)
    }
    private static func safe(_ url: URL) -> Bool {
        url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
    }

    private static func version(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)"
    }

    static func capture(_ original: ClipItem, in base: URL = root) -> ClipItem {
        guard original.type == .file, original.sourceBundleID == "com.apple.finder",
              original.mediaID == nil, safe(base) else { return original }
        let fm = FileManager.default
        let id = UUID()
        var clip = original
        var budget: Int64 = 2_147_483_648
        for (i, raw) in original.fileURLs.prefix(100).enumerated() {
            guard !Task.isCancelled, let url = URL(string: raw), supports(url),
                  !url.path.hasPrefix(base.path + "/"), !url.pathComponents.contains(where: { $0.hasPrefix(".") }),
                  safe(url), let stamp = version(url), let info = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .volumeIsLocalKey, .ubiquitousItemDownloadingStatusKey,
                    .fileSizeKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  info.volumeIsLocal == true, info.ubiquitousItemDownloadingStatus != .notDownloaded,
                  let size = info.fileSize, size > 0, Int64(size) <= budget else { continue }
            let dest = location(base, id, i, url)
            do {
                let dir = dest.deletingLastPathComponent()
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                guard safe(dir) else { continue }
                // APFS clones share unchanged data blocks even for a large movie.
                if clonefile(url.path, dest.path, UInt32(CLONE_NOFOLLOW)) != 0 {
                    let free = try base.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
                    guard size <= 128 * 1024 * 1024, free - size > 512 * 1024 * 1024 else { continue }
                    try fm.copyItem(at: url, to: dest)
                }
                let saved = try dest.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard saved.isRegularFile == true, saved.isSymbolicLink != true, saved.fileSize == size,
                      version(url) == stamp, chmod(dest.path, 0o600) == 0 else {
                    try? fm.removeItem(at: dest)
                    continue
                }
                clip.mediaID = id
                if clip.mediaVersions == nil { clip.mediaVersions = [:] }
                clip.mediaVersions?[i] = stamp
                budget -= Int64(size)
            } catch {
                try? fm.removeItem(at: dest)
            }
        }
        if clip.mediaID == nil { discard(id, in: base) }
        return clip
    }

    static func discard(_ id: UUID, in base: URL = root) {
        let dir = base.appendingPathComponent(id.uuidString)
        guard safe(dir) else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    static func resolved(_ clip: ClipItem, in base: URL = root, preview: Bool = false) -> [String] {
        guard let id = clip.mediaID else { return clip.fileURLs }
        return clip.fileURLs.enumerated().map { i, raw in
            guard let stamp = clip.mediaVersions?[i], let url = URL(string: raw), supports(url),
                  preview || version(url) != stamp else { return raw }
            let copy = location(base, id, i, url)
            if preview { return copy.absoluteString }
            guard safe(copy), FileManager.default.isReadableFile(atPath: copy.path) else { return raw }
            return copy.absoluteString
        }
    }
}
