"""Minimal ctypes binding to libclang (only what apigen.py needs; no pip packages)."""
import ctypes as C
import subprocess, os


class CXString(C.Structure):
    _fields_ = [("data", C.c_void_p), ("flags", C.c_uint)]


class CXCursor(C.Structure):
    _fields_ = [("kind", C.c_int), ("xdata", C.c_int), ("data", C.c_void_p * 3)]


class CXType(C.Structure):
    _fields_ = [("kind", C.c_int), ("data", C.c_void_p * 2)]


class CXSourceLocation(C.Structure):
    _fields_ = [("ptr_data", C.c_void_p * 2), ("int_data", C.c_uint)]


class CXSourceRange(C.Structure):
    _fields_ = [("ptr_data", C.c_void_p * 2), ("begin", C.c_uint), ("end", C.c_uint)]


class CXUnsavedFile(C.Structure):
    _fields_ = [("Filename", C.c_char_p), ("Contents", C.c_char_p), ("Length", C.c_ulong)]


VISITOR = C.CFUNCTYPE(C.c_int, CXCursor, CXCursor, C.c_void_p)

# CXCursorKind
ENUM_DECL, FUNCTION_DECL, VAR_DECL, PARM_DECL = 5, 8, 9, 10
ENUM_CONSTANT_DECL = 7
OBJC_INTERFACE_DECL, OBJC_CATEGORY_DECL, OBJC_PROTOCOL_DECL = 11, 12, 13
OBJC_PROPERTY_DECL, OBJC_INSTANCE_METHOD_DECL, OBJC_CLASS_METHOD_DECL = 14, 16, 17
OBJC_CLASS_REF = 42
MACRO_DEFINITION = 501
# CXTypeKind
TYPE_BLOCK_POINTER, TYPE_FUNCTION_PROTO = 102, 111
UNSIGNED_KINDS = {3, 4, 5, 6, 7, 8, 9, 10, 11, 12}  # Bool, Char_U, UChar, Char16, Char32, UShort, UInt, ULong, ULongLong, UInt128
# CXEvalResultKind
EVAL_INT, EVAL_FLOAT, EVAL_OBJC_STR, EVAL_STR, EVAL_CFSTR = 1, 2, 3, 4, 5
# CXAvailabilityKind
AVAILABLE, DEPRECATED, NOT_AVAILABLE = 0, 1, 2
# visitor results
BREAK, CONTINUE, RECURSE = 0, 1, 2
# translation unit options
TU_DETAILED_PREPROCESSING, TU_SKIP_FUNCTION_BODIES = 0x01, 0x40
# storage classes
SC_EXTERN, SC_STATIC = 2, 3


def find_libclang():
    env = os.environ.get("LIBCLANG")
    if env:
        return env
    clang = subprocess.check_output(["xcrun", "--find", "clang"], text=True).strip()
    return os.path.join(os.path.dirname(os.path.dirname(clang)), "lib", "libclang.dylib")


def load():
    lib = C.CDLL(find_libclang())

    def f(name, res, *args):
        fn = getattr(lib, name)
        fn.restype = res
        fn.argtypes = list(args)
        return fn

    f("clang_createIndex", C.c_void_p, C.c_int, C.c_int)
    f("clang_parseTranslationUnit", C.c_void_p, C.c_void_p, C.c_char_p, C.POINTER(C.c_char_p), C.c_int,
      C.POINTER(CXUnsavedFile), C.c_uint, C.c_uint)
    f("clang_disposeTranslationUnit", None, C.c_void_p)
    f("clang_getTranslationUnitCursor", CXCursor, C.c_void_p)
    f("clang_visitChildren", C.c_uint, CXCursor, VISITOR, C.c_void_p)
    f("clang_getCursorSpelling", CXString, CXCursor)
    f("clang_getCString", C.c_char_p, CXString)
    f("clang_disposeString", None, CXString)
    f("clang_getCursorType", CXType, CXCursor)
    f("clang_getCanonicalType", CXType, CXType)
    f("clang_getPointeeType", CXType, CXType)
    f("clang_getResultType", CXType, CXType)
    f("clang_getNumArgTypes", C.c_int, CXType)
    f("clang_getArgType", CXType, CXType, C.c_uint)
    f("clang_isFunctionTypeVariadic", C.c_uint, CXType)
    f("clang_Type_getObjCEncoding", CXString, CXType)
    f("clang_getTypeSpelling", CXString, CXType)
    f("clang_getCursorLocation", CXSourceLocation, CXCursor)
    f("clang_getFileLocation", None, CXSourceLocation, C.POINTER(C.c_void_p), C.POINTER(C.c_uint),
      C.POINTER(C.c_uint), C.POINTER(C.c_uint))
    f("clang_getFileName", CXString, C.c_void_p)
    f("clang_getEnumConstantDeclValue", C.c_longlong, CXCursor)
    f("clang_getEnumConstantDeclUnsignedValue", C.c_ulonglong, CXCursor)
    f("clang_getEnumDeclIntegerType", CXType, CXCursor)
    f("clang_Cursor_Evaluate", C.c_void_p, CXCursor)
    f("clang_EvalResult_getKind", C.c_int, C.c_void_p)
    f("clang_EvalResult_getAsLongLong", C.c_longlong, C.c_void_p)
    f("clang_EvalResult_isUnsignedInt", C.c_uint, C.c_void_p)
    f("clang_EvalResult_getAsUnsigned", C.c_ulonglong, C.c_void_p)
    f("clang_EvalResult_getAsDouble", C.c_double, C.c_void_p)
    f("clang_EvalResult_getAsStr", C.c_char_p, C.c_void_p)
    f("clang_EvalResult_dispose", None, C.c_void_p)
    f("clang_Cursor_isMacroFunctionLike", C.c_uint, CXCursor)
    f("clang_Cursor_isMacroBuiltin", C.c_uint, CXCursor)
    f("clang_Cursor_isFunctionInlined", C.c_uint, CXCursor)
    f("clang_Cursor_isVariadic", C.c_uint, CXCursor)
    f("clang_Cursor_getStorageClass", C.c_int, CXCursor)
    f("clang_getCursorAvailability", C.c_int, CXCursor)
    f("clang_Cursor_getObjCPropertyAttributes", C.c_uint, CXCursor, C.c_uint)
    f("clang_Cursor_getObjCPropertySetterName", CXString, CXCursor)
    f("clang_Cursor_getNumArguments", C.c_int, CXCursor)
    f("clang_Cursor_getArgument", CXCursor, CXCursor, C.c_uint)
    f("clang_getCursorExtent", CXSourceRange, CXCursor)
    f("clang_tokenize", None, C.c_void_p, CXSourceRange, C.POINTER(C.c_void_p), C.POINTER(C.c_uint))
    f("clang_disposeTokens", None, C.c_void_p, C.c_void_p, C.c_uint)
    f("clang_getNumDiagnostics", C.c_uint, C.c_void_p)
    f("clang_getDiagnostic", C.c_void_p, C.c_void_p, C.c_uint)
    f("clang_getDiagnosticSeverity", C.c_int, C.c_void_p)
    f("clang_getDiagnosticLocation", CXSourceLocation, C.c_void_p)
    f("clang_getDiagnosticSpelling", CXString, C.c_void_p)
    f("clang_disposeDiagnostic", None, C.c_void_p)
    return lib


class Clang:
    def __init__(self):
        self.lib = load()
        self.index = self.lib.clang_createIndex(0, 0)

    def s(self, cx):
        """CXString -> str (disposes it)."""
        raw = self.lib.clang_getCString(cx)
        out = raw.decode("utf-8", "replace") if raw else ""
        self.lib.clang_disposeString(cx)
        return out

    def parse(self, path, args, options, contents=None):
        argv = (C.c_char_p * len(args))(*[a.encode() for a in args])
        unsaved, n = None, 0
        if contents is not None:
            data = contents.encode()
            unsaved = (CXUnsavedFile * 1)(CXUnsavedFile(path.encode(), data, len(data)))
            n = 1
        tu = self.lib.clang_parseTranslationUnit(self.index, path.encode(), argv, len(args), unsaved, n, options)
        if not tu:
            raise RuntimeError("libclang could not parse " + path)
        return tu

    def children(self, cursor):
        out = []

        def visit(c, parent, data):
            # Copy: the struct passed to the callback is only valid during the call.
            k = CXCursor()
            C.memmove(C.byref(k), C.byref(c), C.sizeof(CXCursor))
            out.append(k)
            return CONTINUE

        self.lib.clang_visitChildren(cursor, VISITOR(visit), None)
        return out

    def spelling(self, cursor):
        return self.s(self.lib.clang_getCursorSpelling(cursor))

    def location(self, loc):
        f, line = C.c_void_p(), C.c_uint()
        self.lib.clang_getFileLocation(loc, C.byref(f), C.byref(line), None, None)
        return (self.s(self.lib.clang_getFileName(f)) if f else "", line.value)

    def file_of(self, cursor):
        return self.location(self.lib.clang_getCursorLocation(cursor))[0]

    def encoding(self, t):
        return self.s(self.lib.clang_Type_getObjCEncoding(t))

    def errors(self, tu):
        """[(file, line, message)] of error diagnostics."""
        out = []
        for i in range(self.lib.clang_getNumDiagnostics(tu)):
            d = self.lib.clang_getDiagnostic(tu, i)
            if self.lib.clang_getDiagnosticSeverity(d) >= 3:
                f, line = self.location(self.lib.clang_getDiagnosticLocation(d))
                out.append((f, line, self.s(self.lib.clang_getDiagnosticSpelling(d))))
            self.lib.clang_disposeDiagnostic(d)
        return out

    def token_count(self, tu, cursor):
        toks, n = C.c_void_p(), C.c_uint()
        self.lib.clang_tokenize(tu, self.lib.clang_getCursorExtent(cursor), C.byref(toks), C.byref(n))
        if toks:
            self.lib.clang_disposeTokens(tu, toks, n)
        return n.value
