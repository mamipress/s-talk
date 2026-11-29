import Foundation

/// Read-only view of the generated table (`APIMetadataData.table`): one record per line, sorted bytewise
/// by name, tab-separated fields. Lookups are binary searches over the bytes in the binary's text
/// segment, so nothing is parsed or allocated up front and only the touched pages are loaded.
///
///     name  E  value  framework  enumType                 enum case
///     name  N  value  framework                           numeric constant (integer or float)
///     name  S  text   framework                           string constant (\\ \t \n \r escaped)
///     name  C  type   framework                           extern constant (read through dlsym)
///     name  F  types  framework  flags  blocks            C function (flags: i inline, v variadic)
///     sel:  B  blocks framework  Class=blocks ...         method with block parameters
///
/// `blocks` is a space-separated list of "argumentIndex signature" pairs.
struct APITable {
    let base: UnsafePointer<UInt8>
    let count: Int

    static let shared: APITable = {
        let s = APIMetadataData.table
        return APITable(base: s.utf8Start, count: s.utf8CodeUnitCount)
    }()

    private func lineStart(_ i: Int) -> Int {
        var k = i
        while k > 0 && base[k - 1] != 10 { k -= 1 }
        return k
    }

    private func nextLine(_ i: Int) -> Int {
        var k = i
        while k < count && base[k] != 10 { k += 1 }
        return min(k + 1, count)
    }

    /// Compares the name of the line at `line` with `key` (bytewise): <0, 0, >0.
    private func compare(_ line: Int, _ key: [UInt8]) -> Int {
        var i = line, j = 0
        while true {
            let atEnd = i >= count || base[i] == 9 || base[i] == 10
            if atEnd { return j == key.count ? 0 : -1 }
            if j == key.count { return 1 }
            if base[i] != key[j] { return base[i] < key[j] ? -1 : 1 }
            i += 1; j += 1
        }
    }

    /// Offset of the first line whose name is >= key.
    private func lowerBound(_ key: [UInt8]) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = lineStart(lo + (hi - lo) / 2)
            if compare(mid, key) < 0 { lo = nextLine(mid) } else { hi = mid }
        }
        return lo
    }

    private func fields(_ line: Int) -> [String] {
        var out: [String] = []
        var start = line, i = line
        while true {
            if i >= count || base[i] == 10 || base[i] == 9 {
                out.append(String(decoding: UnsafeBufferPointer(start: base + start, count: i - start), as: UTF8.self))
                if i >= count || base[i] == 10 { break }
                start = i + 1
            }
            i += 1
        }
        return out
    }

    /// Fields of the record named `name`, or nil.
    func record(_ name: String) -> [String]? {
        let key = Array(name.utf8)
        if key.isEmpty { return nil }
        let at = lowerBound(key)
        guard at < count, compare(at, key) == 0 else { return nil }
        return fields(at)
    }

    /// Names starting with `prefix`, in table order. `kinds` filters by the kind byte.
    func names(withPrefix prefix: String, limit: Int, kinds: (UInt8) -> Bool) -> [String] {
        let key = Array(prefix.utf8)
        var out: [String] = []
        var at = lowerBound(key)
        while at < count && out.count < limit {
            var i = at, j = 0
            while j < key.count, i < count, base[i] == key[j] { i += 1; j += 1 }
            if j < key.count { break }
            while i < count && base[i] != 9 && base[i] != 10 { i += 1 }
            if i + 1 < count, base[i] == 9, kinds(base[i + 1]) {
                out.append(String(decoding: UnsafeBufferPointer(start: base + at, count: i - at), as: UTF8.self))
            }
            at = nextLine(i)
        }
        return out
    }
}
