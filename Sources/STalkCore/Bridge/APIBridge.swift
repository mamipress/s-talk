import Foundation
import STShim

/// Uses the SDK metadata (`STAPIMetadata`) for names the interpreter cannot resolve otherwise.
extension STBridge {
    /// Value of the enum case / constant `name`. The outer optional is nil when the metadata has no such constant.
    func apiConstant(_ name: String) throws -> AnyObject?? {
        if let hit = apiConstants[name] { return hit }
        guard let e = STAPIMetadata.shared.entry(name), e.kind != .function, e.kind != .blockMethod else {
            apiConstants[name] = .some(nil)
            return nil
        }
        switch STAPIMetadata.shared.resolve(e) {
        case .value(let v):
            apiConstants[name] = .some(.some(v))
            return .some(v)
        case .notLoaded:
            // Not cached: the framework may be imported later.
            throw interp.makeError(STRuntimeError.self, "constant '\(name)' belongs to \(e.framework), which is not loaded (try sys import: '\(e.framework)')")
        case .unsupported(let why):
            throw interp.makeError(STTypeMismatch.self, "constant '\(name)' (\(e.framework)) cannot be used: \(why)")
        }
    }

    /// `sys apiNames:`: constants, enum cases and functions with a prefix.
    func apiNames(_ prefix: String) -> NSMutableArray {
        NSMutableArray(array: STAPIMetadata.shared.names(withPrefix: prefix, limit: 1000).map { $0 as NSString })
    }
}
