//
//  PageTranslation.swift
//  Aidoku (iOS)
//
//  Page translation overlay: on-device Vision OCR (en/ko/ja),
//  Google Translate no-key endpoint, translated text drawn back
//  over the original speech-bubble area. Inspired by VeneraX.
//

import UIKit
import Vision

struct TranslatedTextBlock {
    /// Normalized rect, origin at top-left of the page image.
    let rect: CGRect
    let original: String
    let translated: String
}

enum PageTranslationSettings {
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "Reader.pageTranslation")
    }
}

final class PageTranslator {
    static let shared = PageTranslator()

    private var cache: [String: [TranslatedTextBlock]] = [:]
    private let lock = NSLock()

    private init() {}

    func translate(image: UIImage) async -> [TranslatedTextBlock] {
        guard let cgImage = image.cgImage else { return [] }

        let lines = await Self.recognizeText(in: cgImage)
        guard !lines.isEmpty else { return [] }

        let groups = Self.group(lines: lines)
        guard !groups.isEmpty else { return [] }

        let cacheKey = groups.map(\.text).joined(separator: "\n")
        lock.lock()
        let cached = cache[cacheKey]
        lock.unlock()
        if let cached { return cached }

        var blocks: [TranslatedTextBlock] = []
        for group in groups {
            guard let translated = await Self.translateText(group.text) else { continue }
            let trimmed = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != group.text else { continue }
            blocks.append(TranslatedTextBlock(rect: group.rect, original: group.text, translated: trimmed))
        }

        lock.lock()
        cache[cacheKey] = blocks
        lock.unlock()
        return blocks
    }

    // MARK: - OCR

    private struct RecognizedLine {
        let rect: CGRect // normalized, top-left origin
        let text: String
    }

    private static func recognizeText(in cgImage: CGImage) async -> [RecognizedLine] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-US", "ko-KR", "ja-JP"]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return []
            }

            let observations = request.results ?? []
            var lines: [RecognizedLine] = []
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.count >= 2, shouldTranslate(text) else { continue }
                let box = observation.boundingBox
                let rect = CGRect(
                    x: box.minX,
                    y: 1 - box.maxY,
                    width: box.width,
                    height: box.height
                )
                lines.append(RecognizedLine(rect: rect, text: text))
            }
            return lines
        }.value
    }

    /// Skip text that is already mostly Chinese, and pure punctuation/numbers.
    private static func shouldTranslate(_ text: String) -> Bool {
        var letters = 0
        var cjk = 0
        for scalar in text.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                letters += 1
                if (0x4E00...0x9FFF).contains(scalar.value) {
                    cjk += 1
                }
            }
        }
        guard letters >= 2 else { return false }
        return Double(cjk) / Double(letters) < 0.5
    }

    // MARK: - Grouping lines into speech bubbles

    private struct LineGroup {
        var rect: CGRect
        var text: String
    }

    private static func group(lines: [RecognizedLine]) -> [LineGroup] {
        let sorted = lines.sorted {
            if abs($0.rect.minY - $1.rect.minY) > 0.01 {
                return $0.rect.minY < $1.rect.minY
            }
            return $0.rect.minX < $1.rect.minX
        }

        var groups: [LineGroup] = []
        for line in sorted {
            var merged = false
            for index in groups.indices {
                let group = groups[index]
                let verticalGap = line.rect.minY - group.rect.maxY
                let lineHeight = max(line.rect.height, 0.001)
                let horizontalOverlap = min(line.rect.maxX, group.rect.maxX) - max(line.rect.minX, group.rect.minX)
                let centerDistance = abs(line.rect.midX - group.rect.midX)
                let closeVertically = verticalGap >= -lineHeight && verticalGap < lineHeight * 1.2
                let aligned = horizontalOverlap > 0 || centerDistance < 0.18
                if closeVertically && aligned {
                    groups[index].rect = group.rect.union(line.rect)
                    groups[index].text += " " + line.text
                    merged = true
                    break
                }
            }
            if !merged {
                groups.append(LineGroup(rect: line.rect, text: line.text))
            }
        }
        return groups
    }

    // MARK: - Translation (Google Translate, no key, same approach as VeneraX)

    private static func translateText(_ text: String) async -> String? {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: "zh-CN"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? [Any],
                let segments = json.first as? [Any]
            else {
                return nil
            }
            var result = ""
            for segment in segments {
                if let parts = segment as? [Any], let translated = parts.first as? String {
                    result += translated
                }
            }
            return result.isEmpty ? nil : result
        } catch {
            return nil
        }
    }
}

/// Draws translated blocks over the page image. Frames are computed
/// from normalized rects, so it survives rotation and zoom layout.
final class TranslationOverlayView: UIView {
    var blocks: [TranslatedTextBlock] = [] {
        didSet { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clear() {
        blocks = []
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.removeFromSuperview() }
        guard bounds.width > 0, bounds.height > 0 else { return }

        for block in blocks {
            let padding: CGFloat = 5
            var frame = CGRect(
                x: block.rect.minX * bounds.width - padding,
                y: block.rect.minY * bounds.height - padding,
                width: block.rect.width * bounds.width + padding * 2,
                height: block.rect.height * bounds.height + padding * 2
            )
            frame = frame.intersection(bounds)
            guard frame.width > 12, frame.height > 10 else { continue }

            let label = UILabel(frame: frame)
            label.text = block.translated
            label.textColor = .black
            label.backgroundColor = UIColor.white.withAlphaComponent(0.94)
            label.layer.cornerRadius = 6
            label.layer.masksToBounds = true
            label.textAlignment = .center
            label.numberOfLines = 0
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.45
            label.font = .systemFont(ofSize: 14, weight: .medium)
            addSubview(label)
        }
    }
}
