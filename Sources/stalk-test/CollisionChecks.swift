import Foundation
import STalkCore

// Name collisions between the files of one project / folder (docs/STAGE7-PACKAGES-DESIGN.md 8.1–8.3).

private func quietInterpreter(_ handled: UnsafeMutablePointer<[STError]>? = nil) -> STInterpreter {
    let I = STInterpreter()
    I.transcriptOutput = { _ in }
    I.warningHandler = { _ in }
    I.errorHandler = { e in handled?.pointee.append(e) }
    return I
}

private func defined(_ name: String) -> Bool { NSClassFromString(name) != nil }

func runCollisionChecks() {
    runnerCheck("stage7 collisions: the same class in two files of a project — neither loads, an unrelated file does") {
        let d = tempDir("col-class")
        write(d, "LibA/A.st", "NSObject subclass: RColHelper [ who [ ^ 'A' ] ]\n")
        write(d, "LibB/B.st", "NSObject subclass: RColHelper [ who [ ^ 'B' ] ]\n")
        write(d, "Other.st", "NSObject subclass: RColOther [ who [ ^ 'other' ] ]\n")
        var handled: [STError] = []
        let I = quietInterpreter(&handled)
        let project = STProject(root: d, interpreter: I)
        let errors = project.load()
        var problems: [String] = []
        let texts = errors.map { $0.fullDescription }
        if texts != ["NameCollision: RColHelper is defined in both LibA/A.st:1 and LibB/B.st:1"] { problems.append("errors \(texts)") }
        if handled.count != errors.count { problems.append("error handler got \(handled.count)") }
        if let e = errors.first as? STNameCollision {
            if !(e.file ?? "").hasSuffix("LibB/B.st") || e.line != 1 || e.column != 20 { problems.append("second location \(e.file ?? "nil"):\(e.line):\(e.column)") }
            if !e.firstFile.hasSuffix("LibA/A.st") || e.firstLine != 1 || e.firstColumn != 20 { problems.append("first location \(e.firstFile):\(e.firstLine):\(e.firstColumn)") }
            if e.name != "RColHelper" { problems.append("name \(e.name)") }
        } else { problems.append("not an STNameCollision") }
        if defined("RColHelper") { problems.append("RColHelper was loaded") }
        if evalString(I, "RColOther new who") != "'other'" { problems.append("unrelated file not loaded") }
        // fileInDirectory: an error in a file that ran is reported after the collision that likely caused it.
        write(d, "main.st", "RColOther new who.\nRColOther new rColMissing\n")
        do { _ = try quietInterpreter().fileInDirectory(d); problems.append("fileInDirectory: no error") } catch let e as STNameCollision {
            let lines = e.effectiveMessageText.components(separatedBy: "\n")
            if lines.count != 2 || lines[0] != "RColHelper is defined in both LibA/A.st:1 and LibB/B.st:1" || !lines[1].hasPrefix("MessageNotUnderstood:")
                || !e.report.contains("main.st:2") { problems.append("fileInDirectory: \(e.report)") }
        }
        return (problems.isEmpty, problems.isEmpty ? texts[0] : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: the same extension method in two files; fileInDirectory: runs the rest and throws") {
        let d = tempDir("col-ext")
        write(d, "AlphaKit/AlphaKit.st", "\"Alpha\"\nNSString extend [ rColShout [ ^ 'alpha' ] ]\nNSString class extend [ rColHello [ ^ 1 ] ]\n")
        write(d, "BetaKit/BetaKit.st", "\"Beta\"\nNSString extend [ rColShout [ ^ 'beta' ] ]\nNSString class extend [ rColHello [ ^ 2 ] ]\n")
        write(d, "Fine.st", "NSString extend [ rColFine [ ^ 'fine' ] ]\n")
        // Two blocks of one file may repeat a method (unchanged behaviour).
        write(d, "Twice.st", "NSString extend [ rColTwice [ ^ 1 ] ]\nNSString extend [ rColTwice [ ^ 2 ] ]\n")
        let I = quietInterpreter()
        var problems: [String] = []
        var detail = ""
        do { _ = try I.fileInDirectory(d); problems.append("no error") } catch let e as STNameCollision {
            detail = e.effectiveMessageText
            let expected = "NSString>>rColShout is defined in both AlphaKit/AlphaKit.st:2 and BetaKit/BetaKit.st:2\n" +
                           "NSString class>>rColHello is defined in both AlphaKit/AlphaKit.st:3 and BetaKit/BetaKit.st:3"
            if detail != expected { problems.append("message '\(detail)'") }
            if e.others.count != 1 || e.others.first?.name != "NSString class>>rColHello" { problems.append("others \(e.others.map { $0.name })") }
        }
        if !evalString(I, "'x' rColShout").contains("does not understand") { problems.append("rColShout installed: \(evalString(I, "'x' rColShout"))") }
        if !evalString(I, "NSString rColHello").contains("does not understand") { problems.append("rColHello installed") }
        if evalString(I, "'x' rColFine") != "'fine'" { problems.append("unrelated file not loaded") }
        if evalString(I, "'x' rColTwice") != "2" { problems.append("two blocks in one file: \(evalString(I, "'x' rColTwice"))") }
        return (problems.isEmpty, problems.isEmpty ? detail.replacingOccurrences(of: "\n", with: " / ") : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: an extension method against a class-body method of another file") {
        let d = tempDir("col-body")
        write(d, "A.st", "NSObject subclass: RColBody [\n    foo [ ^ 1 ]\n]\nRColBody extend [ bar [ ^ 1 ] ]\n")
        write(d, "B.st", "RColBodyBase extend [ baz [ ^ 3 ] ]\n\nRColBody extend [ foo [ ^ 2 ] ]\n")
        write(d, "Base.st", "NSObject subclass: RColBodyBase [ ]\n")
        let I = quietInterpreter()
        let errors = STProject(root: d, interpreter: I).load()
        let texts = errors.map { $0.fullDescription }
        var problems: [String] = []
        if texts.first != "NameCollision: RColBody>>foo is defined in both A.st:2 and B.st:3" { problems.append("errors \(texts)") }
        if errors.filter({ $0 is STNameCollision }).count != 1 { problems.append("\(errors.count) collision errors") }
        if defined("RColBody") { problems.append("A.st was loaded") }
        if !evalString(I, "RColBodyBase new baz").contains("does not understand") { problems.append("B.st was loaded") }
        if !defined("RColBodyBase") { problems.append("Base.st not loaded") }
        return (problems.isEmpty, problems.isEmpty ? texts[0] : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: a reload (and sys fileIn:) that would collide applies nothing and keeps the old definitions") {
        let d = tempDir("col-reload")
        write(d, "A.st", "NSObject subclass: RColR1 [ who [ ^ 'A' ] ]\nNSString extend [ rColR [ ^ 'A' ] ]\n")
        write(d, "B.st", "NSObject subclass: RColR2 [ who [ ^ 'old' ] ]\n")
        var handled: [STError] = []
        let I = quietInterpreter(&handled)
        let project = STProject(root: d, interpreter: I)
        var problems: [String] = []
        if !project.load().isEmpty { problems.append("load errors") }
        let b = (d as NSString).appendingPathComponent("B.st")
        write(d, "B.st", "NSObject subclass: RColR2 [ who [ ^ 'new' ] ]\nNSObject subclass: RColR1 [ who [ ^ 'B' ] ]\nNSString extend [ rColR [ ^ 'B' ] ]\n")
        let e = project.reload(b)
        let msg = e?.effectiveMessageText ?? "none"
        let expected = "RColR1 is defined in both A.st:1 and B.st:2; remove it from A.st and save A.st first\n" +
                       "NSString>>rColR is defined in both A.st:2 and B.st:3; remove it from A.st and save A.st first"
        if msg != expected { problems.append("message '\(msg)'") }
        if let c = e as? STNameCollision {
            if !(c.file ?? "").hasSuffix("/B.st") || c.line != 2 || !c.firstFile.hasSuffix("/A.st") { problems.append("locations \(c.file ?? "nil"):\(c.line) / \(c.firstFile)") }
        } else { problems.append("not an STNameCollision: \(e?.fullDescription ?? "nil")") }
        if handled.count != 1 { problems.append("error handler got \(handled.count)") }
        if evalString(I, "RColR2 new who") != "'old'" { problems.append("part of the reload applied: \(evalString(I, "RColR2 new who"))") }
        if evalString(I, "RColR1 new who") != "'A'" || evalString(I, "'x' rColR") != "'A'" { problems.append("A's definitions replaced") }
        // sys fileIn: of a file inside the project is checked the same way.
        let viaFileIn = evalString(I, "sys fileIn: '\(b)'")
        if !viaFileIn.hasPrefix("error NameCollision: RColR1 is defined in both A.st:1 and B.st:2") { problems.append("sys fileIn: \(viaFileIn)") }
        if evalString(I, "RColR2 new who") != "'old'" { problems.append("sys fileIn: applied part of the file") }
        return (problems.isEmpty, problems.isEmpty ? msg.replacingOccurrences(of: "\n", with: " / ") : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: moving a class between files works when the old file is saved first") {
        let d = tempDir("col-move")
        write(d, "A.st", "NSObject subclass: RColMove [ who [ ^ 'A' ] ]\n")
        let I = quietInterpreter()
        let project = STProject(root: d, interpreter: I)
        var problems: [String] = []
        if !project.load().isEmpty { problems.append("load errors") }
        let a = (d as NSString).appendingPathComponent("A.st"), b = (d as NSString).appendingPathComponent("B.st")
        // Wrong order: B first.
        write(d, "B.st", "NSObject subclass: RColMove [ who [ ^ 'B' ] ]\n")
        let wrong = project.reload(b)?.effectiveMessageText ?? "none"
        if wrong != "RColMove is defined in both A.st:1 and B.st:1; remove it from A.st and save A.st first" { problems.append("wrong order: \(wrong)") }
        if evalString(I, "RColMove new who") != "'A'" { problems.append("B applied in the wrong order") }
        // Right order: A without the class, then B.
        write(d, "A.st", "\"moved to B.st\"\n")
        if let e = project.reload(a) { problems.append("reload A: \(e.fullDescription)") }
        if evalString(I, "RColMove new who") != "'A'" { problems.append("class removed from the runtime") }
        if let e = project.reload(b) { problems.append("reload B: \(e.fullDescription)") }
        if evalString(I, "RColMove new who") != "'B'" { problems.append("after the move: \(evalString(I, "RColMove new who"))") }
        // ...and now A may not take it back.
        write(d, "A.st", "NSObject subclass: RColMove [ who [ ^ 'A again' ] ]\n")
        let back = project.reload(a)?.effectiveMessageText ?? "none"
        if !back.hasPrefix("RColMove is defined in both B.st:1 and A.st:1") { problems.append("taking it back: \(back)") }
        // Renaming a file (B.st → C.st): the deleted file no longer claims the class.
        try? FileManager.default.moveItem(atPath: b, toPath: (d as NSString).appendingPathComponent("C.st"))
        if let e = project.reload((d as NSString).appendingPathComponent("C.st")) { problems.append("after renaming: \(e.fullDescription)") }
        return (problems.isEmpty, problems.isEmpty ? "wrong order: \(wrong)" : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: other groups, fresh interpreters, the workspace and lone files may redefine a name") {
        let d1 = tempDir("col-g1"), d2 = tempDir("col-g2"), lone = tempDir("col-lone")
        write(d1, "Same.st", "NSObject subclass: RColSame [ who [ ^ 1 ] ]\nNSString extend [ rColSame [ ^ 1 ] ]\n")
        write(d2, "Same.st", "NSObject subclass: RColSame [ who [ ^ 2 ] ]\nNSString extend [ rColSame [ ^ 2 ] ]\n")
        write(lone, "Lone.st", "NSObject subclass: RColSame [ who [ ^ 3 ] ]\n")
        var problems: [String] = []
        let I = quietInterpreter()
        let p1 = STProject(root: d1, interpreter: I), p2 = STProject(root: d2, interpreter: I)
        if !p1.load().isEmpty || !p2.load().isEmpty { problems.append("two projects in one interpreter collided") }
        if evalString(I, "RColSame new who") != "2" { problems.append("later project did not win") }
        do { try I.fileInDirectory(d1) } catch let e as STError { problems.append("fileInDirectory: \(e.fullDescription)") }
        do { try I.fileIn((lone as NSString).appendingPathComponent("Lone.st")) } catch let e as STError { problems.append("lone file: \(e.fullDescription)") }
        if evalString(I, "RColSame new who") != "3" { problems.append("lone file did not win") }
        // The workspace may redefine a project class; the project file may then be reloaded.
        if evalString(I, "NSObject subclass: RColSame [ who [ ^ 4 ] ]. RColSame new who") != "4" { problems.append("workspace redefinition") }
        if let e = p1.reload((d1 as NSString).appendingPathComponent("Same.st")) { problems.append("reload after workspace: \(e.fullDescription)") }
        for _ in 0..<3 {
            do { try quietInterpreter().fileInDirectory(d2) } catch let e as STError { problems.append("fresh interpreter: \(e.fullDescription)") }
        }
        // A project that went away no longer claims its files.
        let d3 = tempDir("col-gone")
        write(d3, "A.st", "NSObject subclass: RColGone [ ]\n")
        write(d3, "B.st", "\"empty\"\n")
        autoreleasepool { _ = STProject(root: d3, interpreter: I).load() }
        write(d3, "B.st", "NSObject subclass: RColGone [ ]\n")
        do { try I.fileIn((d3 as NSString).appendingPathComponent("B.st")) } catch let e as STError { problems.append("after the project went away: \(e.fullDescription)") }
        return (problems.isEmpty, problems.isEmpty ? "two projects, fileInDirectory:, a lone file, the workspace and 3 fresh interpreters redefined RColSame silently" : problems.joined(separator: "; "))
    }

    runnerCheck("stage7 collisions: no example folder has a collision") {
        let ex = (root as NSString).appendingPathComponent("Examples")
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: ex)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        var found: [String] = []
        for name in dirs {
            let dir = (ex as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            do { found += try STInterpreter().nameCollisions(inDirectory: dir).map { "\(name): \($0.effectiveMessageText)" } } catch let e as STError {
                found.append("\(name): \(e.fullDescription)")
            }
        }
        return (found.isEmpty && !dirs.isEmpty, found.isEmpty ? "\(dirs.count) folders checked" : found.joined(separator: "\n"))
    }
}
