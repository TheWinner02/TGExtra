#include <stdint.h>
#include <stdlib.h>

extern const void *TGExtraFEResolveEnqueueMessageMetadata(void);

typedef struct {
    const void *metadata;
    uintptr_t state;
} TGExtraFEMetadataResponse;

// Satisfy the compiler-generated reference inside TGExtraFE. Hidden visibility
// leaves the host's own accessor and symbol resolution untouched.
__attribute__((swiftcall, visibility("hidden")))
TGExtraFEMetadataResponse TGExtraFEEnqueueMessageMetadata(uintptr_t request)
    __asm__("_$s12TelegramCore14EnqueueMessageOMa");

TGExtraFEMetadataResponse TGExtraFEEnqueueMessageMetadata(uintptr_t request) {
    (void)request;
    const void *metadata = TGExtraFEResolveEnqueueMessageMetadata();
    if (!metadata) abort(); // The hook installer checks availability first.
    return (TGExtraFEMetadataResponse){metadata, 0}; // Complete metadata.
}
