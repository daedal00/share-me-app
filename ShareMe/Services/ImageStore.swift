import MapKit
import os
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

/// Whether pictures can be read and written. A phone without a passcode never counts as locked.
struct PhoneLock {
    var isLocked: @MainActor () -> Bool = { !UIApplication.shared.isProtectedDataAvailable }

    /// Returns at once if it's unlocked. The app may be put to sleep in here, and goes on when it's opened.
    @MainActor
    func open() async {
        while isLocked(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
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
/// The picture's color, what search found in it and the maps of places are kept the same way, as files that start with the item's id.
actor ImageStore {
    static let shared = ImageStore()

    private let folder: URL
    private var loading: [UUID: Task<Picture?, Never>] = [:]
    private var drawing: [String: Task<UIImage?, Never>] = [:]
    /// How often an item's picture was replaced, so words read from the old one aren't kept for the new one.
    private var changes: [UUID: Int] = [:]
    /// Not to be tried again until the app is next opened.
    private var unreadable = Set<UUID>()
    private var lastReading: Task<PictureWords?, Never>?
    /// Which stored pictures are how many bytes long, so looking for a repeat opens only those. Nil until first asked.
    private let sizes = OSAllocatedUnfairLock<[Int: Set<UUID>]?>(initialState: nil)
    private var mapsRunning = 0
    private var mapsWaiting: [CheckedContinuation<Void, Never>] = []
    private static let maximumPixels = 1000
    /// Encrypted whenever the phone is locked, so then nothing here can be read or written. Alerts don't show pictures,
    /// adding several waits (`PhoneLock`), and reading them for search stops and goes on the next time.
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
        changes[id, default: 0] += 1
        Self.pictures.removeObject(forKey: id as NSUUID)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(id.uuidString) { try? FileManager.default.removeItem(at: file) }
    }

    /// Stores a picture the person shared. There's no address to get it from again, so the caller has to know if it
    /// didn't work. Not on the actor: it must be done before the item is saved.
    nonisolated func keep(_ picture: Data, for id: UUID) throws {
        makeFolder()
        try picture.write(to: file(id, "jpg"), options: Self.writing)
        sizes.withLock { $0?[picture.count, default: []].insert(id) }
    }

    /// The stored picture as it is. Nil if there's none, or the phone is locked.
    nonisolated func data(for id: UUID) -> Data? { try? Data(contentsOf: file(id, "jpg")) }

    /// The stored pictures that are this one. Small copies of the same photo come out the same, byte for byte. What was
    /// removed since is still listed, and matches nothing.
    nonisolated func copies(of picture: Data) -> [UUID] {
        let alike = sizes.withLock { sizes -> Set<UUID> in
            if sizes == nil { sizes = measured() }
            return sizes?[picture.count] ?? []
        }
        return alike.filter { (try? Data(contentsOf: file($0, "jpg"))) == picture }
    }

    /// Nil if what's there can't be listed, so it's tried again.
    nonisolated private func measured() -> [Int: Set<UUID>]? {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [:] }
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        var sizes: [Int: Set<UUID>] = [:]
        for file in files where file.pathExtension == "jpg" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            sizes[size, default: []].insert(id)
        }
        return sizes
    }

    nonisolated private func file(_ id: UUID, _ ending: String) -> URL { folder.appendingPathComponent("\(id.uuidString).\(ending)") }

    private func download(_ url: URL, to id: UUID) async -> Picture? {
        guard let small = await PictureLoader.load(url, maximumPixels: Self.maximumPixels) else { return nil }
        let image = UIImage(cgImage: small)
        makeFolder()
        try? image.jpegData(compressionQuality: 0.8)?.write(to: file(id, "jpg"), options: Self.writing)
        // What was there may have been another picture.
        try? FileManager.default.removeItem(at: file(id, "tint"))
        try? FileManager.default.removeItem(at: file(id, "words"))
        changes[id, default: 0] += 1
        unreadable.remove(id)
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
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        protectOlder()
    }

    /// Gives files from earlier versions the protection new ones get. There's only something to do the first time.
    nonisolated func protectOlder() {
        #if !targetEnvironment(simulator)
        let files = FileManager.default
        // The folder goes last: once it's done, so are they all.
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

    // MARK: Words for search

    #if DEBUG
    /// Says what is in a picture without looking at one, for made-up libraries.
    nonisolated func keep(_ words: PictureWords, for id: UUID) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(words).write(to: file(id, "words"), options: Self.writing)
    }
    #endif

    /// Items with a picture here that hasn't been read yet.
    nonisolated func unread() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let read = Set(names.filter { $0.hasSuffix(".words") }.map { $0.dropLast(6) })
        return names.filter { $0.hasSuffix(".jpg") }.map { $0.dropLast(4) }.filter { !read.contains($0) }.compactMap { UUID(uuidString: String($0)) }
    }

    /// What has already been read from these items' pictures. Not on the actor: with a big library it would hold up covers.
    nonisolated func words(for ids: [UUID]) -> [UUID: PictureWords] {
        var words: [UUID: PictureWords] = [:]
        for id in ids {
            LibraryWork.count(\.wordFilesRead)
            guard let data = try? Data(contentsOf: file(id, "words")) else { continue }
            words[id] = try? JSONDecoder().decode(PictureWords.self, from: data)
        }
        return words
    }

    /// Reads a stored picture once, one picture at a time, and keeps the answer beside it. Nil if there's nothing new to read.
    @discardableResult
    func readWords(of id: UUID) async -> PictureWords? {
        let earlier = lastReading
        let task = Task { () -> PictureWords? in
            _ = await earlier?.value
            return await readNow(id)
        }
        lastReading = task
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// The same for whoever needs the words now, also if they were read before. Nil if reading gave up: then it's worth
    /// asking again.
    func words(of id: UUID) async -> PictureWords? {
        unreadable.remove(id)
        let read = await readWords(of: id)
        if let stored = words(for: [id])[id] { return stored }
        return read?.text.isEmpty == false ? read : nil
    }

    private func readNow(_ id: UUID) async -> PictureWords? {
        // All of it at once: the phone may be locked while it's being looked at. If it's locked already there's nothing to
        // read, and as nothing is written either, it's still to be done the next time.
        guard !Task.isCancelled, !unreadable.contains(id), !FileManager.default.fileExists(atPath: file(id, "words").path),
              let data = try? Data(contentsOf: file(id, "jpg")),
              let picture = PictureLoader.thumbnail(of: data, maximumPixels: PictureLoader.ownPixels) else { return nil }
        let change = changes[id]
        let (words, isComplete) = await PictureReader.read(picture)
        // Deleted or replaced in the meantime.
        guard changes[id] == change else { return nil }
        guard isComplete, let data = try? JSONEncoder().encode(words) else {
            // Stopped because the app was left, which says nothing about the picture.
            if Task.isCancelled { return nil }
            unreadable.insert(id)
            return words
        }
        // The file is what says it's done, so it isn't if this fails.
        guard (try? data.write(to: file(id, "words"), options: Self.writing)) != nil else { return nil }
        return words
    }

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
