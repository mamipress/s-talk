import Foundation
import STalkCore

/// Unit checks of the lookup API that tools (completion) use: `STAPIMetadata.shared`.
func runAPIMetadataChecks() {
    let api = STAPIMetadata.shared
    unitCheck("api: table is present and sorted lookups work at both ends", {
        let first = api.names(withPrefix: "", limit: 1)
        return (api.recordCount > 10_000 && first.count == 1 && api.entry(first[0]) != nil && api.entry("") == nil
                && api.entry("zzzzNoSuchName") == nil && api.entry("0") == nil, "records \(api.recordCount), first \(first)")
    })
    unitCheck("api: every record is found by name and has a known kind", {
        // Walks the whole table through the prefix search, then looks every name up again.
        let all = api.names(withPrefix: "", limit: .max) + api.blockSelectors(withPrefix: "", limit: .max)
        let missing = all.filter { api.entry($0) == nil }
        return (all.count == api.recordCount && missing.isEmpty, "listed \(all.count) of \(api.recordCount); not found: \(missing.prefix(5))")
    })
    unitCheck("api: names(withPrefix:limit:) is sorted, limited and excludes selectors", {
        let n = api.names(withPrefix: "NSWindowStyleMask", limit: 100)
        let limited = api.names(withPrefix: "NS", limit: 7)
        let sel = api.names(withPrefix: "enumerateObjectsUsingBlock", limit: 10)
        return (n.contains("NSWindowStyleMaskTitled") && n == n.sorted() && n.allSatisfy { $0.hasPrefix("NSWindowStyleMask") }
                && limited.count == 7 && sel.isEmpty, "\(n.count) names, limited \(limited.count), selectors \(sel)")
    })
    unitCheck("api: kind(ofName:) and value(forName:)", {
        let kinds: [(String, STAPIKind?)] = [
            ("NSUTF8StringEncoding", .enumCase), ("NSNotFound", .number), ("M_PI", .number), ("NSRunLoopCommonModes", .constant),
            ("NSMakeRange", .function), ("sortedArrayUsingComparator:", .blockMethod), ("NoSuchNameXyz", nil),
        ]
        let bad = kinds.filter { api.kind(ofName: $0.0) != $0.1 }.map { $0.0 }
        let v = (api.value(forName: "NSUTF8StringEncoding") as? NSNumber)?.intValue
        let s = api.value(forName: "NSRunLoopCommonModes") as? String
        let none = api.value(forName: "NSMakeRange")
        return (bad.isEmpty && v == 4 && s == "kCFRunLoopCommonModes" && none == nil, "wrong kinds \(bad), value \(String(describing: v)), \(String(describing: s))")
    })
    unitCheck("api: functionSignature and entry flags", {
        let a = api.functionSignature("NSMakeRange"), b = api.functionSignature("NSUTF8StringEncoding")
        let e = api.entry("NSMakeRange"), log = api.entry("NSLog")
        return (a == "{_NSRange=QQ}QQ" && b == nil && e?.isInline == true && e?.framework == "Foundation"
                && log?.isVariadic == true && log?.isInline == false, "\(String(describing: a)) \(String(describing: e))")
    })
    unitCheck("api: block signatures by selector and by receiver class", {
        let a = api.blockSignature(forSelector: "enumerateMatchesInString:options:range:usingBlock:", argumentIndex: 3)
        let b = api.blockSignature(forSelector: "enumerateMatchesInString:options:range:usingBlock:", argumentIndex: 0)
        let arr = api.blockSignatures(forSelector: "enumerateObjectsUsingBlock:", receiverClass: NSMutableArray.self)
        let set = api.blockSignatures(forSelector: "enumerateObjectsUsingBlock:", receiverClass: NSMutableSet.self)
        let fn = api.entry("dispatch_async")?.blockSignatures
        return (a == "v@?@Q^B" && b == nil && arr == [0: "v@?@Q^B"] && set == [0: "v@?@^B"] && fn == [1: "v@?"]
                && api.blockSignatures(forSelector: "count", receiverClass: NSArray.self).isEmpty, "\(String(describing: a)) \(arr) \(set)")
    })
}
