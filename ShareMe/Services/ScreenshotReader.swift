import Foundation
import Vision
import ShareMeKit

/// Reads the text in a screenshot, on the phone. Shared by the app and the share extension.
enum ScreenshotReader {
    static func text(in data: Data) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            // Small enough for a share sheet's memory, and still easy to read.
            guard let image = PictureLoader.thumbnail(of: data, maximumPixels: 2400) else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
            // Vision's origin is bottom-left, so higher on screen means a larger y.
            let lines = (request.results ?? [])
                .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                .compactMap { $0.topCandidates(1).first?.string }
            let caption = ScreenshotText.caption(from: lines)
            return caption.isEmpty ? nil : caption
        }.value
    }
}
