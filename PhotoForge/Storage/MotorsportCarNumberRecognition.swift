import Foundation
import ImageIO
import Vision

struct MotorsportCarNumberInput: Sendable {
    let photoID: String
    let url: URL
}

struct MotorsportCarNumberSuggestion: Identifiable, Sendable {
    let photoID: String
    let candidates: [String]
    let errorMessage: String?

    var id: String { photoID }
}

enum MotorsportCarNumberRecognizer {
    static func suggest(for inputs: [MotorsportCarNumberInput]) async -> [MotorsportCarNumberSuggestion] {
        await VisionWorkQueue.run {
            var results: [MotorsportCarNumberSuggestion] = []
            results.reserveCapacity(inputs.count)
            for input in inputs {
                if Task.isCancelled { break }
                let suggestion = autoreleasepool {
                    suggestions(for: input)
                }
                results.append(suggestion)
            }
            return results
        }
    }

    private static func suggestions(for input: MotorsportCarNumberInput) -> MotorsportCarNumberSuggestion {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(input.url as CFURL, sourceOptions as CFDictionary) else {
            return MotorsportCarNumberSuggestion(photoID: input.photoID,
                                                 candidates: [],
                                                 errorMessage: "PhotoForge could not read this image.")
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCache: false
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return MotorsportCarNumberSuggestion(photoID: input.photoID,
                                                 candidates: [],
                                                 errorMessage: "PhotoForge could not create an image preview.")
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.015

        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return MotorsportCarNumberSuggestion(photoID: input.photoID,
                                                 candidates: [],
                                                 errorMessage: error.localizedDescription)
        }

        var candidates: [String] = []
        let observations = (request.results ?? []).sorted {
            $0.confidence > $1.confidence
        }
        for observation in observations {
            guard let text = observation.topCandidates(1).first?.string
                .trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            let digits = text.filter(\.isNumber)
            let lettersAndDigits = text.filter { $0.isLetter || $0.isNumber }
            guard !digits.isEmpty, digits.count <= 5, lettersAndDigits.count <= 10,
                  !candidates.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) else {
                continue
            }
            candidates.append(text)
            if candidates.count == 5 { break }
        }

        return MotorsportCarNumberSuggestion(photoID: input.photoID,
                                             candidates: candidates,
                                             errorMessage: nil)
    }
}
