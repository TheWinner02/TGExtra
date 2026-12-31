#import "Headers.h"
#import "TypingActivityPolicy.h"

NSData *boolTrue() {
    uint8_t bytes[] = {0xB5, 0x75, 0x72, 0x99}; // boolTrue#997275b5
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}

NSData *boolFalse() {
    uint8_t bytes[] = {0x37, 0x97, 0x79, 0xBC}; // boolFalse#bc799737
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}

// Handlers
void handleOnlineStatus(MTRequest *request, NSData *payload) {
	
	NSData *isOfflineData = [payload subdataWithRange:NSMakeRange(payload.length - 4, 4)];
	uint32_t isOffline = 0;
	[isOfflineData getBytes:&isOffline length:4];
	
	if (isOffline == 3162085175) { // Online (BOOL false)
		if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableOnlineStatus]) {
			request.fakeData = boolTrue();
		}
	}
	
}

void handleSetTyping(MTRequest *request, NSData *payload) {
    if (TGExtraFEShouldBlockTypingPayload(payload, [NSUserDefaults standardUserDefaults])) {
        request.fakeData = boolTrue();
    }
}

void handleMessageReadReceipt(MTRequest *request, NSData *payload) {
	if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableMessageReadReceipt]) {
		
		 uint8_t header[] = {0x85, 0x91, 0xD1, 0x84}; // messages.affectedMessages#84d19185
		 int32_t pts = 0;
		 int32_t pts_count = 0;
		 
		 NSMutableData *data = [NSMutableData data];
		 [data appendBytes:&header length:sizeof(header)];
		 [data appendBytes:&pts length:sizeof(pts)];
		 [data appendBytes:&pts_count length:sizeof(pts_count)];
	
		request.fakeData = data;
	}
}

void handleStoriesReadReceipt(MTRequest *request, NSData *payload) {
	if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableStoriesReadReceipt]) {
		
		uint8_t vectorID[] = {0x15, 0xC4, 0xB5, 0x1C}; // vector#1cb5c415
		int32_t count = 0;  
		
		NSMutableData *data = [NSMutableData data];
		[data appendBytes:&vectorID length:sizeof(vectorID)];
		[data appendBytes:&count length:sizeof(count)];
	
		request.fakeData = data;
	}
}

void handleGetSponsoredMessages(MTRequest *request, NSData *payload) {
	if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableAllAds]) {
		
		uint8_t header[] = {0x0F, 0X49, 0X39, 0X18}; // messages.sponsoredMessagesEmpty#1839490f
		request.fakeData = [NSData dataWithBytes:header length:sizeof(header)];
		[[NSUserDefaults standardUserDefaults] setObject:@"Richiesta inserzioni bloccata"
			forKey:@"TGExtraFEAdsStatus"];
	}
}

void handleChannelsReadReceipt(MTRequest *request, NSData *payload) {
	if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableMessageReadReceipt]) {
		request.fakeData = boolTrue();
	}
}

void handleSendScreenshotNotification(MTRequest *request, NSData *payload) {
	if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableScreenshotNotification]) {
		// sendScreenshotNotification returns Updates, not Bool. A valid empty
		// updates object also lets the new engine finish the blocked request.
		int32_t words[] = { (int32_t)0x74ae4240,
			(int32_t)0x1cb5c415, 0, (int32_t)0x1cb5c415, 0,
			(int32_t)0x1cb5c415, 0, 0, 0 };
		request.fakeData = [NSData dataWithBytes:words length:sizeof(words)];
	}
}

void handleReadMessageContents(MTRequest *request, NSData *payload) {
	if (![[NSUserDefaults standardUserDefaults] boolForKey:kAntiSelfDestruct]) {
		return;
	}

	uint8_t header[] = {0x85, 0x91, 0xD1, 0x84}; // messages.affectedMessages#84d19185
	int32_t pts = 0;
	int32_t ptsCount = 0;
	NSMutableData *data = [NSMutableData data];
	[data appendBytes:header length:sizeof(header)];
	[data appendBytes:&pts length:sizeof(pts)];
	[data appendBytes:&ptsCount length:sizeof(ptsCount)];
	request.fakeData = data;
}
