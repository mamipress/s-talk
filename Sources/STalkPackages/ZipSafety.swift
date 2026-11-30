import Foundation
import STalkCore

/// Checks a ZIP archive before `ditto` unpacks it: every entry must stay inside the destination
/// (no absolute paths, no `..`, no backslashes or drive letters) and no entry may be a symbolic link.
/// The unpacked tree is checked again afterwards.
enum ZipSafety {
    static func extract(_ archive: String, to dest: String, tools: ToolRunner) throws {
        let names = try entryNames(archive)
        guard !names.isEmpty else { throw STPackageError("the ZIP archive \((archive as NSString).lastPathComponent) is empty") }
        try FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: true)
        try tools.run("/usr/bin/ditto", ["-x", "-k", archive, dest])
        try checkTree(dest)
    }

    /// The entry names, after checking each of them. Throws for unsafe entries and for archives it cannot read.
    static func entryNames(_ archive: String) throws -> [String] {
        guard let data = FileManager.default.contents(atPath: archive) else { throw STPackageError("cannot read \(archive)") }
        let name = (archive as NSString).lastPathComponent
        func bad(_ why: String) -> STPackageError { STPackageError("refusing the ZIP archive \(name): \(why)") }
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // End of central directory: the last "PK\5\6" within 64 KiB + 22 bytes of the end.
        guard b.count >= 22 else { throw bad("not a ZIP archive") }
        var eocd = -1
        var i = b.count - 22
        let limit = max(0, b.count - 22 - 65535)
        while i >= limit { if b[i] == 0x50, b[i + 1] == 0x4b, b[i + 2] == 5, b[i + 3] == 6 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw bad("not a ZIP archive") }
        let count = u16(eocd + 10), size = u32(eocd + 12), offset = u32(eocd + 16)
        if count == 0xFFFF || offset == 0xFFFF_FFFF || size == 0xFFFF_FFFF { throw bad("ZIP64 archives are not supported") }
        guard offset + size <= b.count else { throw bad("damaged central directory") }
        var names: [String] = []
        var p = offset
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x0201_4b50 else { throw bad("damaged central directory") }
            let madeBy = b[p + 5], nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32), attrs = u32(p + 38)
            guard p + 46 + nameLen <= b.count else { throw bad("damaged central directory") }
            let entry = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            if madeBy == 3, (attrs >> 16) & 0xF000 == 0xA000 { throw bad("it contains a symbolic link (\(entry))") }
            if entry.hasPrefix("/") || entry.contains("\\") || entry.contains("\0") { throw bad("an entry has an absolute or unusual path (\(entry))") }
            if entry.count >= 2, entry.dropFirst().first == ":" { throw bad("an entry has a drive letter (\(entry))") }
            if entry.split(separator: "/", omittingEmptySubsequences: false).contains("..") { throw bad("an entry leaves the destination folder (\(entry))") }
            names.append(entry)
            p += 46 + nameLen + extraLen + commentLen
        }
        return names
    }

    /// After unpacking: no symbolic links, nothing but files and folders.
    static func checkTree(_ dir: String) throws {
        guard let e = FileManager.default.enumerator(atPath: dir) else { return }
        while let rel = e.nextObject() as? String {
            let t = e.fileAttributes?[.type] as? FileAttributeType
            if t != .typeDirectory && t != .typeRegular {
                try? FileManager.default.removeItem(atPath: dir)
                throw STPackageError("refusing the ZIP archive: it unpacked a symbolic link or special file (\(rel))")
            }
        }
    }

    /// GitHub-style archives hold one folder: its inside is the package. `__MACOSX` and dot files do not count.
    static func unwrapped(_ dir: String) -> String {
        let items = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") && $0 != "__MACOSX" }
        if items.count == 1 {
            let only = (dir as NSString).appendingPathComponent(items[0])
            if FileOps.isDirectory(only) { return only }
        }
        return dir
    }
}
