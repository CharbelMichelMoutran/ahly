import Foundation
import Vision

/// Reads the words on a screen picture on the phone itself, so Claude knows exactly what each button says and where.
enum ScreenText {
    /// One line of text, with its centre as a percentage of the screen width (from the left) and height (from the top).
    struct Line: Encodable {
        let text: String
        let x: Double
        let y: Double
    }

    static func read(_ jpeg: Data) async -> [Line] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            let wanted = ["ar-SA", "en-US", "fr-FR"].filter(supported.contains)
            if !wanted.isEmpty { request.recognitionLanguages = wanted }

            try? VNImageRequestHandler(data: jpeg).perform([request])
            return (request.results ?? []).compactMap { observation in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let box = observation.boundingBox
                return Line(text: candidate.string, x: box.midX * 100, y: (1 - box.midY) * 100)
            }
        }.value
    }
}
