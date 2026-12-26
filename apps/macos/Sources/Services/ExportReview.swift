import CryptoKit
import Foundation
import PreviewOnKernel

/// This result belongs to one immutable document revision. Small verified
/// exports are reused so users save exactly the bytes they reviewed.
struct ExportReview: Sendable {
    let sessionID: UUID
    let revision: UInt64
    let bytes: Int
    let repeated: [Kernel.Reuse]
    let cropped: [Int]
    let cached: Data?

    static func prepare(_ plan: Composition) throws -> Self {
        // Only hash PDFs with a matching length, on the worker. A file
        // name or path cannot tell whether the input changed since opening.
        let active = Set(plan.pages.map(\.source)).compactMap { plan.sources[$0] }
        let groups = Dictionary(grouping: active, by: \.inputSize)
        var identities = [UInt64: UInt64]()
        for sources in groups.values where sources.count > 1 {
            var byDigest = [SHA256.Digest: UInt64]()
            for source in sources {
                try Task.checkCancellation()
                let digest = source.identity
                if let firstID = byDigest[digest] {
                    identities[source.id] = firstID
                } else {
                    byDigest[digest] = source.id
                }
            }
        }
        let repeated = try Kernel.reusedPages(in: plan.snapshot, identities: identities)
        let data = try Exporter.data(for: plan, output: .pdf)
        return Self(
            sessionID: plan.sessionID, revision: plan.snapshot.revision, bytes: data.count, repeated: repeated,
            cropped: plan.pages.indices.filter { plan.pages[$0].crop != Page.full },
            cached: data.count <= 64 * 1024 * 1024 ? data : nil)
    }
}
