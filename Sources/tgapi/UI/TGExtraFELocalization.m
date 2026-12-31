#import "Headers.h"

@implementation TGExtraFELocalization

+ (instancetype)shared {
	static TGExtraFELocalization *instance;
	static dispatch_once_t token;
	dispatch_once(&token, ^{
		instance = [TGExtraFELocalization new];
		[instance loadDefault];
	});
	return instance;
}

- (void)loadDefault {
	NSString *selectedLanguageCode = [[NSUserDefaults standardUserDefaults] stringForKey:@"TGExtraFELanguage"];

	if (!selectedLanguageCode) {
		selectedLanguageCode = @"en";
	}

	NSString *localizationFilePath = [NSString stringWithFormat:@"%@/TGExtraFE.bundle/%@.lproj/Localizable.strings", jbroot(@"/Library/Application Support/TGExtraFE"), selectedLanguageCode];
	if (![[NSFileManager defaultManager] fileExistsAtPath:localizationFilePath]) {
		localizationFilePath = [NSString stringWithFormat:@"%@/TGExtraFE.bundle/%@.lproj/Localizable.strings", [[NSBundle mainBundle] resourcePath], selectedLanguageCode];
	}

	NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:localizationFilePath];

	self.localization = [[objc_getClass("TGLocalization") alloc] initWithVersion:96929692
                                                                   code:selectedLanguageCode
                                                                   dict:dict
                                                              isActive:YES];

}

+ (NSString *)localizedStringForKey:(NSString *)key {
	if (!key) return nil;

	NSString *localizedString = [[TGExtraFELocalization shared].localization get:key];

	if (!localizedString || [localizedString isEqualToString:key]) {
		NSString *englishPath = [NSString stringWithFormat:@"%@/TGExtraFE.bundle/en.lproj/Localizable.strings", jbroot(@"/Library/Application Support/TGExtraFE")];
		if (![[NSFileManager defaultManager] fileExistsAtPath:englishPath]) {
			englishPath = [NSString stringWithFormat:@"%@/TGExtraFE.bundle/en.lproj/Localizable.strings", [[NSBundle mainBundle] resourcePath]];
		}
		NSDictionary *english = [NSDictionary dictionaryWithContentsOfFile:englishPath];
		return english[key] ?: key;
	}

	return localizedString;
}
@end
