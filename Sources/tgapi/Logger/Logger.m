#import <Foundation/Foundation.h>
#include <zlib.h>
#include <string.h>
#import "Logger.h"

// Production compatibility entry points. Keep callers and gzip decoding intact
// without creating log queues, app-group folders, files or console output.
void customLog(NSString *format, ...) { (void)format; }
void customLog2(NSString *format, ...) { (void)format; }

NSData *decompressGzip(const void *input, size_t inputLen) {
    if (!input || inputLen < 2) return nil;

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)inputLen;

    if (inflateInit2(&stream, 47) != Z_OK) return nil;

    NSMutableData *output = [NSMutableData dataWithLength:MAX(inputLen * 2, 4096)];
    int status = Z_OK;
    while (status == Z_OK) {
        if (stream.total_out >= output.length) {
            [output increaseLengthBy:MAX(inputLen, 4096)];
        }
        stream.next_out = (Bytef *)output.mutableBytes + stream.total_out;
        stream.avail_out = (uInt)(output.length - stream.total_out);
        status = inflate(&stream, Z_NO_FLUSH);
    }

    inflateEnd(&stream);
    if (status != Z_STREAM_END) return nil;
    output.length = stream.total_out;
    return output;
}
