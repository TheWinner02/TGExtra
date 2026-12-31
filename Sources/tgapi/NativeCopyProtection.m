#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <stdint.h>
#import <stdbool.h>
#import <string.h>
#import "../tgapiC/include/Tweak.h"

static int installedProtectionHooks;

int TGExtraFEUsesNativeCopyProtection(void) {
    return __atomic_load_n(&installedProtectionHooks, __ATOMIC_ACQUIRE) == 3;
}

// The native adapter is intentionally unavailable for authenticated calls.
// Exclude its private implementation as well as its installation on arm64e.
#if !__has_feature(ptrauth_calls)
// Match the native Swift lowering, including the dedicated context register
// for class-bound self. EnginePeer is a direct single-word tagged enum. No
// Postbox fields, database records or serialized TL objects are mutated here.
typedef bool __attribute__((swiftcall)) (*MessageProtection)(
    void * __attribute__((swift_context)) message);
typedef bool __attribute__((swiftcall)) (*PeerProtection)(
    const void *metadata, const void *witnesses,
    void * __attribute__((swift_context)) peer);
typedef bool __attribute__((swiftcall)) (*EnginePeerProtection)(uintptr_t peer);

static void *originalMessage;
static void *originalPeer;
static void *originalEnginePeer;

static BOOL TGExtraFEAllowProtectedContent(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"disableForwardRestriction"];
}

static bool __attribute__((swiftcall)) TGExtraFEMessageProtection(
    void * __attribute__((swift_context)) message) {
    if (TGExtraFEAllowProtectedContent()) return false;
    return ((MessageProtection)originalMessage)(message);
}

static bool __attribute__((swiftcall)) TGExtraFEPeerProtection(
    const void *metadata, const void *witnesses,
    void * __attribute__((swift_context)) peer) {
    if (TGExtraFEAllowProtectedContent()) return false;
    return ((PeerProtection)originalPeer)(metadata, witnesses, peer);
}

static bool __attribute__((swiftcall)) TGExtraFEEnginePeerProtection(uintptr_t peer) {
    if (TGExtraFEAllowProtectedContent()) return false;
    return ((EnginePeerProtection)originalEnginePeer)(peer);
}

static int TGExtraFEInstallProtection(const char *symbol, void *replacement, void **original) {
    // Publish the original before exposing the replacement to another thread.
    void *native = dlsym(RTLD_DEFAULT, symbol);
    if (!native) return 0;
    *original = native;
    int rebound = TGExtraFERebindSymbol(symbol, replacement, original);
    if (rebound > 0) return 1;
    return TGExtraFEDynamicInterpose(native, replacement) > 0 ? 1 : 0;
}

#endif // !__has_feature(ptrauth_calls)

int TGExtraFEInstallNativeCopyProtectionHooks(void) {
#if __has_feature(ptrauth_calls)
    // Cross-language authenticated function pointers require a separate ABI
    // adapter. Keep the existing legacy hooks on those processes.
    return 0;
#else
    static dispatch_once_t once;
    static int installed;
    dispatch_once(&once, ^{
        installed += TGExtraFEInstallProtection(
            "$s7Postbox7MessageC12TelegramCoreE15isCopyProtectedSbyF",
            (void *)TGExtraFEMessageProtection, &originalMessage);
        installed += TGExtraFEInstallProtection(
            "$s7Postbox4PeerP12TelegramCoreE23isCopyProtectionEnabledSbvg",
            (void *)TGExtraFEPeerProtection, &originalPeer);
        const uint8_t *metadata = dlsym(RTLD_DEFAULT, "$s12TelegramCore10EnginePeerON");
        if (metadata) {
            uintptr_t kind = 0, size = 0, stride = 0;
            const uint8_t *witnesses = NULL;
            memcpy(&kind, metadata, sizeof(kind));
            memcpy(&witnesses, metadata - sizeof(void *), sizeof(witnesses));
            if (kind == 0x201 && witnesses) {
                memcpy(&size, witnesses + 64, sizeof(size));
                memcpy(&stride, witnesses + 72, sizeof(stride));
                if (size == sizeof(uintptr_t) && stride == sizeof(uintptr_t)) {
                    installed += TGExtraFEInstallProtection(
                        "$s12TelegramCore10EnginePeerO23isCopyProtectionEnabledSbvg",
                        (void *)TGExtraFEEnginePeerProtection, &originalEnginePeer);
                }
            }
        }
        __atomic_store_n(&installedProtectionHooks, installed, __ATOMIC_RELEASE);
        [[NSUserDefaults standardUserDefaults] setInteger:installed forKey:@"TGExtraFENativeCopyProtectionHooks"];
    });
    return installed;
#endif
}
