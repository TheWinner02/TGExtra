#import "Headers.h"
#import <objc/runtime.h>

#define kChannelsReadHistory -871347913
#define kUpdateDeleteMessages -1576161051
#define kUpdateDeleteChannelMessages -1020437742
#define kVectorConstructor 481674261
#define kGzipPackedConstructor ((int32_t)0x3072CFA1)
#define kDeletedMessageIdsKey @"TGExtraFEDeletedMessageIds"
#define kMessageDeletedNotification @"TGExtraFEMessageDeletedRealtime"

static BOOL TGExtraFEUsesSharedSerialization;

static void TGExtraFERecordDeletedMessageIds(NSArray<NSNumber *> *messageIds) {
    if (messageIds.count == 0) return;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    @synchronized (defaults) {
        NSMutableOrderedSet<NSNumber *> *saved = [NSMutableOrderedSet orderedSetWithArray:
            [defaults arrayForKey:kDeletedMessageIdsKey] ?: @[]];
        [saved addObjectsFromArray:messageIds];
        while (saved.count > 1000) {
            [saved removeObjectAtIndex:0];
        }
        [defaults setObject:saved.array forKey:kDeletedMessageIdsKey];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:kMessageDeletedNotification
                          object:nil
                        userInfo:@{@"ids": messageIds}];
    });
}

static NSData *TGExtraFENeutralizeDeleteUpdates(NSData *data, id transport) {
    if (!data || data.length < 8) return nil;

    int32_t constructor = 0;
    memcpy(&constructor, data.bytes, sizeof(constructor));

    if (constructor == kGzipPackedConstructor) {
        const uint8_t *bytes = (const uint8_t *)data.bytes;
        NSUInteger offset = 4;
        NSUInteger packedLength = 0;
        uint8_t first = bytes[offset];

        if (first < 0xFE) {
            packedLength = first;
            offset += 1;
        } else if (first == 0xFE && data.length >= offset + 4) {
            packedLength = (NSUInteger)bytes[offset + 1] |
                           ((NSUInteger)bytes[offset + 2] << 8) |
                           ((NSUInteger)bytes[offset + 3] << 16);
            offset += 4;
        }

        if (packedLength > 0 && offset + packedLength <= data.length) {
            NSData *uncompressed = decompressGzip(bytes + offset, packedLength);
            return TGExtraFENeutralizeDeleteUpdates(uncompressed, transport);
        }
        return nil;
    }

    NSMutableData *result = [data mutableCopy];
    uint8_t *bytes = (uint8_t *)result.mutableBytes;
    NSUInteger length = result.length;
    BOOL changed = NO;
    NSMutableArray<NSNumber *> *deletedIds = [NSMutableArray array];

    for (NSUInteger offset = 0; offset + 12 <= length; offset += 4) {
        int32_t word = 0;
        memcpy(&word, bytes + offset, sizeof(word));

        NSUInteger vectorOffset = 0;
        NSUInteger countOffset = 0;
        NSUInteger idsOffset = 0;

        if (word == kUpdateDeleteMessages) {
            vectorOffset = offset + 4;
            countOffset = offset + 8;
            idsOffset = offset + 12;
        } else if (word == kUpdateDeleteChannelMessages) {
            vectorOffset = offset + 12;
            countOffset = offset + 16;
            idsOffset = offset + 20;
        } else {
            continue;
        }

        if (countOffset + 4 > length) continue;
        int32_t vector = 0;
        int32_t count = 0;
        memcpy(&vector, bytes + vectorOffset, sizeof(vector));
        memcpy(&count, bytes + countOffset, sizeof(count));
        if (vector != kVectorConstructor || count <= 0 || count > 65536) continue;

        NSUInteger idsLength = (NSUInteger)count * sizeof(int32_t);
        if (idsOffset + idsLength > length) continue;

        NSMutableArray<NSNumber *> *batchIds = [NSMutableArray array];

        for (int32_t index = 0; index < count; index++) {
            int32_t originalId = 0;
            memcpy(&originalId, bytes + idsOffset + ((NSUInteger)index * sizeof(int32_t)),
                   sizeof(originalId));
            if (originalId != 0) {
                [deletedIds addObject:@(originalId)];
                [batchIds addObject:@(originalId)];
            }
        }
        int64_t channelId = 0;
        if (word == kUpdateDeleteChannelMessages) {
            memcpy(&channelId, bytes + offset + 4, sizeof(channelId));
        }
        [TGExtraFEDeletedMessageCleaner recordIds:batchIds channelId:@(channelId) transport:transport];
        memset(bytes + idsOffset, 0, idsLength);
        changed = YES;
    }

    if (changed) TGExtraFERecordDeletedMessageIds(deletedIds);
    return changed ? result : nil;
}

%hook MTRequest
%property (nonatomic, strong) NSData *fakeData;
%property (nonatomic, strong) NSNumber *functionID;

- (void)setPayload:(NSData *)payload
          metadata:(id)metadata
     shortMetadata:(id)shortMetadata
    responseParser:(id (^)(NSData *))responseParser {
    // Only the exact one-shot request created by the eye button bypasses the
    // read blocker. Never toggle the global privacy setting, even temporarily.
    if ([TGExtraFEManualReadTransport isAuthorizedRequest:self payload:payload]) {
        self.fakeData = nil;
        %orig(payload, metadata, shortMetadata, responseParser);
        return;
    }
    // Automatic scheduling must be applied before Telegram enqueues the message.
    // Mutating this serialized request creates a mismatch between local and server state.
    NSData *effectivePayload = [TLParser prepareDefaultSilent:payload] ?: payload;
    int32_t functionID = 0;
    if (effectivePayload.length >= sizeof(functionID)) {
        [effectivePayload getBytes:&functionID length:sizeof(functionID)];
    }
    self.functionID = @(functionID);

    id (^patchedResponseParser)(NSData *) = ^id(NSData *inputData) {
        NSData *parsed = [TLParser handleResponse:inputData functionID:@(functionID)];
        return responseParser(parsed ?: inputData);
    };

    switch (functionID) {
        case kAccountUpdateOnlineStatus:
            handleOnlineStatus(self, effectivePayload);
            break;
        case kMessagesSetTypingAction:
            handleSetTyping(self, effectivePayload);
            break;
        case kMessagesReadHistory:
            handleMessageReadReceipt(self, effectivePayload);
            break;
        case kStoriesReadStories:
            handleStoriesReadReceipt(self, effectivePayload);
            break;
        case kGetSponsoredMessages:
        case kGetSponsoredMessagesCurrent:
            handleGetSponsoredMessages(self, effectivePayload);
            break;
        case kChannelsReadHistory:
        case kMessagesReadDiscussion:
            handleChannelsReadReceipt(self, effectivePayload);
            break;
        case kSendScreenshotNotification:
            handleSendScreenshotNotification(self, effectivePayload);
            break;
        case kMessagesReadMessageContents:
            handleReadMessageContents(self, effectivePayload);
            break;
        default:
            break;
    }

    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) {
        %orig(effectivePayload, metadata, shortMetadata, patchedResponseParser);
    } else {
        %orig(effectivePayload, metadata, shortMetadata, responseParser);
    }
}

%end

%hook MTRequestMessageService

- (void)mtProtoDidAddService:(id)transport {
    %orig;
    [TGExtraFEManualReadTransport registerService:self transport:transport];
}

- (void)addRequest:(MTRequest *)request {
    if (request.fakeData) {
        @try {
            if (request.completed) {
                NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
                MTRequestResponseInfo *info = [[%c(MTRequestResponseInfo) alloc]
                    initWithNetworkType:1 timestamp:now duration:0.045];
                id result = request.responseParser(request.fakeData);
                request.completed(result, info, nil);
            }
        } @catch (NSException *exception) {
            customLog2(@"Exception in MTRequestMessageService hook: %@", exception);
        }
        return;
    }
    %orig;
}

%end

%hook UITextField

- (void)setSecureTextEntry:(BOOL)enabled {
    if (enabled && [[NSUserDefaults standardUserDefaults]
                       boolForKey:kDisableScreenshotNotification]) {
        %orig(NO);
        return;
    }
    %orig;
}

%end

%hook UIView

- (void)_setSecureContents:(BOOL)secure {
    if ([[NSUserDefaults standardUserDefaults]
            boolForKey:kDisableScreenshotNotification]) {
        return;
    }
    %orig;
}

%end

%hook MTProto

- (id)parseMessage:(NSData *)data {
    if (!TGExtraFEUsesSharedSerialization && [[NSUserDefaults standardUserDefaults] boolForKey:kAntiRevoke]) {
        NSData *patched = TGExtraFENeutralizeDeleteUpdates(data, self);
        if (patched) return %orig(patched);
    }
    return %orig;
}

%end

// Both MtProtoKit and the Rust engine deliver pushed updates through this
// account-owned serializer. Its identity is matched to MTContext.serialization,
// so deletion records remain scoped to the originating account.
%group TGExtraFESharedSerialization
%hook TGExtraFESerialization
- (id)parseMessage:(NSData *)data {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kAntiRevoke]) {
        NSData *patched = TGExtraFENeutralizeDeleteUpdates(data, self);
        if (patched) return %orig(patched);
    }
    return %orig;
}
%end
%end

%ctor {
    TGExtraFEPreparePreferences();
    %init;
    Class serialization = NSClassFromString(@"_TtC12TelegramCore13Serialization");
    Method parse = class_getInstanceMethod(serialization, @selector(parseMessage:));
    if (parse && method_getNumberOfArguments(parse) == 3) {
        %init(TGExtraFESharedSerialization, TGExtraFESerialization = serialization);
        TGExtraFEUsesSharedSerialization = YES;
    }
}
