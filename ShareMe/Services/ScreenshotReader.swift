import Foundation
import Vision
import ShareMeKit

/// Reads the text in a screenshot, on the phone. Shared by the app and the share extension.
enum ScreenshotReader {
    /// Nil if there's no text, or if reading it takes longer than `limit` seconds. Usually it takes one or two, but the
    /// first time the system loads what it needs, which can stall. Nobody should wait for that: the picture is saved already.
    static func text(in data: Data, limit: TimeInterval = 20) async -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        return await FirstAnswer<String>.within(limit, orElse: { request.cancel() }) {
            // Small enough for a share sheet's memory, and still easy to read.
            guard let image = PictureLoader.thumbnail(of: data, maximumPixels: 2400) else { return nil }
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
            // Vision's origin is bottom-left, so higher on screen means a larger y.
            let lines = (request.results ?? [])
                .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                .compactMap { $0.topCandidates(1).first?.string }
            let caption = ScreenshotText.caption(from: lines)
            return caption.isEmpty ? nil : caption
        }
    }
}

/// Work that blocks its thread and can't be relied on to end, such as a system service that has to load first.
final class FirstAnswer<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?

    private init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }

    /// What `work` returns, or nil after `limit` seconds. `giveUp` runs only then. Whatever `work` says later is ignored.
    static func within(_ limit: TimeInterval, qos: DispatchQoS.QoSClass = .userInitiated, orElse giveUp: @escaping () -> Void,
                       _ work: @escaping () -> Value?) async -> Value? {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            DispatchQueue.global(qos: qos).async { answer.give(work()) }
            DispatchQueue.global(qos: qos).asyncAfter(deadline: .now() + limit) {
                if answer.give(nil) { giveUp() }
            }
        }
    }

    /// False if there was an answer before.
    @discardableResult
    private func give(_ value: Value?) -> Bool {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
        return waiting != nil
    }
}
