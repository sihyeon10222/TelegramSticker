import AppKit
import CryptoKit

enum GIFPasteboard {
    static func write(_ data: Data) throws {
        // Supply both representations on one item: image consumers read GIF bytes,
        // attachment consumers read the same animation as a real .gif file.
        let fm = FileManager.default
        let directory = try fm.url(for: .cachesDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
            .appendingPathComponent(DesktopClipboard.folder, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = try export(data, to: directory)
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        item.setPropertyList([file.path], forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
        item.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
        let pasteboard = NSPasteboard.general
        // Match the PNG path: stickers stay on this Mac's clipboard.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
        removeOldExports(in: directory, keeping: file)
    }

    /// Named by content, so copying a sticker again uses the same file and only renews its date.
    private static func export(_ data: Data, to directory: URL) throws -> URL {
        let hash = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent("Sticker-\(hash).gif")
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        if size == data.count {
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        } else {
            try data.write(to: file, options: .atomic)
        }
        return file
    }

    /// Keep the current attachment after the picker closes and across app exits.
    /// Only retire old exports on a later successful clipboard replacement.
    private static func removeOldExports(in directory: URL, keeping current: URL) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        for old in (try? fm.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard old != current, old.pathExtension == "gif",
                  let date = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < cutoff else { continue }
            try? fm.removeItem(at: old)
        }
    }
}
