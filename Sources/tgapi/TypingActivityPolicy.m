#import "TypingActivityPolicy.h"
#import "Constants.h"
#import <string.h>

static BOOL advance(NSData *data, NSUInteger *offset, NSUInteger count) {
    if (*offset > data.length || count > data.length - *offset) return NO;
    *offset += count;
    return YES;
}

static BOOL readInt32(NSData *data, NSUInteger *offset, int32_t *value) {
    NSUInteger start = *offset;
    if (!advance(data, offset, 4)) return NO;
    uint32_t word;
    memcpy(&word, (const uint8_t *)data.bytes + start, 4);
    *value = (int32_t)NSSwapLittleIntToHost(word);
    return YES;
}

static BOOL skipPeer(NSData *data, NSUInteger *offset, NSUInteger depth) {
    if (depth > 8) return NO;
    int32_t constructor;
    if (!readInt32(data, offset, &constructor)) return NO;
    switch ((uint32_t)constructor) {
        case 0x7f3b18ea: // inputPeerEmpty
        case 0x7da07ec9: // inputPeerSelf
            return YES;
        case 0x35a95cb9: // inputPeerChat
            return advance(data, offset, 8);
        case 0xdde8a54c: // inputPeerUser
        case 0x27bcbbfc: // inputPeerChannel
            return advance(data, offset, 16);
        case 0xa87b0a1c: // inputPeerUserFromMessage
        case 0xbd2a0840: // inputPeerChannelFromMessage
            return skipPeer(data, offset, depth + 1) && advance(data, offset, 12);
        default:
            return NO;
    }
}

BOOL TGExtraFEShouldBlockTypingPayload(NSData *payload, NSUserDefaults *defaults) {
    NSUInteger offset = 0;
    int32_t function, flags, action;
    if (!readInt32(payload, &offset, &function) || function != kMessagesSetTypingAction ||
        !readInt32(payload, &offset, &flags) || !skipPeer(payload, &offset, 0) ||
        ((flags & 1) && !advance(payload, &offset, 4)) ||
        !readInt32(payload, &offset, &action)) return NO;
    NSString *preference;
    switch (action) {
        case kActionIDTyping:
        case kActionIDTextDraft:
        case kActionIDInputRichDraft:
        case kActionIDRichDraft: preference = kDisableTypingStatus; break;
        // A stop carries no draft content. Let it clear a draft that may have
        // been shared before the user enabled the privacy preference.
        case kActionIDStopDraft: return NO;
        case kActionIDRecordingVideo: preference = kDisableRecordingVideoStatus; break;
        case kActionIDUploadingVideo: preference = kDisableUploadingVideoStatus; break;
        case kActionIDRecordingAudio: preference = kDisableRecordingVoiceStatus; break;
        case kActionIDUploadingVoice: preference = kDisableUploadingVoiceStatus; break;
        case kActionIDUploadingPhoto: preference = kDisableUploadingPhotoStatus; break;
        case kActionIDUploadingFile: preference = kDisableUploadingFileStatus; break;
        case kActionIDChoosingLocation: preference = kDisableChoosingLocationStatus; break;
        case kActionIDChoosingContact: preference = kDisableChoosingContactStatus; break;
        case kActionIDPlayingGame: preference = kDisablePlayingGameStatus; break;
        case kActionIDRecordingRoundVideo: preference = kDisableRecordingRoundVideoStatus; break;
        case kActionIDUploadingRoundVideo: preference = kDisableUploadingRoundVideoStatus; break;
        case kActionIDSpeakingInGroupCall: preference = kDisableSpeakingInGroupCallStatus; break;
        case kActionIDReserverHistoryImport: preference = @"reserverHistroyImport"; break;
        case kActionIDChoosingSticker: preference = kDisableChoosingStickerStatus; break;
        case kActionIDEmojiInteraction: preference = kDisableEmojiInteractionStatus; break;
        case kActionIDEmojiAcknowledgement: preference = kDisableEmojiAcknowledgementStatus; break;
        default: return NO;
    }
    return [defaults boolForKey:preference];
}
