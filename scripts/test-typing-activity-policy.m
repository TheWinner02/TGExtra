#import <Foundation/Foundation.h>
#import "../Sources/tgapi/TypingActivityPolicy.h"
#import "../Sources/tgapi/Constants.h"

static void word(NSMutableData *data, uint32_t value) {
    value = NSSwapHostIntToLittle(value);
    [data appendBytes:&value length:4];
}
static NSData *payload(int32_t action, BOOL topic, BOOL nested) {
    NSMutableData *data = [NSMutableData data];
    word(data, kMessagesSetTypingAction); word(data, topic ? 1 : 0);
    if (nested) word(data, 0xa87b0a1c);
    word(data, 0x7da07ec9);
    if (nested) { word(data, 3); word(data, 5); word(data, 0); }
    if (topic) word(data, 123);
    word(data, (uint32_t)action);
    return data;
}

int main(void) {
    @autoreleasepool {
        NSString *suite = [@"com.tgextrafe.typing-tests." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        NSArray<NSArray *> *cases = @[
            @[@(kActionIDTyping), kDisableTypingStatus],
            @[@(kActionIDTextDraft), kDisableTypingStatus],
            @[@(kActionIDInputRichDraft), kDisableTypingStatus],
            @[@(kActionIDRichDraft), kDisableTypingStatus],
            @[@(kActionIDRecordingVideo), kDisableRecordingVideoStatus],
            @[@(kActionIDUploadingVideo), kDisableUploadingVideoStatus],
            @[@(kActionIDRecordingAudio), kDisableRecordingVoiceStatus],
            @[@(kActionIDUploadingVoice), kDisableUploadingVoiceStatus],
            @[@(kActionIDUploadingPhoto), kDisableUploadingPhotoStatus],
            @[@(kActionIDUploadingFile), kDisableUploadingFileStatus],
            @[@(kActionIDChoosingLocation), kDisableChoosingLocationStatus],
            @[@(kActionIDChoosingContact), kDisableChoosingContactStatus],
            @[@(kActionIDPlayingGame), kDisablePlayingGameStatus],
            @[@(kActionIDRecordingRoundVideo), kDisableRecordingRoundVideoStatus],
            @[@(kActionIDUploadingRoundVideo), kDisableUploadingRoundVideoStatus],
            @[@(kActionIDSpeakingInGroupCall), kDisableSpeakingInGroupCallStatus],
            @[@(kActionIDReserverHistoryImport), @"reserverHistroyImport"],
            @[@(kActionIDChoosingSticker), kDisableChoosingStickerStatus],
            @[@(kActionIDEmojiInteraction), kDisableEmojiInteractionStatus],
            @[@(kActionIDEmojiAcknowledgement), kDisableEmojiAcknowledgementStatus]
        ];
        for (NSArray *setting in cases) {
            [defaults removePersistentDomainForName:suite];
            [defaults setBool:YES forKey:setting[1]];
            for (NSArray *action in cases) {
                BOOL expected = [setting[1] isEqual:action[1]];
                for (int shape = 0; shape < 4; shape++) {
                    NSCAssert(TGExtraFEShouldBlockTypingPayload(payload([action[0] intValue], shape & 1, shape & 2), defaults) == expected,
                        @"Activity preferences must remain independent, including topics and message-derived peers");
                }
            }
            NSCAssert(!TGExtraFEShouldBlockTypingPayload(payload(kActionIDStopDraft, YES, YES), defaults),
                @"A stop must clear previously visible drafts");
            NSCAssert(!TGExtraFEShouldBlockTypingPayload(payload(0x12345678, NO, NO), defaults), @"Unrelated actions must be preserved");
        }
        [defaults setBool:YES forKey:kDisableTypingStatus];
        NSData *valid = payload(kActionIDTextDraft, YES, YES);
        for (NSUInteger length = 0; length < valid.length; length++) {
            NSCAssert(!TGExtraFEShouldBlockTypingPayload([valid subdataWithRange:NSMakeRange(0, length)], defaults),
                @"Truncated activity data must not be read out of bounds");
        }
        NSMutableData *unknownPeer = [payload(kActionIDTyping, NO, NO) mutableCopy];
        uint32_t unknown = NSSwapHostIntToLittle(0x12345678);
        [unknownPeer replaceBytesInRange:NSMakeRange(8, 4) withBytes:&unknown];
        NSCAssert(!TGExtraFEShouldBlockTypingPayload(unknownPeer, defaults), @"Unknown peers must not be decoded by a guess");
        NSMutableData *wrongFunction = [payload(kActionIDTyping, NO, NO) mutableCopy];
        [wrongFunction replaceBytesInRange:NSMakeRange(0, 4) withBytes:&unknown];
        NSCAssert(!TGExtraFEShouldBlockTypingPayload(wrongFunction, defaults), @"Other RPC methods must not be filtered as typing");
        [defaults removePersistentDomainForName:suite];
        NSLog(@"Typing policy: old/new actions, independent settings, topics, derived peers, stops and truncation checks passed");
    }
    return 0;
}
