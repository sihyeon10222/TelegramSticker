import LinkPresentation
import SwiftUI

/// Something to share. A file made for it is deleted once nothing refers to it any more.
final class ShareRequest: Identifiable {
    fileprivate let items: [Any]
    /// A file must open the share chooser, not promote "open in this app" to the first screen.
    fileprivate let isFile: Bool
    private let temporaryDirectory: URL?

    private init(items: [Any], temporaryDirectory: URL? = nil) {
        self.items = items
        self.temporaryDirectory = temporaryDirectory
        isFile = temporaryDirectory != nil
    }
    deinit { if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) } }

    /// One pack is shared as its link; several become a list file that StickerBridge can open.
    static func packs(_ packs: [PackManifestV1]) throws -> ShareRequest? {
        let links = PackLinkList.links(for: packs)
        guard let first = links.first else { return nil }
        guard links.count > 1 else { return ShareRequest(items: [first]) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("StickerBridge 팩 \(links.count)개.stickerlinks")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let request = ShareRequest(items: [url], temporaryDirectory: directory)
        try Data(links.joined(separator: "\n").utf8).write(to: url, options: .atomic)
        return request
    }

    static func sticker(_ sticker: Sticker) throws -> ShareRequest {
        let animated = sticker.isAnimated
        guard let url = animated ? sticker.animationURL : sticker.fileURL() else { throw LibraryError.invalidImage }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard animated ? GIFValidation.isValid(data) : PNGValidation.isValid(data) else { throw LibraryError.invalidImage }
        return ShareRequest(items: [ImageItem(data: data, type: animated ? "com.compuserve.gif" : "public.png",
                                              title: animated ? "움직이는 스티커" : "스티커 이미지")])
    }
}

/// Raw image data keeps its format and needs no file, but has no preview of its own.
private final class ImageItem: NSObject, UIActivityItemSource {
    let data: Data
    let type: String
    let title: String
    init(data: Data, type: String, title: String) { self.data = data; self.type = type; self.title = title }
    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { data }
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType: UIActivity.ActivityType?) -> Any? { data }
    func activityViewController(_ controller: UIActivityViewController, dataTypeIdentifierForActivityType: UIActivity.ActivityType?) -> String { type }
    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        if let image = UIImage(data: data) { metadata.iconProvider = NSItemProvider(object: image) }
        return metadata
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let request: ShareRequest
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: request.items, applicationActivities: nil)
        if request.isFile { controller.allowsProminentActivity = false }
        controller.view.accessibilityIdentifier = "shareSheet"
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension View {
    /// Every share action in a screen sets one value, so there is a single way to present it.
    func shareSheet(_ request: Binding<ShareRequest?>) -> some View {
        sheet(item: request) { ShareSheet(request: $0).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }
}
