import Foundation
import PDFKit
import PreviewOnKernel
import Vision

struct RecognizedText: Sendable {
    struct Line: Sendable {
        let text: String
        /// Unrotated PDF page coordinates in the current crop box.
        let bounds: CGRect
    }

    let body: String
    let method: String
    let lines: [Line]
}

enum TextRecognition {
    static func read(_ plan: Composition, index: Int, forceOCR: Bool) throws -> RecognizedText {
        guard plan.pages.indices.contains(index),
            let source = plan.sources[plan.pages[index].source],
            source.restriction == nil
        else { throw DocumentError.readOnly }
        let page = try plan.individualPage(index)
        let box = page.bounds(for: .cropBox)
        if !forceOCR && !source.isImage, let selection = page.selection(for: box),
            let visible = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !visible.isEmpty
        {
            let lines = selection.selectionsByLine().compactMap { item -> RecognizedText.Line? in
                let bounds = item.bounds(for: page).intersection(box)
                guard !bounds.isEmpty, let text = item.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !text.isEmpty
                else { return nil }
                return .init(text: text, bounds: bounds)
            }
            return RecognizedText(body: visible, method: "PDF 文本层", lines: lines)
        }
        try Task.checkCancellation()
        let image = try Exporter.raster(page, scale: 3, maxSide: 3000, opaque: true)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = Set(try request.supportedRecognitionLanguages())
        let languages = ["zh-Hans", "zh-Hant", "en-US"].filter(supported.contains)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()
        let lines = try (request.results ?? []).compactMap { item -> RecognizedText.Line? in
            guard let text = item.topCandidates(1).first?.string else { return nil }
            let rect = item.boundingBox.intersection(Page.full)
            guard !rect.isEmpty else { return nil }
            // Vision uses the bottom-left of the rendered image. Undo the
            // displayed rotation before expanding into this page's PDF box.
            let relative = try Kernel.mapSelection(rect, within: Page.full, turns: page.rotation / 90)
            return .init(text: text, bounds: relative.expanded(in: box))
        }
        guard !lines.isEmpty else { throw DocumentError.noText }
        return RecognizedText(body: lines.map(\.text).joined(separator: "\n"), method: "本机 OCR", lines: lines)
    }
}
