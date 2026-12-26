import Combine
import Foundation
import PDFKit
import PreviewOnKernel

struct Hit: Equatable, Sendable {
    let page: Int
    let range: NSRange
    let before: String
    let term: String
    let after: String

    init(page: Int, range: NSRange, text: NSString, context: Int) {
        self.page = page
        self.range = range
        func part(_ start: Int, _ end: Int) -> String {
            guard start < end else { return "" }
            let region = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
            return text.substring(with: region).replacingOccurrences(of: "\n", with: " ")
        }
        let from = max(0, range.location - context)
        let to = min(text.length, NSMaxRange(range) + context)
        before = (from > 0 && context > 0 ? "…" : "") + part(from, range.location)
        term = part(range.location, NSMaxRange(range))
        after = part(NSMaxRange(range), to) + (to < text.length && context > 0 ? "…" : "")
    }
}

struct SearchOptions: Sendable, Equatable {
    var exactCase = false
    var wholeWords = false
    var byFrequency = false
}

@MainActor
final class SearchState: ObservableObject {
    @Published var query = ""
    @Published var options = SearchOptions()
    @Published private(set) var hits: [Hit] = []
    @Published private(set) var position = 0
    @Published private(set) var running = false
    @Published private(set) var error: String?
    private var job: Task<Void, Never>?
    nonisolated static let limit = 10_000

    var current: Hit? { hits.indices.contains(position) ? hits[position] : nil }

    func cancel() {
        job?.cancel()
        job = nil
        hits = []
        position = 0
        running = false
        error = nil
    }

    func start(in plan: Composition) {
        cancel()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let options = options
        running = true
        job = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(180))
                let worker = Task.detached(priority: .userInitiated) {
                    try Self.find(term, in: plan, limit: Self.limit, options: options)
                }
                let found = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { return }
                self?.hits = found
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = message(for: error)
            }
            self?.running = false
        }
    }

    func select(_ index: Int) {
        if hits.indices.contains(index) { position = index }
    }

    func advance(_ distance: Int) {
        guard !hits.isEmpty else { return }
        position = (position + distance + hits.count) % hits.count
    }

    nonisolated static func find(
        _ term: String, in plan: Composition, limit: Int, options: SearchOptions = .init()
    ) throws -> [Hit] {
        guard !term.isEmpty, limit > 0 else { return [] }
        let flags: NSString.CompareOptions = options.exactCase ? [] : [.caseInsensitive, .diacriticInsensitive]
        let document = try plan.document()
        var results: [Hit] = []
        for index in plan.pages.indices {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index), let text = page.string as NSString? else { return }
                var begins: Set<Int> = []
                var ends: Set<Int> = []
                if options.wholeWords {
                    text.enumerateSubstrings(
                        in: NSRange(location: 0, length: text.length),
                        options: [.byWords, .substringNotRequired]
                    ) { _, range, _, _ in
                        begins.insert(range.location)
                        ends.insert(NSMaxRange(range))
                    }
                }
                var start = 0
                while start < text.length, results.count < limit {
                    try Task.checkCancellation()
                    let match = text.range(
                        of: term, options: flags,
                        range: NSRange(location: start, length: text.length - start))
                    guard match.location != NSNotFound, match.length > 0 else { break }
                    if !options.wholeWords
                        || (begins.contains(match.location) && ends.contains(NSMaxRange(match))),
                        let selection = page.selection(for: match),
                        page.bounds(for: .cropBox).intersects(selection.bounds(for: page))
                    {
                        results.append(
                            Hit(
                                page: index, range: match, text: text,
                                context: plan.pages[index].crop == Page.full ? 20 : 0))
                    }
                    start = NSMaxRange(match)
                }
            }
            if results.count >= limit { break }
        }
        if options.byFrequency {
            let counts = Dictionary(grouping: results, by: \.page).mapValues(\.count)
            results.sort { counts[$0.page, default: 0] > counts[$1.page, default: 0] }
        }
        return results
    }
}
