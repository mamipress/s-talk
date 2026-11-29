// STShim.m — compiled with -fno-objc-arc (see Package.swift).
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <pthread.h>
#import <stdatomic.h>
#include "STShim.h"

#if __has_feature(objc_arc)
#error "STShim must be compiled with -fno-objc-arc"
#endif

// ---- libffi ------------------------------------------------------------------

ffi_type *st_ffi_type(char code) {
    switch (code) {
    case 'c': return &ffi_type_sint8;
    case 'C': return &ffi_type_uint8;
    case 's': return &ffi_type_sint16;
    case 'S': return &ffi_type_uint16;
    case 'i': return &ffi_type_sint32;
    case 'I': return &ffi_type_uint32;
    case 'l': return sizeof(long) == 8 ? &ffi_type_sint64 : &ffi_type_sint32;
    case 'L': return sizeof(long) == 8 ? &ffi_type_uint64 : &ffi_type_uint32;
    case 'q': return &ffi_type_sint64;
    case 'Q': return &ffi_type_uint64;
    case 'f': return &ffi_type_float;
    case 'd': return &ffi_type_double;
    case 'B': return &ffi_type_uint8;
    case 'v': return &ffi_type_void;
    case '*': case '@': case '#': case ':': case '^': case '?': return &ffi_type_pointer;
    default: return NULL;
    }
}

int st_ffi_prep_cif(ffi_cif *cif, unsigned nargs, ffi_type *rtype, ffi_type **atypes) {
    return (int)ffi_prep_cif(cif, FFI_DEFAULT_ABI, nargs, rtype, atypes);
}

int st_ffi_prep_cif_var(ffi_cif *cif, unsigned nfixed, unsigned ntotal, ffi_type *rtype, ffi_type **atypes) {
    return (int)ffi_prep_cif_var(cif, FFI_DEFAULT_ABI, nfixed, ntotal, rtype, atypes);
}

void st_ffi_call(ffi_cif *cif, void *fn, void *rvalue, void **avalue, void **exc) {
    *exc = NULL;
    @try {
        ffi_call(cif, FFI_FN(fn), rvalue, avalue);
    } @catch (id e) {
        *exc = [e retain];
    }
}

size_t st_ffi_type_size(ffi_type *t) { return t->size; }
size_t st_ffi_type_alignment(ffi_type *t) { return t->alignment; }

void *st_msgSend_fn(void) { return (void *)objc_msgSend; }
void *st_msgSendSuper_fn(void) { return (void *)objc_msgSendSuper; }
#if defined(__x86_64__)
void *st_msgSend_stret_fn(void) { return (void *)objc_msgSend_stret; }
void *st_msgSendSuper_stret_fn(void) { return (void *)objc_msgSendSuper_stret; }
bool st_needs_stret(ffi_type *t) { return t->type == FFI_TYPE_STRUCT && t->size > 16; }
#else
void *st_msgSend_stret_fn(void) { return NULL; }
void *st_msgSendSuper_stret_fn(void) { return NULL; }
bool st_needs_stret(ffi_type *t) { (void)t; return false; }
#endif

// ---- typed fast-path sends ----------------------------------------------------------

#define ST_TRY(expr, zero) *exc = NULL; @try { return (expr); } @catch (id e) { *exc = [e retain]; return zero; }

void *st_send_o(void *r, SEL s, void **exc) {
    ST_TRY(((void *(*)(void *, SEL))objc_msgSend)(r, s), NULL)
}
void *st_send_o_o(void *r, SEL s, void *a, void **exc) {
    ST_TRY(((void *(*)(void *, SEL, void *))objc_msgSend)(r, s, a), NULL)
}
void *st_send_o_oo(void *r, SEL s, void *a, void *b, void **exc) {
    ST_TRY(((void *(*)(void *, SEL, void *, void *))objc_msgSend)(r, s, a, b), NULL)
}
void *st_send_o_q(void *r, SEL s, long long a, void **exc) {
    ST_TRY(((void *(*)(void *, SEL, long long))objc_msgSend)(r, s, a), NULL)
}
void st_send_v(void *r, SEL s, void **exc) {
    *exc = NULL;
    @try { ((void (*)(void *, SEL))objc_msgSend)(r, s); } @catch (id e) { *exc = [e retain]; }
}
void st_send_v_o(void *r, SEL s, void *a, void **exc) {
    *exc = NULL;
    @try { ((void (*)(void *, SEL, void *))objc_msgSend)(r, s, a); } @catch (id e) { *exc = [e retain]; }
}
bool st_send_B(void *r, SEL s, void **exc) {
    ST_TRY((bool)((BOOL (*)(void *, SEL))objc_msgSend)(r, s), false)
}
long long st_send_q(void *r, SEL s, void **exc) {
    ST_TRY(((long long (*)(void *, SEL))objc_msgSend)(r, s), 0)
}
double st_send_d(void *r, SEL s, void **exc) {
    ST_TRY(((double (*)(void *, SEL))objc_msgSend)(r, s), 0.0)
}

// ---- closures ------------------------------------------------------------------------

void *st_closure_create(ffi_cif *cif, st_closure_fn fn, void *user, void **code) {
    void *entry = NULL;
    ffi_closure *closure = ffi_closure_alloc(sizeof(ffi_closure), &entry);
    if (!closure) { *code = NULL; return NULL; }
    if (ffi_prep_closure_loc(closure, cif, fn, user, entry) != FFI_OK) {
        ffi_closure_free(closure);
        *code = NULL;
        return NULL;
    }
    *code = entry;
    return closure;
}

void st_closure_free(void *closure) { ffi_closure_free(closure); }

// ---- blocks ----------------------------------------------------------------------------

enum {
    ST_BLOCK_HAS_COPY_DISPOSE = (1 << 25),
    ST_BLOCK_HAS_SIGNATURE = (1 << 30),
};

struct STBlockDescriptor {
    unsigned long reserved;
    unsigned long size;
    void (*copy)(void *dst, const void *src);
    void (*dispose)(const void *);
    const char *signature;
};

struct STBlockLiteral {
    void *isa;
    int flags;
    int reserved;
    void *invoke;
    struct STBlockDescriptor *descriptor;
    void *context; // retained ObjC object
};

extern void *_NSConcreteStackBlock[32];
extern void *_Block_copy(const void *);

static void st_block_copy_helper(void *dst, const void *src) {
    (void)src;
    // _Block_copy has already memmoved the literal; take our own reference.
    [(id)((struct STBlockLiteral *)dst)->context retain];
}

static void st_block_dispose_helper(const void *blk) {
    [(id)((struct STBlockLiteral *)blk)->context release];
}

void *st_block_descriptor_create(const char *signature) {
    struct STBlockDescriptor *d = calloc(1, sizeof(struct STBlockDescriptor));
    d->reserved = 0;
    d->size = sizeof(struct STBlockLiteral);
    d->copy = st_block_copy_helper;
    d->dispose = st_block_dispose_helper;
    d->signature = strdup(signature);
    return d;
}

void *st_block_create(void *invoke, void *descriptor, void *context) {
    struct STBlockLiteral lit;
    lit.isa = _NSConcreteStackBlock;
    lit.flags = ST_BLOCK_HAS_COPY_DISPOSE | ST_BLOCK_HAS_SIGNATURE;
    lit.reserved = 0;
    lit.invoke = invoke;
    lit.descriptor = descriptor;
    lit.context = context;
    return _Block_copy(&lit); // copy helper retains context
}

void *st_block_get_context(void *block) {
    return ((struct STBlockLiteral *)block)->context;
}

const char *st_block_signature(void *block) {
    struct STBlockLiteral *b = block;
    if (!(b->flags & ST_BLOCK_HAS_SIGNATURE)) return NULL;
    uint8_t *d = (uint8_t *)b->descriptor;
    d += 2 * sizeof(unsigned long);
    if (b->flags & ST_BLOCK_HAS_COPY_DISPOSE) d += 2 * sizeof(void *);
    return *(const char **)d;
}

bool st_is_block(void *obj) {
    if (!obj) return false;
    static Class blockClass = Nil;
    if (!blockClass) blockClass = objc_getClass("NSBlock");
    Class c = object_getClass((id)obj);
    while (c) { if (c == blockClass) return true; c = class_getSuperclass(c); }
    return false;
}

// ---- runtime helpers ----------------------------------------------------------------

const char *st_method_types(void *obj, SEL sel) {
    Class cls = object_getClass((id)obj);
    Method m = class_getInstanceMethod(cls, sel);
    if (m) {
        const char *t = method_getTypeEncoding(m);
        if (t) return t;
    }
    const char *result = NULL;
    @try {
        NSMethodSignature *sig = [(id)obj methodSignatureForSelector:sel];
        if (sig) {
            NSMutableString *s = [NSMutableString stringWithUTF8String:[sig methodReturnType]];
            for (NSUInteger i = 0; i < [sig numberOfArguments]; i++)
                [s appendFormat:@"%s", [sig getArgumentTypeAtIndex:i]];
            result = strdup([s UTF8String]);
        }
    } @catch (id e) {
        result = NULL;
    }
    return result;
}

bool st_responds(void *obj, SEL sel) {
    @try {
        return [(id)obj respondsToSelector:sel];
    } @catch (id e) {
        return false;
    }
}

void *st_dlsym(const char *name) { return dlsym(RTLD_DEFAULT, name); }
void *st_dlopen(const char *path) { return dlopen(path, RTLD_NOW | RTLD_GLOBAL); }
const char *st_dlerror(void) { return dlerror(); }

// Header-inline geometry helpers are not exported symbols; wrap them.
static NSRect w_NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return NSMakeRect(x, y, w, h); }
static NSPoint w_NSMakePoint(CGFloat x, CGFloat y) { return NSMakePoint(x, y); }
static NSSize w_NSMakeSize(CGFloat w, CGFloat h) { return NSMakeSize(w, h); }
static NSRange w_NSMakeRange(NSUInteger l, NSUInteger n) { return NSMakeRange(l, n); }
static NSUInteger w_NSMaxRange(NSRange r) { return NSMaxRange(r); }
static BOOL w_NSLocationInRange(NSUInteger l, NSRange r) { return NSLocationInRange(l, r); }
static BOOL w_NSEqualRanges(NSRange a, NSRange b) { return NSEqualRanges(a, b); }
static CGFloat w_NSMinX(NSRect r) { return NSMinX(r); }
static CGFloat w_NSMidX(NSRect r) { return NSMidX(r); }
static CGFloat w_NSMaxX(NSRect r) { return NSMaxX(r); }
static CGFloat w_NSMinY(NSRect r) { return NSMinY(r); }
static CGFloat w_NSMidY(NSRect r) { return NSMidY(r); }
static CGFloat w_NSMaxY(NSRect r) { return NSMaxY(r); }
static CGFloat w_NSWidth(NSRect r) { return NSWidth(r); }
static CGFloat w_NSHeight(NSRect r) { return NSHeight(r); }
static CGRect w_CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return CGRectMake(x, y, w, h); }
static CGPoint w_CGPointMake(CGFloat x, CGFloat y) { return CGPointMake(x, y); }
static CGSize w_CGSizeMake(CGFloat w, CGFloat h) { return CGSizeMake(w, h); }
static NSEdgeInsets w_NSEdgeInsetsMake(CGFloat t, CGFloat l, CGFloat b, CGFloat r) { return NSEdgeInsetsMake(t, l, b, r); }
static dispatch_queue_t w_dispatch_get_main_queue(void) { return dispatch_get_main_queue(); }

void *st_inline_function(const char *name) {
    static const struct { const char *name; void *fn; } table[] = {
        {"NSMakeRect", (void *)w_NSMakeRect}, {"NSMakePoint", (void *)w_NSMakePoint},
        {"NSMakeSize", (void *)w_NSMakeSize}, {"NSMakeRange", (void *)w_NSMakeRange},
        {"NSMaxRange", (void *)w_NSMaxRange}, {"NSLocationInRange", (void *)w_NSLocationInRange},
        {"NSEqualRanges", (void *)w_NSEqualRanges},
        {"NSMinX", (void *)w_NSMinX}, {"NSMidX", (void *)w_NSMidX}, {"NSMaxX", (void *)w_NSMaxX},
        {"NSMinY", (void *)w_NSMinY}, {"NSMidY", (void *)w_NSMidY}, {"NSMaxY", (void *)w_NSMaxY},
        {"NSWidth", (void *)w_NSWidth}, {"NSHeight", (void *)w_NSHeight},
        {"CGRectMake", (void *)w_CGRectMake}, {"CGPointMake", (void *)w_CGPointMake},
        {"CGSizeMake", (void *)w_CGSizeMake}, {"NSEdgeInsetsMake", (void *)w_NSEdgeInsetsMake},
        {"dispatch_get_main_queue", (void *)w_dispatch_get_main_queue},
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++)
        if (strcmp(table[i].name, name) == 0) return table[i].fn;
    return NULL;
}

uint64_t st_resident_size(void) {
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.resident_size;
}

uint64_t st_phys_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.phys_footprint;
}

extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);

void *st_autorelease_pool_push(void) { return objc_autoreleasePoolPush(); }
void st_autorelease_pool_pop(void *pool) { objc_autoreleasePoolPop(pool); }

void st_raise_test_exception(const char *name, const char *reason) {
    [NSException raise:[NSString stringWithUTF8String:name] format:@"%s", reason];
}

void *st_retain(void *obj) { return obj ? (void *)[(id)obj retain] : NULL; }
void st_release(void *obj) { if (obj) [(id)obj release]; }
bool st_is_main_thread(void) { return pthread_main_np() != 0; }

static _Atomic long st_foreign = 0;
void st_foreign_enter(void) { st_foreign++; }
void st_foreign_leave(void) { st_foreign--; }
long st_foreign_depth(void) { return st_foreign; }
long st_foreign_exchange(long depth) { return atomic_exchange(&st_foreign, depth); }

static _Atomic long st_dropped = 0;
void st_dropped_callback(void) { st_dropped++; }
long st_dropped_callbacks_take(void) { return atomic_exchange(&st_dropped, 0); }

// ---- introspection without messaging ------------------------------------------------

void **st_copy_class_list(unsigned *count) {
    return (void **)objc_copyClassList(count);
}
const char *st_class_name(void *cls) { return class_getName((Class)cls); }
const char *st_class_image(void *cls) { return class_getImageName((Class)cls); }
void *st_class_superclass(void *cls) { return (void *)class_getSuperclass((Class)cls); }
void *st_class_metaclass(void *cls) { return (void *)object_getClass((id)cls); }
bool st_class_is_metaclass(void *cls) { return class_isMetaClass((Class)cls); }

static char *st_finish(NSMutableData *d) {
    char zero = 0;
    [d appendBytes:&zero length:1];
    char *out = malloc([d length]);
    memcpy(out, [d bytes], [d length]);
    return out;
}
static void st_append(NSMutableData *d, const char *s) { if (s) [d appendBytes:s length:strlen(s)]; }

char *st_class_methods(void *cls) {
    NSMutableData *d = [NSMutableData data];
    unsigned n = 0;
    Method *list = class_copyMethodList((Class)cls, &n);
    for (unsigned i = 0; i < n; i++) {
        st_append(d, sel_getName(method_getName(list[i])));
        st_append(d, "\t");
        st_append(d, method_getTypeEncoding(list[i]));
        st_append(d, "\n");
    }
    free(list);
    return st_finish(d);
}

char *st_class_properties(void *cls) {
    NSMutableData *d = [NSMutableData data];
    unsigned n = 0;
    objc_property_t *list = class_copyPropertyList((Class)cls, &n);
    for (unsigned i = 0; i < n; i++) {
        st_append(d, property_getName(list[i]));
        st_append(d, "\t");
        st_append(d, property_getAttributes(list[i]));
        st_append(d, "\n");
    }
    free(list);
    return st_finish(d);
}

char *st_class_protocols(void *cls) {
    NSMutableData *d = [NSMutableData data];
    unsigned n = 0;
    Protocol * __unsafe_unretained *list = class_copyProtocolList((Class)cls, &n);
    for (unsigned i = 0; i < n; i++) {
        st_append(d, protocol_getName(list[i]));
        st_append(d, "\n");
    }
    free(list);
    return st_finish(d);
}

char *st_class_ivars(void *cls) {
    NSMutableData *d = [NSMutableData data];
    unsigned n = 0;
    Ivar *list = class_copyIvarList((Class)cls, &n);
    for (unsigned i = 0; i < n; i++) {
        char buf[32];
        st_append(d, ivar_getName(list[i]) ?: "?");
        st_append(d, "\t");
        st_append(d, ivar_getTypeEncoding(list[i]) ?: "");
        snprintf(buf, sizeof buf, "\t%ld\n", (long)ivar_getOffset(list[i]));
        st_append(d, buf);
    }
    free(list);
    return st_finish(d);
}

void *st_object_ivar(void *obj, void *cls, const char *name) {
    Ivar iv = class_getInstanceVariable((Class)cls, name);
    if (!iv) return NULL;
    return (void *)object_getIvar((id)obj, iv);
}

void *st_value_for_key(void *obj, const char *key, void **exc) {
    *exc = NULL;
    @try {
        return (void *)[(id)obj valueForKey:[NSString stringWithUTF8String:key]];
    } @catch (id e) {
        *exc = [e retain];
        return NULL;
    }
}

void *st_exception_reason(void *exc) {
    @try {
        if ([(id)exc isKindOfClass:[NSException class]]) return (void *)[(NSException *)exc reason];
        return (void *)[(id)exc description];
    } @catch (id e) {
        return NULL;
    }
}

// ---- Stage 3 ------------------------------------------------------------------------------

void *st_flag_create(void) { _Atomic long *p = calloc(1, sizeof(_Atomic long)); return (void *)p; }
void st_flag_set(void *flag) { atomic_store((_Atomic long *)flag, 1); }
bool st_flag_take(void *flag) { return atomic_exchange((_Atomic long *)flag, 0) != 0; }
bool st_flag_peek(void *flag) { return atomic_load((_Atomic long *)flag) != 0; }

void *st_observation_info(void *obj) {
    @try { return [(id)obj observationInfo]; } @catch (id e) { return NULL; }
}

static st_slot_get_fn st_slot_get = NULL;
static st_slot_set_fn st_slot_set = NULL;
static st_responds_fn st_responds_policy = NULL;

// The class that installed `imp` for `sel` (the Smalltalk root class), found from the object's class upwards.
static Class st_hook_owner(id obj, SEL sel, IMP imp) {
    Class c = object_getClass(obj);
    while (c) {
        Class sup = class_getSuperclass(c);
        if (!sup || class_getMethodImplementation(sup, sel) != imp) return c;
        c = sup;
    }
    return object_getClass(obj);
}

static id st_hook_valueForUndefinedKey(id self, SEL _cmd, NSString *key);
static void st_hook_setValueForUndefinedKey(id self, SEL _cmd, id value, NSString *key);
static BOOL st_hook_respondsToSelector(id self, SEL _cmd, SEL sel);

static id st_hook_valueForUndefinedKey(id self, SEL _cmd, NSString *key) {
    void *out = NULL;
    if (st_slot_get && st_slot_get(self, key, &out)) return (id)out;
    Class owner = st_hook_owner(self, _cmd, (IMP)st_hook_valueForUndefinedKey);
    struct objc_super s = { self, class_getSuperclass(owner) };
    return ((id (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&s, _cmd, key);
}

static void st_hook_setValueForUndefinedKey(id self, SEL _cmd, id value, NSString *key) {
    if (st_slot_set && st_slot_set(self, key, value)) return;
    Class owner = st_hook_owner(self, _cmd, (IMP)st_hook_setValueForUndefinedKey);
    struct objc_super s = { self, class_getSuperclass(owner) };
    ((void (*)(struct objc_super *, SEL, id, id))objc_msgSendSuper)(&s, _cmd, value, key);
}

static BOOL st_hook_respondsToSelector(id self, SEL _cmd, SEL sel) {
    int r = st_responds_policy ? st_responds_policy(self, sel) : -1;
    if (r >= 0) return r != 0;
    Class owner = st_hook_owner(self, _cmd, (IMP)st_hook_respondsToSelector);
    struct objc_super s = { self, class_getSuperclass(owner) };
    return ((BOOL (*)(struct objc_super *, SEL, SEL))objc_msgSendSuper)(&s, _cmd, sel);
}

void st_install_class_hooks(void *cls, st_slot_get_fn get, st_slot_set_fn set, st_responds_fn responds) {
    st_slot_get = get; st_slot_set = set; st_responds_policy = responds;
    Class c = (Class)cls;
    class_addMethod(c, @selector(valueForUndefinedKey:), (IMP)st_hook_valueForUndefinedKey, "@@:@");
    class_addMethod(c, @selector(setValue:forUndefinedKey:), (IMP)st_hook_setValueForUndefinedKey, "v@:@@");
    class_addMethod(c, @selector(respondsToSelector:), (IMP)st_hook_respondsToSelector, "B@::");
}

size_t st_objc_super_size(void) { return sizeof(struct objc_super); }

static st_setter_fn st_setter = NULL;

static void st_slot_setter(id self, SEL _cmd, id value) {
    const char *name = sel_getName(_cmd);
    if (st_setter && st_setter(self, name, value)) return;
    // Not a slot (any more): behave like KVC for an unknown key.
    size_t n = strlen(name);
    NSString *key = n > 4 ? [[NSString alloc] initWithBytes:name + 3 length:n - 4 encoding:NSUTF8StringEncoding] : @"";
    if (key.length > 0) key = [[[key substringToIndex:1] lowercaseString] stringByAppendingString:[key substringFromIndex:1]];
    [self setValue:value forUndefinedKey:key];
}

void st_add_slot_setter(void *cls, SEL sel, st_setter_fn fn) {
    st_setter = fn;
    if (!class_addMethod((Class)cls, sel, (IMP)st_slot_setter, "v@:@")) class_replaceMethod((Class)cls, sel, (IMP)st_slot_setter, "v@:@");
}

void *st_slot_setter_imp(void) { return (void *)st_slot_setter; }

// ---- test support: an object whose property getter raises (inspector selftest) ---------

@interface STThrowingPropertyTestObject : NSObject
@property (readonly) NSString *boom;
@property (readonly) NSInteger fine;
@property (readonly) NSString *label;
@end

@implementation STThrowingPropertyTestObject
- (NSString *)boom {
    [NSException raise:NSInternalInconsistencyException format:@"getter boom always raises"];
    return nil;
}
- (NSInteger)fine { return 42; }
- (NSString *)label { return @"still readable"; }
@end
