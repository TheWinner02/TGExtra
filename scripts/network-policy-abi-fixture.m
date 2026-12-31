#import "Tweak.h"

static NSUInteger policyVisits;
static NSUInteger blockedDecisions;
static int nativeCopyProtection;

int TGExtraFEUsesNativeCopyProtection(void) { return nativeCopyProtection; }
void TGExtraFEFixtureSetNativeCopyProtection(int active) { nativeCopyProtection = active; }

NSUInteger TGExtraFEFixturePolicyVisits(void) { return policyVisits; }
NSUInteger TGExtraFEFixtureBlockedDecisions(void) { return blockedDecisions; }

@implementation TGExtraFENetworkPolicy
+ (NSData *)fakeResponseForPayload:(NSData *)payload {
    policyVisits++;
    const uint8_t *bytes = payload.bytes;
    if (payload.length && bytes[0] == 1) {
        blockedDecisions++;
        return [@"fake" dataUsingEncoding:NSUTF8StringEncoding];
    }
    return nil;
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
