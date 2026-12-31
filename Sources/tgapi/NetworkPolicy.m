#import "Headers.h"

@interface TGExtraFEPolicyProbe : NSObject
@property (nonatomic, strong) NSData *fakeData;
@end
@implementation TGExtraFEPolicyProbe
@end

@implementation TGExtraFENetworkPolicy
+ (NSData *)fakeResponseForPayload:(NSData *)payload {
    if (payload.length < 4) return nil;
    int32_t function = 0;
    [payload getBytes:&function length:4];
    // Reuse exactly the same decisions and response schemas as the legacy
    // hook. Never forward a request to the server merely to fake its result.
    // Handlers only assign fakeData. Own the probe so the new engine does not
    // depend on MTRequest, injected properties, or Logos constructor ordering.
    MTRequest *probe = (MTRequest *)(id)[[TGExtraFEPolicyProbe alloc] init];
    switch (function) {
        case kAccountUpdateOnlineStatus:
            if (payload.length >= 8) handleOnlineStatus(probe, payload);
            break;
        case kMessagesSetTypingAction:
            @try { handleSetTyping(probe, payload); } @catch (NSException *exception) { return nil; }
            break;
        case kMessagesReadHistory: handleMessageReadReceipt(probe, payload); break;
        case -871347913:
        case kMessagesReadDiscussion: handleChannelsReadReceipt(probe, payload); break;
        case kStoriesReadStories: handleStoriesReadReceipt(probe, payload); break;
        case kGetSponsoredMessages:
        case kGetSponsoredMessagesCurrent: handleGetSponsoredMessages(probe, payload); break;
        case kSendScreenshotNotification: handleSendScreenshotNotification(probe, payload); break;
        case kMessagesReadMessageContents: handleReadMessageContents(probe, payload); break;
        default: break;
    }
    return probe.fakeData;
}
+ (NSData *)preparePayload:(NSData *)payload {
    return [TLParser prepareDefaultSilent:payload] ?: payload;
}
+ (NSData *)prepareResponse:(NSData *)response payload:(NSData *)payload {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction] || payload.length < 4) return response;
    int32_t function = 0;
    [payload getBytes:&function length:4];
    return [TLParser handleResponse:response functionID:@(function)] ?: response;
}
@end
