#pragma once

#ifdef __cplusplus
extern "C" {
#endif

int TGExtraFERebindSymbol(const char * _Nonnull symbolName, void * _Nonnull replacement, void * _Nullable * _Nullable original);
int TGExtraFEDynamicInterpose(void * _Nonnull replacee, void * _Nonnull replacement);
int TGExtraFEHookNetworkServices(const void * _Nonnull replacement, void (* _Nonnull registered)(const void * _Nonnull, const void * _Nonnull));
int TGExtraFECompleteNetworkRequest(const void * _Nonnull request, const void * _Nonnull result);
int TGExtraFEParseNetworkResponse(const void * _Nonnull parser, const void * _Nonnull data, void * _Nonnull result);
const void * _Nonnull TGExtraFENetworkParserThunk(void);
void TGExtraFERetainSwiftParserContext(const void * _Nullable context);
void TGExtraFEReleaseSwiftParserContext(const void * _Nullable context);
int TGExtraFEInstallNativeCopyProtectionHooks(void);
int TGExtraFEUsesNativeCopyProtection(void);

#ifdef __cplusplus
}
#endif
#ifdef __OBJC__
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface TGExtraFENetworkPolicy : NSObject
+ (nullable NSData *)fakeResponseForPayload:(NSData *)payload NS_SWIFT_NAME(fakeResponse(_:));
+ (NSData *)preparePayload:(NSData *)payload NS_SWIFT_NAME(preparePayload(_:));
+ (NSData *)prepareResponse:(NSData *)response payload:(NSData *)payload NS_SWIFT_NAME(prepareResponse(_:payload:));
@end
@interface TGExtraFESpoilerGestureBridge : NSObject
+ (BOOL)revealDust:(NSObject *)dust NS_SWIFT_NAME(revealDust(_:));
+ (BOOL)hasNoImage:(NSObject *)node NS_SWIFT_NAME(hasNoImage(_:));
@end
@interface TGExtraFEManualReadTransport : NSObject
+ (void)registerService:(id)service transport:(id)transport;
+ (BOOL)isAuthorizedRequest:(id)request payload:(NSData *)payload;
+ (void)sendPayload:(NSData *)payload transport:(id)transport completion:(void (^)(NSString * _Nullable error))completion NS_SWIFT_NAME(send(_:transport:completion:));
+ (void)sendPayload:(NSData *)payload context:(id)context datacenterId:(NSInteger)datacenterId completion:(void (^)(NSString * _Nullable error))completion NS_SWIFT_NAME(send(_:context:datacenterId:completion:));
+ (NSString *)textForKey:(NSString *)key NS_SWIFT_NAME(text(_:));
@end
NS_ASSUME_NONNULL_END
#endif
