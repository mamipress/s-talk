import Foundation
import STalkCore

/// Completion candidates from the SDK metadata: enum cases, constants and C functions (`NSUTF8StringEncoding`, `NSMakeRect`).
@MainActor
enum STSDKCompletions {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        _ = STCompletionEngine.addProvider { request in
            // Names are long and numerous: wait for two typed characters, and only where an expression can start.
            guard request.position == .expression, request.prefix.count >= 2 else { return [] }
            let api = STAPIMetadata.shared
            return api.names(withPrefix: request.prefix, limit: 100).map { name in
                let detail: String
                switch api.kind(ofName: name) {
                case .enumCase?, .number?: detail = api.value(forName: name).map { "= \($0)" } ?? "constant"
                case .function?: detail = "C function"
                default: detail = "constant"
                }
                return STCompletionItem(label: name, detail: detail, kind: .other)
            }
        }
    }
}
