#import "Headers.h"
#import "UI/Headers.h"
#import <objc/runtime.h>
#import "ManualReadResponse.h"

@interface MTRequestMessageService : NSObject
- (instancetype)initWithContext:(id)context;
- (void)addRequest:(MTRequest *)request;
- (void)removeRequestByInternalId:(id)internalId;
@end

@interface MTProto : NSObject
- (instancetype)initWithContext:(id)context datacenterId:(NSInteger)datacenterId usageCalculationInfo:(id)usageInfo requiredAuthToken:(id)token authTokenMasterDatacenterId:(NSInteger)masterId;
- (void)addMessageService:(id)service;
- (void)removeMessageService:(id)service;
- (void)resume;
- (void)stop;
@end

static NSMapTable *TGExtraFEManualReadServices;
static char TGExtraFEManualReadPayloadKey;

@implementation TGExtraFEManualReadTransport

+ (NSString *)textForKey:(NSString *)key {
    return [TGExtraFELocalization localizedStringForKey:key];
}

+ (void)registerService:(id)service transport:(id)transport {
    if (!service || !transport) return;
    void (^registerOnMain)(void) = ^{
        if (!TGExtraFEManualReadServices) TGExtraFEManualReadServices = [NSMapTable weakToWeakObjectsMapTable];
        // Exact MTProto identity, never a global last-used account/service.
        [TGExtraFEManualReadServices setObject:service forKey:transport];
    };
    if (NSThread.isMainThread) registerOnMain();
    else dispatch_async(dispatch_get_main_queue(), registerOnMain);
}

+ (void)sendPayload:(NSData *)payload context:(id)context datacenterId:(NSInteger)datacenterId completion:(void (^)(NSString *))completion {
    NSAssert(NSThread.isMainThread, @"Manual read transport must run on main");
    Class protoClass = NSClassFromString(@"MTProto");
    Class serviceClass = NSClassFromString(@"MTRequestMessageService");
    SEL initializer = @selector(initWithContext:datacenterId:usageCalculationInfo:requiredAuthToken:authTokenMasterDatacenterId:);
    if (!context || datacenterId <= 0 || ![protoClass instancesRespondToSelector:initializer] ||
        ![serviceClass instancesRespondToSelector:@selector(initWithContext:)]) {
        completion([self textForKey:@"MANUAL_READ_TRANSPORT_UNAVAILABLE"]); return;
    }
    MTProto *transport = [[protoClass alloc] initWithContext:context datacenterId:datacenterId
        usageCalculationInfo:nil requiredAuthToken:nil authTokenMasterDatacenterId:0];
    MTRequestMessageService *service = [[serviceClass alloc] initWithContext:context];
    if (!transport || !service) {
        [transport stop];
        completion([self textForKey:@"MANUAL_READ_TRANSPORT_UNAVAILABLE"]); return;
    }
    // Never change the account's engine or its online-presence promises. This
    // session sends only the explicitly authorized read request and is stopped
    // on success, error or timeout by the existing completion path.
    [transport addMessageService:service];
    [self registerService:service transport:transport];
    [transport resume];
    [self sendPayload:payload transport:transport completion:^(NSString *error) {
        [TGExtraFEManualReadServices removeObjectForKey:transport];
        [transport removeMessageService:service];
        [transport stop];
        completion(error);
    }];
}

+ (BOOL)isAuthorizedRequest:(id)request payload:(NSData *)payload {
    NSData *approved = objc_getAssociatedObject(request, &TGExtraFEManualReadPayloadKey);
    if (!approved || ![approved isEqualToData:payload] || payload.length < 4) return NO;
    int32_t function = 0;
    [payload getBytes:&function length:4];
    return function == kMessagesReadHistory || function == -871347913 || function == kMessagesReadDiscussion;
}

+ (void)sendPayload:(NSData *)payload transport:(id)transport completion:(void (^)(NSString *))completion {
    NSAssert(NSThread.isMainThread, @"Manual read transport must run on main");
    MTRequestMessageService *service = [TGExtraFEManualReadServices objectForKey:transport];
    Class requestClass = NSClassFromString(@"MTRequest");
    if (!service || !requestClass || ![service respondsToSelector:@selector(addRequest:)]) {
        completion([self textForKey:@"MANUAL_READ_TRANSPORT_UNAVAILABLE"]);
        return;
    }
    MTRequest *request = [[requestClass alloc] init];
    uint32_t requestFunction = 0;
    if (payload.length >= 4) [payload getBytes:&requestFunction length:4];
    objc_setAssociatedObject(request, &TGExtraFEManualReadPayloadKey, [payload copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [request setPayload:payload metadata:@"TGExtraFE.manualRead" shortMetadata:@"manualRead"
        responseParser:^id(NSData *data) {
            return [TGExtraFEManualReadResponse decodeData:data requestFunction:requestFunction];
        }];
    request.needsTimeoutTimer = YES;
    __block BOOL finished = NO;
    void (^finish)(NSString *) = ^(NSString *error) {
        if (finished) return;
        finished = YES;
        completion(error);
    };
    request.completed = ^(id response, MTRequestResponseInfo *info, MTRpcError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *(^details)(NSString *, NSString *) = ^NSString *(NSString *key, NSString *diagnostic) {
                NSString *message = [NSString stringWithFormat:@"%@\n\n%@: %@", [self textForKey:key], [self textForKey:@"MANUAL_READ_DIAGNOSTIC"], diagnostic];
                NSLog(@"[TGExtraFE Manual Read] request %08x: %@", requestFunction, diagnostic);
                return message;
            };
            if (error) {
                NSString *diagnostic = [NSString stringWithFormat:@"RPC error class %@", NSStringFromClass([error class])];
                if ([error respondsToSelector:@selector(errorCode)]) diagnostic = [diagnostic stringByAppendingFormat:@", code %d", error.errorCode];
                finish(details(@"MANUAL_READ_SERVER_ERROR", diagnostic)); return;
            }
            TGExtraFEManualReadResponse *decoded = nil;
            if ([response isKindOfClass:TGExtraFEManualReadResponse.class]) decoded = response;
            else if ([response isKindOfClass:NSData.class]) decoded = [TGExtraFEManualReadResponse decodeData:response requestFunction:requestFunction];
            if (!decoded) {
                finish(details(@"MANUAL_READ_UNVERIFIED", [NSString stringWithFormat:@"unexpected result class %@", response ? NSStringFromClass([response class]) : @"nil"])); return;
            }
            NSLog(@"[TGExtraFE Manual Read] request %08x: %@", requestFunction, decoded.diagnostic);
            finish(decoded.accepted ? nil : details(@"MANUAL_READ_UNVERIFIED", decoded.diagnostic));
        });
    };
    __weak MTRequestMessageService *weakService = service;
    id internalId = request.internalId;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (finished) return;
        [weakService removeRequestByInternalId:internalId];
        finish([self textForKey:@"MANUAL_READ_TIMEOUT"]);
    });
    [service addRequest:request];
}
@end
