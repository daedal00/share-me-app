import Foundation
import os
import Vision
import ShareMeKit

/// Reads the text in a screenshot, on the phone. Shared by the app and the share extension.
enum ScreenshotReader {
    static let stalls = Stalls()

    /// Nil if there's no text, or if `reading` had none to give.
    static func text(in data: Data, limit: TimeInterval = 20) async -> String? {
        await reading(in: data, limit: limit).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The text, or an empty string if there is none. Nil if reading it took longer than `limit` seconds or couldn't
    /// run: then it's worth another time. Usually it takes one or two, but the first time the system loads what it
    /// needs, which can stall. Nobody should wait for that: the picture is saved already.
    static func reading(in data: Data, limit: TimeInterval = 20) async -> String? {
        guard stalls.mayTry else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let text = await FirstAnswer<String>.within(limit, orElse: {
            stalls.stalled()
            request.cancel()
        }) {
            // Small enough for a share sheet's memory, and still easy to read.
            guard let image = PictureLoader.thumbnail(of: data, maximumPixels: 2400) else { return "" }
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
            // Vision's origin is bottom-left, so higher on screen means a larger y.
            let lines = (request.results ?? [])
                .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                .compactMap { $0.topCandidates(1).first?.string }
            return ScreenshotText.caption(from: lines)
        }
        if text != nil { stalls.startOver() }
        return text
    }
}

/// Where time limits are counted. A queue of its own, so stuck work can't keep them from being counted.
enum ReadingClock {
    static let queue = DispatchQueue(label: "reading-clock")
}

/// Readings Vision never answered. Each leaves a thread behind, so after a few in a row it's left alone, until one
/// is good or the app comes back.
final class Stalls: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    var mayTry: Bool { count.withLock { $0 < 3 } }
    func stalled() { count.withLock { $0 += 1 } }
    func startOver() { count.withLock { $0 = 0 } }
}

/// Work that blocks its thread and can't be relied on to end, such as a system service that has to load first.
final class FirstAnswer<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?

    private init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }

    /// What `work` returns, or nil after `limit` seconds of running. `giveUp` runs only then. Whatever `work` says later
    /// is ignored.
    static func within(_ limit: TimeInterval, qos: DispatchQoS.QoSClass = .userInitiated, orElse giveUp: @escaping () -> Void,
                       _ work: @escaping () -> Value?) async -> Value? {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            DispatchQueue.global(qos: qos).async { answer.give(work()) }
            answer.count(ticks, of: limit / Double(ticks), orElse: giveUp)
        }
    }

    private static var ticks: Int { 20 }

    /// The limit is counted in ticks, not read off the clock: while an app is suspended none fires, so that time isn't
    /// the work's.
    private func count(_ left: Int, of length: TimeInterval, orElse giveUp: @escaping () -> Void) {
        ReadingClock.queue.asyncAfter(deadline: .now() + length) {
            if left > 1 {
                if !self.isAnswered { self.count(left - 1, of: length, orElse: giveUp) }
            } else {
                self.give(nil, first: giveUp)
            }
        }
    }

    private var isAnswered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return continuation == nil
    }

    /// Nothing happens if there was an answer before. `first` runs before whoever is waiting goes on.
    private func give(_ value: Value?, first: () -> Void = {}) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        guard let waiting else { return }
        first()
        waiting.resume(returning: value)
    }
}
