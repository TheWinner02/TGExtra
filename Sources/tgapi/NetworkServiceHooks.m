#import <Foundation/Foundation.h>
#import "Tweak.h"
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>
#import <stdbool.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#endif

bool TGExtraFECanUseOpaqueSwiftABI(void) {
#if __has_feature(ptrauth_calls)
    // Do not reinterpret a witness belonging to a different protocol with a
    // different arm64e declaration discriminator. Legacy clients keep their
    // original exported Swift APIs; this adapter targets the arm64 13.2 IPA.
    return false;
#else
    return true;
#endif
}

// NetworkEngineRequest.completed takes an indirect Result in the first
// argument and the request in Swift's self/context register. Call the exported
// native method, which invokes its own typed callback and telemetry. A Swift
// closure with a different nominal Result type must not impersonate that ABI.
typedef void __attribute__((swiftcall)) (*TGExtraFENetworkCompletion)(
    const void *result, void * __attribute__((swift_context)) request);

int TGExtraFECompleteNetworkRequest(const void *request, const void *result) {
    static TGExtraFENetworkCompletion completion;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        completion = (TGExtraFENetworkCompletion)dlsym(RTLD_DEFAULT,
            "$s12TelegramCore20NetworkEngineRequestC9completedyys6ResultOyAA0cD8ResponseVAA0cdE7FailureVGF");
    });
    if (!completion || !request || !result) return 0;
    completion(result, (void *)request);
    return 1;
}

// The context of a native thick Swift function follows Swift ARC. It need
// not be a valid Objective-C receiver, so never cast it to id.
extern void *swift_retain(void *context);
extern void swift_release(void *context);

void TGExtraFERetainSwiftParserContext(const void *context) {
    if (context) (void)swift_retain((void *)context);
}

void TGExtraFEReleaseSwiftParserContext(const void *context) {
    if (context) swift_release((void *)context);
}

typedef void __attribute__((swiftcall)) (*TGExtraFENetworkParser)(
    void * __attribute__((swift_indirect_result)) result,
    uintptr_t dataLow, uintptr_t dataHigh,
    void * __attribute__((swift_context)) context);

int TGExtraFEParseNetworkResponse(const void *parser, const void *data, void *result) {
    if (!parser || !data || !result || sizeof(uintptr_t) != 8) return 0;
    // The native LLVM signature returns Any? indirectly and passes Data as
    // two direct words. Keep the opaque context in Swift's context register.
    const void *words[2];
    uintptr_t dataWords[2];
    memcpy(words, parser, sizeof(words));
    memcpy(dataWords, data, sizeof(dataWords));
    if (!words[0]) return 0;
    ((TGExtraFENetworkParser)words[0])(result, dataWords[0], dataWords[1], (void *)words[1]);
    return 1;
}

extern void TGExtraFEApplyNetworkResponseFilter(const void *context, const void *data, void *result);

static void __attribute__((swiftcall)) TGExtraFEFilteredNetworkParser(
    void * __attribute__((swift_indirect_result)) result,
    uintptr_t dataLow, uintptr_t dataHigh,
    void * __attribute__((swift_context)) context) {
    uintptr_t data[2] = {dataLow, dataHigh};
    TGExtraFEApplyNetworkResponseFilter(context, data, result);
}

const void *TGExtraFENetworkParserThunk(void) {
    return (const void *)TGExtraFEFilteredNetworkParser;
}

// A non-generic class-bound Swift protocol with exactly one method has a
// conformance pointer and one method in its witness table. Validate the native
// descriptor before touching any table. Generic/resilient conformances are
// deliberately rejected rather than guessing their storage.
int TGExtraFEHookNetworkServices(const void *replacement,
                              void (*registered)(const void *, const void *)) {
    const uint8_t *protocol = dlsym(RTLD_DEFAULT, "$s12TelegramCore27NetworkEngineRequestServiceMp");
    if (!protocol || !replacement || !registered) return 0;
    uint32_t signatureCount = 0, requirementCount = 0;
    memcpy(&signatureCount, protocol + 12, 4);
    memcpy(&requirementCount, protocol + 16, 4);
    if (signatureCount != 1 || requirementCount != 1) return 0;
    uint32_t requirementFlags = 0;
    memcpy(&requirementFlags, protocol + 24 + 12 * signatureCount, 4);
    if ((requirementFlags & 0xf) != 1 || !(requirementFlags & 0x10)) return 0;
    int patched = 0;
    for (uint32_t image = 0; image < _dyld_image_count(); image++) {
        const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(image);
        if (!header || header->magic != MH_MAGIC_64) continue;
        unsigned long size = 0;
        const uint8_t *records = getsectiondata(header, "__TEXT", "__swift5_proto", &size);
        if (!records) continue;
        // getsectiondata returns the loaded address, including the image slide.
        for (unsigned long offset = 0; offset + 4 <= size; offset += 4) {
            const uint8_t *entry = records + offset;
            int32_t relative = 0;
            memcpy(&relative, entry, 4);
            if (!relative) continue;
            const uint8_t *conformance = entry + relative;
            int32_t protocolRef = 0, witnessRef = 0;
            uint32_t flags = 0;
            memcpy(&protocolRef, conformance, 4);
            const void *target = conformance + (protocolRef & ~1);
            if (protocolRef & 1) memcpy(&target, target, sizeof(target));
            if (target != protocol) continue;
            memcpy(&flags, conformance + 12, 4);
            if (flags != 0) continue;
            memcpy(&witnessRef, conformance + 8, 4);
            if (!witnessRef) continue;
            void **table = (void **)(conformance + 8 + witnessRef);
            if (table[0] != conformance || !table[1]) continue;
            // This IPA's arm64 witness entries are unsigned. Do not overwrite
            // authenticated entries using an invented signing discriminator.
#if __has_feature(ptrauth_calls)
            if (table[1] != ptrauth_strip(table[1], ptrauth_key_function_pointer)) continue;
            const void *code = ptrauth_strip(replacement, ptrauth_key_function_pointer);
#else
            const void *code = replacement;
#endif
            if (table[1] == code) continue;
            void **original = malloc(2 * sizeof(void *));
            if (!original) continue;
            memcpy(original, table, 2 * sizeof(void *));
            vm_address_t page = (vm_address_t)&table[1] & ~((vm_address_t)vm_page_size - 1);
            vm_address_t region = page;
            vm_size_t regionSize = 0;
            vm_region_basic_info_data_64_t info;
            mach_msg_type_number_t infoCount = VM_REGION_BASIC_INFO_COUNT_64;
            mach_port_t object = MACH_PORT_NULL;
            kern_return_t queried = vm_region_64(mach_task_self(), &region, &regionSize,
                VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &infoCount, &object);
            if (object != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object);
            if (queried != KERN_SUCCESS || region > page) { free(original); continue; }
            if (vm_protect(mach_task_self(), page, vm_page_size, NO,
                           VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
                free(original); continue;
            }
            // Publish the original first: requests can arrive on any thread.
            registered(table, original);
            __atomic_store_n(&table[1], (void *)code, __ATOMIC_RELEASE);
            vm_protect(mach_task_self(), page, vm_page_size, NO, info.protection);
            patched++;
        }
    }
    return patched;
}
