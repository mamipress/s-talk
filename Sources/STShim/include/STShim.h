// STShim: the only ObjC/C target of s-talk. Compiled without ARC.
// Object pointers cross this boundary as raw `void *` and are unretained
// unless documented otherwise. Caught exceptions are returned +1 retained.
#ifndef STSHIM_H
#define STSHIM_H

#include <ffi/ffi.h>
#include <objc/runtime.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma clang assume_nonnull begin

// ---- libffi ----------------------------------------------------------------
/// Returns the libffi primitive type for an ObjC type-encoding character, or NULL.
ffi_type *_Nullable st_ffi_type(char code);
int st_ffi_prep_cif(ffi_cif *cif, unsigned nargs, ffi_type *rtype, ffi_type *_Nullable *_Nullable atypes);
int st_ffi_prep_cif_var(ffi_cif *cif, unsigned nfixed, unsigned ntotal, ffi_type *rtype, ffi_type *_Nullable *_Nullable atypes);
/// ffi_call inside @try. On an ObjC exception *exc receives it (+1), otherwise NULL.
void st_ffi_call(ffi_cif *cif, void *fn, void *_Nullable rvalue, void *_Nullable *_Nullable avalue,
                 void *_Nullable *_Nonnull exc);
size_t st_ffi_type_size(ffi_type *t);
size_t st_ffi_type_alignment(ffi_type *t);

void *st_msgSend_fn(void);
void *st_msgSendSuper_fn(void);
/// struct-return variants (x86_64 only; NULL on arm64).
void *_Nullable st_msgSend_stret_fn(void);
void *_Nullable st_msgSendSuper_stret_fn(void);
/// Whether a struct return of the given ffi type needs objc_msgSend_stret.
bool st_needs_stret(ffi_type *t);

// ---- typed fast-path sends (all inside @try) --------------------------------
void *_Nullable st_send_o(void *_Nullable r, SEL s, void *_Nullable *_Nonnull exc);
void *_Nullable st_send_o_o(void *_Nullable r, SEL s, void *_Nullable a, void *_Nullable *_Nonnull exc);
void *_Nullable st_send_o_oo(void *_Nullable r, SEL s, void *_Nullable a, void *_Nullable b, void *_Nullable *_Nonnull exc);
void *_Nullable st_send_o_q(void *_Nullable r, SEL s, long long a, void *_Nullable *_Nonnull exc);
void st_send_v(void *_Nullable r, SEL s, void *_Nullable *_Nonnull exc);
void st_send_v_o(void *_Nullable r, SEL s, void *_Nullable a, void *_Nullable *_Nonnull exc);
bool st_send_B(void *_Nullable r, SEL s, void *_Nullable *_Nonnull exc);
long long st_send_q(void *_Nullable r, SEL s, void *_Nullable *_Nonnull exc);
double st_send_d(void *_Nullable r, SEL s, void *_Nullable *_Nonnull exc);

// ---- closures ------------------------------------------------------------------
typedef void (*st_closure_fn)(ffi_cif *cif, void *ret, void *_Nullable *_Nonnull args, void *_Nullable user);
/// Allocates and prepares an ffi closure. Returns the closure handle (NULL on failure);
/// *code receives the executable entry point.
void *_Nullable st_closure_create(ffi_cif *cif, st_closure_fn fn, void *_Nullable user, void *_Nullable *_Nonnull code);
void st_closure_free(void *closure);

// ---- blocks ----------------------------------------------------------------------
/// Creates a permanent block descriptor (copy/dispose helpers + signature). The string is copied.
void *st_block_descriptor_create(const char *signature);
/// Creates a heap block whose invoke pointer is `invoke` (normally an ffi closure entry).
/// The block retains `context` (an ObjC object) and releases it on dispose. Returns +1.
void *st_block_create(void *invoke, void *descriptor, void *context);
/// The context object stored in a block made by st_block_create (unretained).
void *_Nullable st_block_get_context(void *block);
/// The ObjC type signature of any block, or NULL.
const char *_Nullable st_block_signature(void *block);
bool st_is_block(void *_Nullable obj);

// ---- runtime helpers ---------------------------------------------------------------
/// Type encoding of `sel` for `obj` (instance or class), using the method list first and
/// -methodSignatureForSelector: as fallback. The returned string is permanent. NULL if unknown.
const char *_Nullable st_method_types(void *obj, SEL sel);
bool st_responds(void *obj, SEL sel);
void *_Nullable st_dlsym(const char *name);
void *_Nullable st_dlopen(const char *path);
const char *_Nullable st_dlerror(void);
/// Function pointer for header-inline functions (NSMakeRect...) that dlsym cannot find.
void *_Nullable st_inline_function(const char *name);
uint64_t st_resident_size(void);
uint64_t st_phys_footprint(void);
void *st_autorelease_pool_push(void);
void st_autorelease_pool_pop(void *pool);
/// Raises an NSException (for tests of the exception path).
void st_raise_test_exception(const char *name, const char *reason);
/// Retain / release raw object pointers.
void *_Nullable st_retain(void *_Nullable obj);
void st_release(void *_Nullable obj);
bool st_is_main_thread(void);
/// Depth of foreign calls made by the interpreter on the main thread (atomic).
void st_foreign_enter(void);
void st_foreign_leave(void);
long st_foreign_depth(void);
/// Replaces the depth and answers the old one (the debugger runs a fresh top level while paused).
long st_foreign_exchange(long depth);
/// Count of background callbacks that could not be run (atomic); take() returns and resets it.
void st_dropped_callback(void);
long st_dropped_callbacks_take(void);

// ---- introspection without messaging (class browser / inspector) -------------------
// These never send messages, so they do not trigger +initialize. Classes are raw pointers.
/// All registered classes; free() the result.
void *_Nullable *_Nullable st_copy_class_list(unsigned *count);
const char *st_class_name(void *cls);
const char *_Nullable st_class_image(void *cls);
void *_Nullable st_class_superclass(void *cls);
/// The metaclass of a class (object_getClass, no message).
void *_Nullable st_class_metaclass(void *cls);
bool st_class_is_metaclass(void *cls);
/// Newline-separated records, tab-separated fields; free() the result.
/// methods: "selector\ttypes"; properties: "name\tattributes"; protocols: "name"; ivars: "name\ttypes\toffset".
char *st_class_methods(void *cls);
char *st_class_properties(void *cls);
char *st_class_protocols(void *cls);
char *st_class_ivars(void *cls);
/// Value of an object-typed ivar (weak ivars read correctly); unretained.
void *_Nullable st_object_ivar(void *obj, void *cls, const char *name);
/// -valueForKey: inside @try. *exc receives a caught exception (+1).
void *_Nullable st_value_for_key(void *obj, const char *key, void *_Nullable *_Nonnull exc);
/// -reason of an NSException (or description of another thrown object); unretained.
void *_Nullable st_exception_reason(void *exc);


// ---- Stage 3: Smalltalk-defined classes, interrupts ------------------------------------
/// A heap-allocated atomic flag (never freed). set/take are thread-safe; take() returns and clears it.
void *st_flag_create(void);
void st_flag_set(void *flag);
bool st_flag_take(void *flag);
bool st_flag_peek(void *flag);
/// -observationInfo of an object (non-NULL while it has KVO observers), inside @try.
void *_Nullable st_observation_info(void *obj);
/// Slot accessors used by the KVC hooks. get returns true and an unretained value if `key` is a slot.
typedef bool (*st_slot_get_fn)(void *obj, void *key, void *_Nullable *_Nonnull out);
typedef bool (*st_slot_set_fn)(void *obj, void *key, void *_Nullable value);
/// -respondsToSelector: policy: 1 yes, 0 no, -1 ask the superclass implementation.
typedef int (*st_responds_fn)(void *obj, SEL sel);
/// Installs valueForUndefinedKey: / setValue:forUndefinedKey: / respondsToSelector: on `cls` (a Smalltalk-defined
/// class whose superclass is not Smalltalk-defined). Unknown keys go to the superclass implementation.
void st_install_class_hooks(void *cls, st_slot_get_fn get, st_slot_set_fn set, st_responds_fn responds);
/// KVC setter for an instance variable: `set<Name>:` stores into the slot (nib outlets are connected through setters).
typedef bool (*st_setter_fn)(void *obj, const char *selectorName, void *_Nullable value);
void st_add_slot_setter(void *cls, SEL sel, st_setter_fn fn);
/// The IMP used by st_add_slot_setter (to recognise and restore it).
void *st_slot_setter_imp(void);
/// Address of an objc_super-compatible buffer is built by the caller; this is the size of objc_super.
size_t st_objc_super_size(void);

#pragma clang assume_nonnull end

#ifdef __cplusplus
}
#endif
#endif
