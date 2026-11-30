#import "Tweak.h"
@implementation TGExtraNetworkPolicy
+ (NSData *)fakeResponseForPayload:(NSData *)payload {
    const uint8_t *bytes = payload.bytes;
    return payload.length && bytes[0] == 1 ? [@"fake" dataUsingEncoding:NSUTF8StringEncoding] : nil;
}
+ (NSData *)preparePayload:(NSData *)payload {
    const uint8_t *bytes = payload.bytes;
    uint8_t replacement = 3;
    return payload.length && bytes[0] == 2 ? [NSData dataWithBytes:&replacement length:1] : payload;
}
+ (NSData *)prepareResponse:(NSData *)response payload:(NSData *)payload {
    NSMutableData *copy = response.mutableCopy;
    uint8_t suffix = 9;
    [copy appendBytes:&suffix length:1];
    return copy;
}
@end
