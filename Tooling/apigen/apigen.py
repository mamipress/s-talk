#!/usr/bin/env python3
"""Generates the s-talk API metadata table from the macOS SDK headers (via libclang).

Usage:  python3 Tooling/apigen/apigen.py            (from the repository root)
        python3 Tooling/apigen/apigen.py --tsv out.tsv --stats

Output: Sources/STalkCore/APIMetadata/APIMetadataData.swift (the table embedded as one string literal).
The table format is described in APITable.swift.
"""
import argparse, os, re, subprocess, sys, tempfile
from collections import Counter, defaultdict

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cindex_min import *  # noqa: E402,F403

# Frameworks whose declarations are recorded (by the header's path), with the header to import.
FRAMEWORKS = [
    ("Foundation", "Foundation/Foundation.h"),
    ("AppKit", "AppKit/AppKit.h"),
    ("CoreGraphics", "CoreGraphics/CoreGraphics.h"),
    ("QuartzCore", "QuartzCore/QuartzCore.h"),
    ("CoreFoundation", "CoreFoundation/CoreFoundation.h"),
    ("CoreText", "CoreText/CoreText.h"),
    ("WebKit", "WebKit/WebKit.h"),
    ("CoreData", "CoreData/CoreData.h"),
    ("CoreImage", "CoreImage/CoreImage.h"),
    ("ImageIO", "ImageIO/ImageIO.h"),
    ("UniformTypeIdentifiers", "UniformTypeIdentifiers/UniformTypeIdentifiers.h"),
    ("UserNotifications", "UserNotifications/UserNotifications.h"),
    ("CoreLocation", "CoreLocation/CoreLocation.h"),
    ("MapKit", "MapKit/MapKit.h"),
    ("PDFKit", "PDFKit/PDFKit.h"),
    ("AVFoundation", "AVFoundation/AVFoundation.h"),
    ("AVFAudio", None),
    ("AVKit", "AVKit/AVKit.h"),
    ("CoreMedia", None),
]
# Frameworks of which only the block signatures of methods are recorded (keeps the table small).
# A framework whose umbrella header is missing or does not parse is skipped with a warning.
BLOCKS_ONLY = [
    "Accounts", "AuthenticationServices", "CloudKit", "Contacts", "CoreBluetooth", "CoreML", "CoreMotion",
    "CoreSpotlight", "CoreWLAN", "EventKit", "GameController", "GameKit", "ImageCaptureCore", "LinkPresentation",
    "LocalAuthentication", "MediaPlayer", "Metal", "MetalKit", "MultipeerConnectivity", "NaturalLanguage",
    "PassKit", "PencilKit", "Photos", "QuickLookThumbnailing", "Quartz", "ImageKit", "QuartzComposer",
    "ReplayKit", "SafariServices", "SceneKit", "ScreenCaptureKit", "Security", "SoundAnalysis", "Speech",
    "SpriteKit", "StoreKit", "SystemExtensions", "Vision",
]
# Sub-frameworks reached through another umbrella header.
NO_UMBRELLA = {"ImageKit", "QuartzComposer"}
# Headers under usr/include that are recorded: (pseudo framework, import, path pattern).
# stdio.h / unistd.h are left out on purpose: names such as read, write, link, index or exit would
# turn typos of lowercase variables into C functions.
SYSTEM_HEADERS = [
    ("libc", "math.h", r"/usr/include/(math|_?stdlib|_?string|malloc/_malloc)\.h$"),
    ("libc", "stdlib.h", None),
    ("libc", "string.h", None),
    ("dispatch", "dispatch/dispatch.h", r"/usr/include/dispatch/[^/]+\.h$"),
    ("objc", "objc/runtime.h", r"/usr/include/objc/(runtime|objc|NSObjCRuntime)\.h$"),
]

# Macros that are never recorded: private names, header guards, availability and configuration switches,
# YES / NO (Smalltalk has true / false) and the SVID error codes of math.h (DOMAIN, OVERFLOW ...).
SKIP_MACRO = re.compile(
    r"^_|_H_?$|AVAILAB|DEPRECAT|_UNAVAILABLE|^(NS|CF|CG|CA|API|APPKIT|FOUNDATION|OBJC|COREMEDIA|PLATFORM|UNIFIED)_"
    r"|_DEFINED$|_OVERLAY$|^DISPATCH_(API_VERSION|APPLY_AUTO_AVAILABLE|.*_INLINE.*|.*_TYPED.*)$|_(HAVE|HAS|SUPPORTS|DECLARE|USE|IS|DEPLOYING|SAME_AS)_|_SEPARATE$|PTRAUTH"
    r"|^(YES|NO|TRUE|FALSE|DOMAIN|SING|OVERFLOW|UNDERFLOW|TLOSS|PLOSS|X_TLOSS|HUGE)$")
FRAMEWORK_RE = re.compile(r"/([A-Za-z0-9_]+)\.framework/")


class Generator:
    def __init__(self, target, sdk, verbose):
        self.cl = Clang()
        self.lib = self.cl.lib
        self.sdk = sdk
        self.verbose = verbose
        self.args = ["-x", "objective-c", "-isysroot", sdk, "-target", target, "-fblocks", "-Wno-everything"]
        self.wanted = {name for name, _ in FRAMEWORKS}
        self.blocks_only = set()
        self.sys_patterns = [(fw, re.compile(p)) for fw, _, p in SYSTEM_HEADERS if p]
        self.file_cache = {}
        self.records = {}                  # name -> [kind, fields...]
        self.blocks = defaultdict(dict)    # selector -> {container: {index: signature}}
        self.block_fw = {}                 # selector -> framework of the first declaration
        self.macros = {}                   # name -> framework
        self.dropped = Counter()

    def log(self, *a):
        if self.verbose:
            print(*a, file=sys.stderr)

    # ---- helpers -----------------------------------------------------------------------

    def framework_of(self, cursor):
        path = self.cl.file_of(cursor)
        if path in self.file_cache:
            return self.file_cache[path]
        fw = None
        m = FRAMEWORK_RE.findall(path)
        if m:
            fw = m[-1] if m[-1] in self.wanted or m[-1] in self.blocks_only else None
        else:
            for name, pat in self.sys_patterns:
                if pat.search(path):
                    fw = name
                    break
        self.file_cache[path] = fw
        return fw

    def enc(self, t):
        e = self.cl.encoding(t)
        if " " in e or "\t" in e or "\n" in e:
            raise RuntimeError("type encoding with whitespace: " + repr(e))
        return e

    def block_signature(self, t):
        """ObjC block signature ('v@?@Q^B') of a type, or None if it is not a block pointer."""
        canon = self.lib.clang_getCanonicalType(t)
        if canon.kind != TYPE_BLOCK_POINTER:
            return None
        fn = self.lib.clang_getPointeeType(canon)
        n = self.lib.clang_getNumArgTypes(fn)
        ret = self.enc(self.lib.clang_getResultType(fn))
        if not ret:
            return None
        args = [self.enc(self.lib.clang_getArgType(fn, i)) for i in range(max(n, 0))]
        if any(a == "" for a in args):
            return None
        return ret + "@?" + "".join(args)

    def add(self, name, record):
        if name and name not in self.records:
            self.records[name] = record

    # ---- declarations ------------------------------------------------------------------

    def visit_enum(self, c, fw):
        tname = self.cl.spelling(c)
        if "(" in tname or " " in tname:
            tname = ""
        unsigned = self.lib.clang_getCanonicalType(self.lib.clang_getEnumDeclIntegerType(c)).kind in UNSIGNED_KINDS
        for k in self.cl.children(c):
            if k.kind != ENUM_CONSTANT_DECL or self.lib.clang_getCursorAvailability(k) == NOT_AVAILABLE:
                continue
            v = self.lib.clang_getEnumConstantDeclUnsignedValue(k) if unsigned else self.lib.clang_getEnumConstantDeclValue(k)
            self.add(self.cl.spelling(k), ["E", str(v), fw, tname])

    def evaluated(self, c):
        """('N'|'S', text) for a variable with a constant initializer (N: integer or float), else None."""
        ev = self.lib.clang_Cursor_Evaluate(c)
        if not ev:
            return None
        try:
            kind = self.lib.clang_EvalResult_getKind(ev)
            if kind == EVAL_INT:
                if self.lib.clang_EvalResult_isUnsignedInt(ev):
                    return ("N", str(self.lib.clang_EvalResult_getAsUnsigned(ev)))
                return ("N", str(self.lib.clang_EvalResult_getAsLongLong(ev)))
            if kind == EVAL_FLOAT:
                d = self.lib.clang_EvalResult_getAsDouble(ev)
                if d != d or d in (float("inf"), float("-inf")):
                    return None
                return ("N", repr(d))
            if kind in (EVAL_OBJC_STR, EVAL_STR, EVAL_CFSTR):
                raw = self.lib.clang_EvalResult_getAsStr(ev)
                if raw is None:
                    return None
                s = raw.decode("utf-8", "replace")
                return ("S", s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r"))
            return None
        finally:
            self.lib.clang_EvalResult_dispose(ev)

    def visit_var(self, c, fw):
        name = self.cl.spelling(c)
        if name.startswith("_"):
            return
        ev = self.evaluated(c)
        if ev:
            self.add(name, [ev[0], ev[1], fw])
            return
        if self.lib.clang_Cursor_getStorageClass(c) == SC_STATIC:
            self.dropped["static variable without a constant value"] += 1
            return
        e = self.enc(self.lib.clang_getCanonicalType(self.lib.clang_getCursorType(c))).lstrip("rnNoORVA")
        if not e:
            self.dropped["variable without an encoding"] += 1
            return
        self.add(name, ["C", e, fw])

    def visit_function(self, c, fw):
        name = self.cl.spelling(c)
        if name.startswith("_"):
            return
        t = self.lib.clang_getCursorType(c)
        n = self.lib.clang_getNumArgTypes(t)
        if n < 0:
            self.dropped["function without a prototype"] += 1
            return
        ret = self.enc(self.lib.clang_getResultType(t))
        args = [self.enc(self.lib.clang_getArgType(t, i)) for i in range(n)]
        if not ret or any(a == "" for a in args):
            self.dropped["function with a type that has no encoding"] += 1
            return
        flags = ""
        if self.lib.clang_Cursor_isFunctionInlined(c) or self.lib.clang_Cursor_getStorageClass(c) == SC_STATIC:
            flags += "i"
        if self.lib.clang_Cursor_isVariadic(c):
            flags += "v"
        sigs = []
        for i in range(n):
            s = self.block_signature(self.lib.clang_getArgType(t, i))
            if s:
                sigs += [str(i), s]
        self.add(name, ["F", ret + "".join(args), fw, flags, " ".join(sigs)])

    def visit_container(self, c, fw_container):
        if c.kind == OBJC_CATEGORY_DECL:
            refs = [k for k in self.cl.children(c) if k.kind == OBJC_CLASS_REF]
            cname = self.cl.spelling(refs[0]) if refs else ""
        elif c.kind == OBJC_PROTOCOL_DECL:
            cname = "<" + self.cl.spelling(c) + ">"
        else:
            cname = self.cl.spelling(c)
        if not cname:
            return
        for k in self.cl.children(c):
            if self.lib.clang_getCursorAvailability(k) == NOT_AVAILABLE:
                continue
            if k.kind in (OBJC_INSTANCE_METHOD_DECL, OBJC_CLASS_METHOD_DECL):
                sigs = {}
                for i in range(max(self.lib.clang_Cursor_getNumArguments(k), 0)):
                    p = self.lib.clang_Cursor_getArgument(k, i)
                    s = self.block_signature(self.lib.clang_getCursorType(p))
                    if s:
                        sigs[i] = s
                if sigs:
                    self.add_block(self.cl.spelling(k), cname, sigs, fw_container)
            elif k.kind == OBJC_PROPERTY_DECL:
                if self.lib.clang_Cursor_getObjCPropertyAttributes(k, 0) & 0x01:  # readonly
                    continue
                s = self.block_signature(self.lib.clang_getCursorType(k))
                if s:
                    setter = self.cl.s(self.lib.clang_Cursor_getObjCPropertySetterName(k))
                    if not setter:
                        n = self.cl.spelling(k)
                        setter = "set" + n[:1].upper() + n[1:] + ":"
                    self.add_block(setter, cname, {0: s}, fw_container)

    def add_block(self, selector, container, sigs, fw):
        self.blocks[selector].setdefault(container, {}).update(sigs)
        self.block_fw.setdefault(selector, fw)

    def collect(self):
        self.dir = tempfile.mkdtemp(prefix="apigen")
        lines = ["#import <%s>" % h for _, h in FRAMEWORKS if h] + ["#include <%s>" % h for _, h, _ in SYSTEM_HEADERS]
        self.prelude = "\n".join(lines) + "\n"   # constants and macros come from these only
        extra = []
        for name in BLOCKS_ONLY:
            if name in NO_UMBRELLA:
                self.blocks_only.add(name)
                continue
            line = "#import <%s/%s.h>\n" % (name, name)
            tu = self.cl.parse(os.path.join(self.dir, "probe.m"), self.args, TU_SKIP_FUNCTION_BODIES, line)
            errs = self.cl.errors(tu)
            self.lib.clang_disposeTranslationUnit(tu)
            if errs:
                print("warning: skipping %s: %s" % (name, errs[0][2]), file=sys.stderr)
                continue
            self.blocks_only.add(name)
            extra.append(line)
        tu = self.cl.parse(os.path.join(self.dir, "all.m"), self.args,
                           TU_DETAILED_PREPROCESSING | TU_SKIP_FUNCTION_BODIES, self.prelude + "".join(extra))
        errs = self.cl.errors(tu)
        if errs:
            raise RuntimeError("the SDK headers did not parse: %s" % (errs[:5],))
        top = self.cl.children(self.lib.clang_getTranslationUnitCursor(tu))
        self.log("top-level cursors:", len(top))
        for c in top:
            k = c.kind
            if k not in (ENUM_DECL, VAR_DECL, FUNCTION_DECL, OBJC_INTERFACE_DECL, OBJC_CATEGORY_DECL,
                         OBJC_PROTOCOL_DECL, MACRO_DEFINITION):
                continue
            fw = self.framework_of(c)
            if fw is None:
                continue
            if fw in self.blocks_only:
                if k in (OBJC_INTERFACE_DECL, OBJC_CATEGORY_DECL, OBJC_PROTOCOL_DECL):
                    self.visit_container(c, fw)
                continue
            if k == MACRO_DEFINITION:
                name = self.cl.spelling(c)
                if (not SKIP_MACRO.search(name) and not self.lib.clang_Cursor_isMacroFunctionLike(c)
                        and self.cl.token_count(tu, c) >= 2):
                    self.macros[name] = fw
                continue
            if self.lib.clang_getCursorAvailability(c) == NOT_AVAILABLE:
                self.dropped["unavailable on macOS"] += 1
                continue
            if k == ENUM_DECL:
                self.visit_enum(c, fw)
            elif k == VAR_DECL:
                self.visit_var(c, fw)
            elif k == FUNCTION_DECL:
                self.visit_function(c, fw)
            else:
                self.visit_container(c, fw)
        self.lib.clang_disposeTranslationUnit(tu)

    # ---- macros ------------------------------------------------------------------------

    def evaluate_macros(self):
        """Object-like macros with a constant value: each is tried as the initializer of a variable."""
        names = sorted(n for n in self.macros if n not in self.records)
        prefix = "__stalk_m_"
        path = os.path.join(self.dir, "macros.m")
        base = self.prelude.count("\n")
        for round_no in range(12):
            body = "".join("static const __auto_type %s%s = (%s);\n" % (prefix, n, n) for n in names)
            tu = self.cl.parse(path, self.args[:-1] + ["-ferror-limit=0", "-Wno-everything"], TU_SKIP_FUNCTION_BODIES,
                               self.prelude + body)
            bad = {line - base - 1 for f, line, _ in self.cl.errors(tu) if f == path and line > base}
            if not bad:
                break
            self.lib.clang_disposeTranslationUnit(tu)
            names = [n for i, n in enumerate(names) if i not in bad]
            self.log("macro round", round_no, "dropped", len(bad), "left", len(names))
        else:
            raise RuntimeError("macro evaluation did not converge")
        count = 0
        for c in self.cl.children(self.lib.clang_getTranslationUnitCursor(tu)):
            if c.kind != VAR_DECL:
                continue
            name = self.cl.spelling(c)
            if not name.startswith(prefix):
                continue
            name = name[len(prefix):]
            ev = self.evaluated(c)
            if ev:
                self.add(name, [ev[0], ev[1], self.macros[name]])
                count += 1
        self.lib.clang_disposeTranslationUnit(tu)
        self.dropped["macros without a constant value"] = len(self.macros) - count
        self.log("macros with a value:", count, "of", len(self.macros))

    # ---- output ------------------------------------------------------------------------

    @staticmethod
    def sig_text(sigs):
        return " ".join("%d %s" % (i, sigs[i]) for i in sorted(sigs))

    def lines(self):
        out = {}
        for name, rec in self.records.items():
            out[name] = "\t".join([name] + rec).rstrip("\t")
        for sel, by_container in self.blocks.items():
            texts = Counter(self.sig_text(s) for s in by_container.values())
            default = sorted(texts.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
            fields = [sel, "B", default, self.block_fw[sel]]
            if len(texts) > 1:
                # Conflicting declarations: list every declaring class / <protocol>.
                fields += ["%s=%s" % (c, self.sig_text(by_container[c])) for c in sorted(by_container)]
            if sel in out:
                raise RuntimeError("selector collides with a name: " + sel)
            out[sel] = "\t".join(fields)
        keys = sorted(out, key=lambda k: k.encode("utf-8"))
        return [out[k] for k in keys]


def swift_source(lines, sdk_version, target):
    text = "\n".join(lines)
    if '"""#' in text:
        raise RuntimeError('the table contains """#')
    head = (
        "// Generated by Tooling/apigen/apigen.py from the macOS SDK %s (%s). Do not edit.\n"
        "// One record per line, sorted bytewise by name; fields are tab-separated (see APITable.swift).\n\n"
        "enum APIMetadataData {\n"
        "    static let sdk = \"%s\"\n"
        "    static let recordCount = %d\n"
        "    static let table: StaticString = #\"\"\"\n" % (sdk_version, target, sdk_version, len(lines))
    )
    return head + text + "\n\"\"\"#\n}\n"


def main():
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--target", default="arm64-apple-macos14.0")
    ap.add_argument("--sdk", default=None, help="SDK path (default: xcrun --show-sdk-path)")
    ap.add_argument("--out", default=os.path.join(root, "Sources/STalkCore/APIMetadata/APIMetadataData.swift"))
    ap.add_argument("--tsv", default=None, help="also write the plain table here")
    ap.add_argument("--stats", action="store_true")
    ap.add_argument("-v", "--verbose", action="store_true")
    a = ap.parse_args()
    sdk = a.sdk or subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
    try:
        version = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-version"], text=True).strip()
    except Exception:
        version = "unknown"
    g = Generator(a.target, sdk, a.verbose)
    g.collect()
    g.evaluate_macros()
    lines = g.lines()
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(swift_source(lines, version, a.target))
    if a.tsv:
        with open(a.tsv, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
    if a.stats:
        kinds = Counter(l.split("\t")[1] for l in lines)
        fws = Counter()
        size = Counter()
        for l in lines:
            p = l.split("\t")
            fw = p[3] if len(p) > 3 else "?"
            fws[fw] += 1
            size[fw] += len(l.encode()) + 1
        print("records: %d, bytes: %d" % (len(lines), sum(size.values())))
        print("kinds:", dict(kinds))
        for fw, n in fws.most_common():
            print("  %-24s %6d records %8d bytes" % (fw, n, size[fw]))
        print("dropped:", dict(g.dropped))
    print("wrote %s (%d records, SDK %s)" % (os.path.relpath(a.out), len(lines), version))


if __name__ == "__main__":
    main()
