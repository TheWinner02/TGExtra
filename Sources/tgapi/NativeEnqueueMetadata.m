#include <stdint.h>
#include <stdlib.h>

extern const void *TGExtraResolveEnqueueMessageMetadata(void);

typedef struct {
    const void *metadata;
    uintptr_t state;
} TGExtraMetadataResponse;

// Satisfy the compiler-generated reference inside TGExtra. Hidden visibility
// leaves the host's own accessor and symbol resolution untouched.
__attribute__((swiftcall, visibility("hidden")))
TGExtraMetadataResponse TGExtraEnqueueMessageMetadata(uintptr_t request)
    __asm__("_$s12TelegramCore14EnqueueMessageOMa");

TGExtraMetadataResponse TGExtraEnqueueMessageMetadata(uintptr_t request) {
    (void)request;
    const void *metadata = TGExtraResolveEnqueueMessageMetadata();
    if (!metadata) abort(); // The hook installer checks availability first.
    return (TGExtraMetadataResponse){metadata, 0}; // Complete metadata.
}
