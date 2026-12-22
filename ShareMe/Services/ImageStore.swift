import UIKit
import ShareMeKit

/// Keeps a small copy of each item's picture on this phone. Social apps' image addresses stop working
/// after a few days, so without a copy an old save turns into a gray square, just when it needs to be recognized.
actor ImageStore {
    static let shared = ImageStore()

    private let folder: URL
    private let memory = NSCache<NSUUID, UIImage>()
    private var loading: [UUID: Task<UIImage?, Never>] = [:]
    private static let maximumPixels = 1000

    init() {
        let base = AppConfig.isUITesting ? FileManager.default.temporaryDirectory : URL.applicationSupportDirectory
        folder = base.appendingPathComponent("Pictures", isDirectory: true)
        memory.countLimit = 120
    }

    /// The stored picture, or the one at `url`, which is then stored.
    func image(for id: UUID, from url: URL?) async -> UIImage? {
        if let image = memory.object(forKey: id as NSUUID) { return image }
        if let image = UIImage(contentsOfFile: file(id).path) {
            let ready = await image.byPreparingForDisplay() ?? image
            memory.setObject(ready, forKey: id as NSUUID)
            return ready
        }
        return await fetch(id, from: url)
    }

    @discardableResult
    func fetch(_ id: UUID, from url: URL?) async -> UIImage? {
        if let task = loading[id] { return await task.value }
        guard let url, url.scheme == "https" else { return nil }
        let task = Task { await download(url, to: id) }
        loading[id] = task
        let image = await task.value
        loading[id] = nil
        return image
    }

    func remove(_ id: UUID) {
        memory.removeObject(forKey: id as NSUUID)
        try? FileManager.default.removeItem(at: file(id))
    }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jpg") }

    private func download(_ url: URL, to id: UUID) async -> UIImage? {
        guard let small = await PictureLoader.load(url, maximumPixels: Self.maximumPixels) else { return nil }
        let image = UIImage(cgImage: small)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.8)?.write(to: file(id), options: .atomic)
        memory.setObject(image, forKey: id as NSUUID)
        return image
    }
}
