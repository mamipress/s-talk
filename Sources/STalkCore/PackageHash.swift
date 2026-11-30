import Foundation
import CommonCrypto

/// SHA-256 of a package folder, recorded in `stalk.lock` (canonical rule in STAGE7-PACKAGES-NOTES):
/// every entry whose relative path has no component starting with "." is taken, sorted by the UTF-8 bytes of
/// the relative path ("/" separators). Each contributes `path NUL kind NUL length NUL bytes` where kind is "f"
/// (regular file; bytes = contents) or "l" (symbolic link; bytes = the link text). Directories contribute nothing.
public enum STPackageHash {
    public static func of(directory dir: String) throws -> String {
        var h = SHA256Stream()
        for (rel, kind, data) in try entries(dir) {
            h.update(Data(rel.utf8)); h.update(Data([0]))
            h.update(Data(kind.utf8)); h.update(Data([0]))
            h.update(Data(String(data.count).utf8)); h.update(Data([0]))
            h.update(data)
        }
        return h.hex()
    }

    /// SHA-256 of one file (ZIP archives).
    public static func of(file: String) throws -> String {
        guard let d = FileManager.default.contents(atPath: file) else { throw STPackageError("cannot read \(file)") }
        return of(data: d)
    }

    public static func of(data: Data) -> String {
        var h = SHA256Stream()
        h.update(data)
        return h.hex()
    }

    /// Relative paths (sorted as above) of the files that count, with their kind and bytes.
    static func entries(_ dir: String) throws -> [(String, String, Data)] {
        let fm = FileManager.default
        var rels: [String] = []
        guard let e = fm.enumerator(atPath: dir) else { throw STPackageError("cannot read the folder \(dir)") }
        while let rel = e.nextObject() as? String {
            if (rel as NSString).lastPathComponent.hasPrefix(".") { e.skipDescendants(); continue }
            rels.append(rel)
        }
        rels.sort { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        var out: [(String, String, Data)] = []
        for rel in rels {
            let full = (dir as NSString).appendingPathComponent(rel)
            let type = (try? fm.attributesOfItem(atPath: full)[.type] as? FileAttributeType) ?? nil
            if type == .typeSymbolicLink {
                let target = (try? fm.destinationOfSymbolicLink(atPath: full)) ?? ""
                out.append((rel, "l", Data(target.utf8)))
            } else if type == .typeRegular {
                guard let d = fm.contents(atPath: full) else { throw STPackageError("cannot read \(full)") }
                out.append((rel, "f", d))
            }
        }
        return out
    }
}

struct SHA256Stream {
    private var ctx = CC_SHA256_CTX()
    init() { CC_SHA256_Init(&ctx) }
    mutating func update(_ d: Data) {
        d.withUnsafeBytes { p in _ = CC_SHA256_Update(&ctx, p.baseAddress, CC_LONG(d.count)) }
    }
    mutating func hex() -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &ctx)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
