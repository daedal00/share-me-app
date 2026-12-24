import MapKit
import UIKit
import ShareMeKit

/// A picture and the dark color it melts into.
final class Picture: Sendable {
    let image: UIImage
    let deep: DeepColor

    init(image: UIImage, deep: DeepColor) {
        self.image = image
        self.deep = deep
    }
}

/// A map as it looks at one size, in light or dark.
struct MapRequest: Hashable, Sendable {
    let latitude: Double
    let longitude: Double
    let width: Int
    let height: Int
    let isDark: Bool
    let scale: Double

    var name: String { "map-\(latitude)-\(longitude)-\(width)x\(height)\(isDark ? "-dark" : "")" }
}

/// Keeps a small copy of each item's picture on this phone. Social apps' image addresses stop working
/// after a few days, so without a copy an old save turns into a gray square, just when it needs to be recognized.
/// The picture's color and the maps of places are kept the same way, as files that start with the item's id.
actor ImageStore {
    static let shared = ImageStore()

    private let folder: URL
    private var loading: [UUID: Task<Picture?, Never>] = [:]
    private var drawing: [String: Task<UIImage?, Never>] = [:]
    private var mapsRunning = 0
    private var mapsWaiting: [CheckedContinuation<Void, Never>] = []
    private static let maximumPixels = 1000
    /// Encrypted whenever the phone is locked. Only what's on screen needs these files: alerts don't show pictures.
    private static let writing: Data.WritingOptions = [.atomic, .completeFileProtection]

    /// NSCache may be used from any thread. Outside the actor, so a card that was on screen before shows its picture at once.
    nonisolated(unsafe) private static let pictures: NSCache<NSUUID, Picture> = {
        let cache = NSCache<NSUUID, Picture>()
        cache.totalCostLimit = 160_000_000
        return cache
    }()
    nonisolated(unsafe) private static let maps: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    init(folder: URL? = nil) {
        let base = AppConfig.isUITesting ? FileManager.default.temporaryDirectory : URL.applicationSupportDirectory
        self.folder = folder ?? base.appendingPathComponent("Pictures", isDirectory: true)
    }

    // MARK: Pictures

    nonisolated static func cached(_ id: UUID) -> Picture? { pictures.object(forKey: id as NSUUID) }

    /// The stored picture, or the one at `url`, which is then stored.
    func picture(for id: UUID, from url: URL?) async -> Picture? {
        if let picture = Self.cached(id) { return picture }
        let stored = file(id, "jpg")
        if FileManager.default.fileExists(atPath: stored.path) {
            // The phone was just locked. It's still there, so it isn't downloaded again.
            guard let data = try? Data(contentsOf: stored) else { return nil }
            if let image = UIImage(data: data) {
                let ready = await image.byPreparingForDisplay() ?? image
                return remember(ready, for: id)
            }
        }
        return await fetch(id, from: url)
    }

    @discardableResult
    func fetch(_ id: UUID, from url: URL?) async -> Picture? {
        if let task = loading[id] { return await task.value }
        guard let url else { return nil }
        #if DEBUG
        if url.scheme == "sample" { return sample(url, for: id) }
        #endif
        guard url.scheme == "https" else { return nil }
        let task = Task { await download(url, to: id) }
        loading[id] = task
        let picture = await task.value
        loading[id] = nil
        return picture
    }

    func remove(_ id: UUID) {
        Self.pictures.removeObject(forKey: id as NSUUID)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(id.uuidString) { try? FileManager.default.removeItem(at: file) }
    }

    /// Stores a picture the person shared. There's no address to get it from again, so the caller has to know if it
    /// didn't work. Not on the actor: it must be done before the item is saved.
    nonisolated func keep(_ picture: Data, for id: UUID) throws {
        makeFolder()
        try picture.write(to: file(id, "jpg"), options: Self.writing)
    }

    nonisolated private func file(_ id: UUID, _ ending: String) -> URL { folder.appendingPathComponent("\(id.uuidString).\(ending)") }

    private func download(_ url: URL, to id: UUID) async -> Picture? {
        guard let small = await PictureLoader.load(url, maximumPixels: Self.maximumPixels) else { return nil }
        let image = UIImage(cgImage: small)
        makeFolder()
        try? image.jpegData(compressionQuality: 0.8)?.write(to: file(id, "jpg"), options: Self.writing)
        // What was there may have been another picture.
        try? FileManager.default.removeItem(at: file(id, "tint"))
        return remember(image, for: id)
    }

    /// Adds the color, which is worked out once and then read from beside the picture.
    private func remember(_ image: UIImage, for id: UUID) -> Picture {
        let saved = (try? String(contentsOf: file(id, "tint"), encoding: .utf8)).flatMap(DeepColor.init(rawValue:))
        let deep = saved ?? image.cgImage.map(DeepColor.of) ?? .graphite
        if saved == nil {
            makeFolder()
            try? Data(deep.rawValue.utf8).write(to: file(id, "tint"), options: Self.writing)
        }
        let picture = Picture(image: image, deep: deep)
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 1
        Self.pictures.setObject(picture, forKey: id as NSUUID, cost: cost)
        return picture
    }

    nonisolated private func makeFolder() {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        #if !targetEnvironment(simulator)
        // Older files get the same protection. The folder goes last: once it's done, so are they all.
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        guard (try? files.attributesOfItem(atPath: folder.path))?[.protectionKey] as? FileProtectionType != .complete,
              let old = try? files.contentsOfDirectory(atPath: folder.path) else { return }
        do {
            for name in old { try files.setAttributes(protection, ofItemAtPath: folder.appendingPathComponent(name).path) }
            try files.setAttributes(protection, ofItemAtPath: folder.path)
        } catch {}
        #endif
    }

    #if DEBUG
    /// "sample:orzo" is a drawing in the debug build, for screenshots. UI tests have no network to rely on.
    private func sample(_ url: URL, for id: UUID) -> Picture? {
        let name = url.absoluteString.replacingOccurrences(of: "sample:", with: "Sample-")
        guard let path = Bundle.main.path(forResource: name, ofType: "jpg"), let image = UIImage(contentsOfFile: path) else { return nil }
        return remember(image, for: id)
    }
    #endif

    // MARK: Maps

    nonisolated static func cachedMap(_ request: MapRequest) -> UIImage? { maps.object(forKey: request.name as NSString) }

    /// A picture of the map around a place, for covers. A live map for each one would make the library stutter.
    func map(_ request: MapRequest, for id: UUID) async -> UIImage? {
        if let map = Self.cachedMap(request) { return map }
        let file = folder.appendingPathComponent("\(id.uuidString)-\(request.name).png")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data, scale: request.scale) {
            let ready = await image.byPreparingForDisplay() ?? image
            Self.maps.setObject(ready, forKey: request.name as NSString)
            return ready
        }
        if let task = drawing[request.name] { return await task.value }
        let task = Task { await draw(request, to: file) }
        drawing[request.name] = task
        let map = await task.value
        drawing[request.name] = nil
        return map
    }

    private func draw(_ request: MapRequest, to file: URL) async -> UIImage? {
        await waitForTurn()
        defer { endTurn() }
        guard let image = await Self.snapshot(request) else { return nil }
        makeFolder()
        try? image.pngData()?.write(to: file, options: Self.writing)
        Self.maps.setObject(image, forKey: request.name as NSString)
        return image
    }

    @MainActor
    private static func snapshot(_ request: MapRequest) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: request.latitude, longitude: request.longitude),
                                            latitudinalMeters: 900, longitudinalMeters: 900)
        options.size = CGSize(width: request.width, height: request.height)
        options.traitCollection = UITraitCollection { traits in
            traits.userInterfaceStyle = request.isDark ? .dark : .light
            traits.displayScale = request.scale
        }
        let configuration = MKStandardMapConfiguration()
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        return try? await MKMapSnapshotter(options: options).start().image
    }

    /// Two at a time. MapKit slows down everything when asked for more.
    private func waitForTurn() async {
        if mapsRunning < 2 {
            mapsRunning += 1
        } else {
            await withCheckedContinuation { mapsWaiting.append($0) }
        }
    }

    private func endTurn() {
        if mapsWaiting.isEmpty { mapsRunning -= 1 } else { mapsWaiting.removeFirst().resume() }
    }
}
