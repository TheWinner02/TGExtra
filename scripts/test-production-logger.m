#import <Foundation/Foundation.h>
#include <zlib.h>
#include <assert.h>
#import "../Sources/tgapi/Logger/Logger.h"

extern NSData *decompressGzip(const void *input, size_t inputLen);

int main(void) {
    @autoreleasepool {
        // Compatibility logging entry points must remain safe but silent.
        customLog(@"not written: %@", @"fixture");
        customLog2(@"not written: %d", 123);
        NSData *original = [@"TGExtra production decoder" dataUsingEncoding:NSUTF8StringEncoding];
        uLongf length = compressBound(original.length);
        NSMutableData *packed = [NSMutableData dataWithLength:length];
        int status = compress2(packed.mutableBytes, &length, original.bytes, original.length, Z_BEST_SPEED);
        assert(status == Z_OK);
        packed.length = length;
        assert([decompressGzip(packed.bytes, packed.length) isEqualToData:original]);
        assert(decompressGzip(NULL, 0) == nil);
        const unsigned char invalid[] = {0, 1, 2, 3};
        assert(decompressGzip(invalid, sizeof(invalid)) == nil);
        puts("Silent logging compatibility and functional decompression passed");
    }
    return 0;
}
