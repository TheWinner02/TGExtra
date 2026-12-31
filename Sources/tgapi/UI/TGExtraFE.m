#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "Icons.h"
#import "Headers.h"
#import "../Headers.h"

#define TGLoc(key) [TGExtraFELocalization localizedStringForKey:(key)]

// Raw diagnostics are developer data, not localized interface strings. Keep
// them in the app log and render a translated summary in the settings list.
static NSString *TGDiagnosticSummary(NSString *status, NSString *key) {
    NSLog(@"[TGExtraFE Diagnostics] %@", status);
    return TGLoc(key);
}

static NSString *TGScheduleSummary(NSString *status) {
    NSString *key = @"DIAGNOSTIC_LOG_AVAILABLE";
    if ([status hasPrefix:@"Hook nativo attivo"]) key = @"SCHEDULE_STATUS_READY";
    else if ([status hasPrefix:@"Programmazione nativa completata; UI ripristinata"]) key = @"SCHEDULE_STATUS_DONE";
    else if ([status hasPrefix:@"Simbolo "] || [status hasPrefix:@"Hook nativo non trovato"]) key = @"SCHEDULE_STATUS_UNAVAILABLE";
    return TGDiagnosticSummary(status, key);
}

typedef NS_ENUM(NSInteger, TGSettingsSection) {
    GHOST_MODE, READ_RECEIPT, MISC, FILE_FIXER, FAKE_LOCATION, LANGUAGE, CREDITS,
};

typedef NS_ENUM(NSInteger, TGMenuCategory) {
    TGMenuPrivacy, TGMenuMessages, TGMenuDeleted, TGMenuInterface, TGMenuTools, TGMenuAbout,
};

static const struct {
    NSString *titleKey;
    NSString *subtitleKey;
    NSString *icon;
} TGMenuItems[] = {
    [TGMenuPrivacy] = {@"MENU_PRIVACY_TITLE", @"MENU_PRIVACY_SUBTITLE", @"lock.shield"},
    [TGMenuMessages] = {@"MENU_MESSAGES_TITLE", @"MENU_MESSAGES_SUBTITLE", @"bubble.left.and.bubble.right"},
    [TGMenuDeleted] = {@"MENU_DELETED_TITLE", @"MENU_DELETED_SUBTITLE", @"trash"},
    [TGMenuInterface] = {@"MENU_INTERFACE_TITLE", @"MENU_INTERFACE_SUBTITLE", @"rectangle.on.rectangle"},
    [TGMenuTools] = {@"MENU_TOOLS_TITLE", @"MENU_TOOLS_SUBTITLE", @"gearshape"},
    [TGMenuAbout] = {@"CREDITS_SECTION_HEADER", @"MENU_ABOUT_SUBTITLE", @"info.circle"},
};

static NSArray<NSIndexPath *> *TGSettingsRows(TGSettingsSection section, NSUInteger start, NSUInteger count) {
    NSMutableArray<NSIndexPath *> *rows = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger row = start; row < start + count; row++) {
        [rows addObject:[NSIndexPath indexPathForRow:row inSection:section]];
    }
    return rows;
}

@interface TGExtraFE ()
@property (nonatomic, copy) NSString *categoryTitleKey;
@property (nonatomic, copy) NSArray<NSArray<NSIndexPath *> *> *settingsSections;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSString *cacheSize;
@property (nonatomic, strong) UIImageView *headerIconView;
@property (nonatomic, strong) UIImage *fallbackHeaderImage;
@property (nonatomic, strong) UILabel *avatarDiagnosticLabel;
@property (nonatomic) NSUInteger headerImageGeneration;
@end

@implementation TGExtraFE

- (void)viewDidLoad {
    [super viewDidLoad];
    [self setupTableView];
    [self setupApplyButton];
    if (self.categoryTitleKey) {
        self.title = TGLoc(self.categoryTitleKey);
    } else {
        [self setupIconAsHeader];
        [self setupNavigationTitleWithIcon];
        self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(didChangeLanguage)
                                                 name:@"LanguageChangedNotification"
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(didChangeFakeLocation)
                                                 name:@"TGExtraFELocationChanged"
                                               object:nil];
}

- (void)didChangeLanguage {
    if (self.categoryTitleKey) self.title = TGLoc(self.categoryTitleKey);
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.headerIconView) return;
    NSUInteger generation = ++self.headerImageGeneration;
    self.headerIconView.image = self.fallbackHeaderImage;
    self.avatarDiagnosticLabel.text = TGLoc(@"AVATAR_LOADING");
    __weak TGExtraFE *weakSelf = self;
    [TGExtraFEDeletedMessageCleaner loadAccountAvatarForUI:self completion:^(UIImage *image, NSString *diagnostic) {
        TGExtraFE *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.headerImageGeneration != generation) return;
        strongSelf.headerIconView.image = image ?: strongSelf.fallbackHeaderImage;
        strongSelf.avatarDiagnosticLabel.text = TGLoc(image ? @"AVATAR_ACCOUNT" : @"AVATAR_FALLBACK");
        NSLog(@"[TGExtraFE Avatar] %@", diagnostic);
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (!self.headerIconView) return;
    ++self.headerImageGeneration;
    [TGExtraFEDeletedMessageCleaner cancelAccountAvatarForUI:self];
}

- (void)didChangeFakeLocation {
    [self reloadSettingsSection:FAKE_LOCATION];
}

- (void)reloadSettingsSection:(TGSettingsSection)section {
    for (NSUInteger index = 0; index < self.settingsSections.count; index++) {
        if (self.settingsSections[index].firstObject.section == section) {
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:index]
                         withRowAnimation:UITableViewRowAnimationAutomatic];
        }
    }
}

- (void)setupTableView {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;

    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

// Nuovo metodo per titolo con icona a destra
- (void)setupNavigationTitleWithIcon {
    UIView *titleView = [[UIView alloc] init];
    titleView.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = @"TGExtraFE";
    titleLabel.font = [UIFont boldSystemFontOfSize:17];
    titleLabel.textColor = [UIColor labelColor];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    NSData *imageData = [[NSData alloc] initWithBase64EncodedString:GHOSTPNG options:NSDataBase64DecodingIgnoreUnknownCharacters];
    UIImage *icon = [UIImage imageWithData:imageData scale:[UIScreen mainScreen].scale];

    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.translatesAutoresizingMaskIntoConstraints = NO;

    [titleView addSubview:titleLabel];
    [titleView addSubview:iconView];

    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.leadingAnchor constraintEqualToAnchor:titleView.leadingAnchor],
        [titleLabel.centerYAnchor constraintEqualToAnchor:titleView.centerYAnchor],

        [iconView.leadingAnchor constraintEqualToAnchor:titleLabel.trailingAnchor constant:1],
        [iconView.trailingAnchor constraintEqualToAnchor:titleView.trailingAnchor],
        [iconView.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
    ]];

    [titleView.widthAnchor constraintEqualToConstant:140].active = YES;
    [titleView.heightAnchor constraintEqualToConstant:24].active = YES;

    self.navigationItem.titleView = titleView;
}

- (void)setupIconAsHeader {
    UIView *logoContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.frame.size.width, 230)];

    // Logo Image
	NSData *imageData = [[NSData alloc] initWithBase64EncodedString:TW02PNG options:NSDataBase64DecodingIgnoreUnknownCharacters];
    UIImageView *iconView = [[UIImageView alloc] initWithImage:[UIImage imageWithData:imageData]];
    self.headerIconView = iconView;
    self.fallbackHeaderImage = iconView.image;
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.layer.cornerRadius = 100 / 4;
	iconView.userInteractionEnabled = YES;
    iconView.clipsToBounds = YES;
    iconView.contentMode = UIViewContentModeScaleAspectFill;

    [logoContainer addSubview:iconView];

    UILabel *diagnostic = [[UILabel alloc] init];
    diagnostic.translatesAutoresizingMaskIntoConstraints = NO;
    diagnostic.font = [UIFont systemFontOfSize:12];
    diagnostic.textColor = UIColor.secondaryLabelColor;
    diagnostic.numberOfLines = 0;
    diagnostic.textAlignment = NSTextAlignmentCenter;
    self.avatarDiagnosticLabel = diagnostic;
    [logoContainer addSubview:diagnostic];

    [NSLayoutConstraint activateConstraints:@[
        [iconView.topAnchor constraintEqualToAnchor:logoContainer.topAnchor],
        [iconView.centerXAnchor constraintEqualToAnchor:logoContainer.centerXAnchor],
        [iconView.widthAnchor constraintEqualToConstant:100],
        [iconView.heightAnchor constraintEqualToConstant:100],
        [diagnostic.topAnchor constraintEqualToAnchor:iconView.bottomAnchor constant:10],
        [diagnostic.leadingAnchor constraintEqualToAnchor:logoContainer.leadingAnchor constant:20],
        [diagnostic.trailingAnchor constraintEqualToAnchor:logoContainer.trailingAnchor constant:-20],
        [diagnostic.bottomAnchor constraintLessThanOrEqualToAnchor:logoContainer.bottomAnchor constant:-8]
    ]];

    self.tableView.tableHeaderView = logoContainer;
}

- (void)setupApplyButton {
	UIButton *applyChangesButton = [UIButton buttonWithType:UIButtonTypeSystem];
	UIImage *applyImage = [UIImage systemImageNamed:@"checkmark.square"];
	applyImage = [applyImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
	applyChangesButton.tintColor = [UIColor systemPinkColor];
	[applyChangesButton setImage:applyImage forState:UIControlStateNormal];
	[applyChangesButton addTarget:self action:@selector(applyChanges) forControlEvents:UIControlEventTouchUpInside];
	UIBarButtonItem *applyButtonItem = [[UIBarButtonItem alloc] initWithCustomView:applyChangesButton];
	self.navigationItem.rightBarButtonItems = @[applyButtonItem];
}

- (void)applyChanges {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"APPLY")
                                                                   message:TGLoc(@"APPLY_CHANGES")
                                                            preferredStyle:UIAlertControllerStyleAlert];

    UIAlertAction *okAction = [UIAlertAction actionWithTitle:TGLoc(@"OK")
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction * _Nonnull action) {
		[[UIApplication sharedApplication] performSelector:@selector(suspend)];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			exit(0);
		});
	}];

    [alert addAction:okAction];

    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:TGLoc(@"CANCEL")
                                                           style:UIAlertActionStyleCancel
                                                         handler:nil];
    [alert addAction:cancelAction];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIColor *)dynamicColorBW {
    static dispatch_once_t token;
    static UIColor *cached;
    dispatch_once(&token, ^{
        cached = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
            if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor whiteColor];
            } else {
                return [UIColor blackColor];
            }
        }];
    });
    return cached;
}

# pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.settingsSections ? self.settingsSections.count : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.settingsSections ? self.settingsSections[section].count
                                 : sizeof(TGMenuItems) / sizeof(TGMenuItems[0]);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.settingsSections.count < 2) return nil;
	switch (self.settingsSections[section].firstObject.section) {
		case GHOST_MODE:
		   return TGLoc(@"MENU_ACTIVITY_HEADER");
		case READ_RECEIPT:
		   return TGLoc(@"READ_RECEIPT_SECTION_HEADER");
		case MISC:
		   return nil;
		case FILE_FIXER:
		   return TGLoc(@"FILE_FIXER_SECTION_HEADER");
		case FAKE_LOCATION:
		   return TGLoc(@"FAKE_LOCATION_SECTION_HEADER");
		case LANGUAGE:
		   return TGLoc(@"LANGUAGE_SECTION_HEADER");
		case CREDITS:
		   return TGLoc(@"CREDITS_SECTION_HEADER");
		default:
		   return nil;
	}
	return nil;
}

- (UITableViewCell *)switchCellFromTableView:(UITableView *)tableView {
	UITableViewCell *switchCell = [tableView dequeueReusableCellWithIdentifier:@"switchCell"];
	if (!switchCell) {
		switchCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"switchCell"];
	}

	return switchCell;
}

- (UITableViewCell *)normalCellFromTableView:(UITableView *)tableView {
	UITableViewCell *normalCell = [tableView dequeueReusableCellWithIdentifier:@"normalCell"];
	if (!normalCell) {
		normalCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"normalCell"];
	}

	normalCell.accessoryType = UITableViewCellAccessoryNone;
	return normalCell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.settingsSections) {
        UITableViewCell *cell = [self normalCellFromTableView:tableView];
        cell.textLabel.text = TGLoc(TGMenuItems[indexPath.row].titleKey);
        cell.detailTextLabel.text = TGLoc(TGMenuItems[indexPath.row].subtitleKey);
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
        cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        cell.textLabel.adjustsFontForContentSizeCategory = YES;
        cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
        cell.imageView.image = [UIImage systemImageNamed:TGMenuItems[indexPath.row].icon];
        cell.imageView.tintColor = UIColor.systemPinkColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    NSIndexPath *visibleIndexPath = indexPath;
    indexPath = self.settingsSections[indexPath.section][indexPath.row];
	UITableViewCell *cell = nil;

	if (indexPath.section == 0) { // GHOST MOODE
		cell = [self switchCellFromTableView:tableView];
		cell.imageView.image = nil;

		if (indexPath.row == 0) {
			cell.textLabel.text = TGLoc(@"DISABLE_ONLINE_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_ONLINE_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 1) {
			cell.textLabel.text = TGLoc(@"DISABLE_TYPING_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_TYPING_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 2) {
			cell.textLabel.text = TGLoc(@"DISABLE_RECORDING_VIDEO_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_RECORDING_VIDEO_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 3) {
			cell.textLabel.text = TGLoc(@"DISABLE_UPLOADING_VIDEO_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_UPLOADING_VIDEO_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 4) {
			cell.textLabel.text = TGLoc(@"DISABLE_VC_MESSAGE_RECORDING_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_VC_MESSAGE_RECORDING_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 5) {
			cell.textLabel.text = TGLoc(@"DISABLE_VC_MESSAGE_UPLOADING_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_VC_MESSAGE_UPLOADING_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 6) {
			cell.textLabel.text = TGLoc(@"DISABLE_UPLOADING_PHOTO_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_UPLOADING_PHOTO_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 7) {
			cell.textLabel.text = TGLoc(@"DISABLE_UPLOADING_FILE_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_UPLOADING_FILE_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 8) {
			cell.textLabel.text = TGLoc(@"DISABLE_CHOOSING_LOCATION_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_CHOOSING_LOCATION_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 9) {
			cell.textLabel.text = TGLoc(@"DISABLE_CHOOSING_CONTACT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_CHOOSING_CONTACT_SUBTITLE");
		}
		else if (indexPath.row == 10) {
			cell.textLabel.text = TGLoc(@"DISABLE_PLAYING_GAME_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_PLAYING_GAME_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 11) {
			cell.textLabel.text = TGLoc(@"DISABLE_RECORDING_ROUND_VIDEO_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_RECORDING_ROUND_VIDEO_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 12) {
			cell.textLabel.text = TGLoc(@"DISABLE_UPLOADING_ROUND_VIDEO_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_UPLOADING_ROUND_VIDEO_STATUS_TITLE");
		}
		else if (indexPath.row == 13) {
			cell.textLabel.text = TGLoc(@"DISABLE_SPEAKING_IN_GROUP_CALL_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_SPEAKING_IN_GROUP_CALL_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 14) {
			cell.textLabel.text = TGLoc(@"DISABLE_CHOOSING_STICKER_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_CHOOSING_STICKER_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 15) {
			cell.textLabel.text = TGLoc(@"DISABLE_EMOJI_INTERACTION_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_EMOJI_INTERACTION_STATUS_SUBTITLE");
		}
		else if (indexPath.row == 16) {
			cell.textLabel.text = TGLoc(@"DISABLE_EMOJI_ACKNOWLEDGEMENT_STATUS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_EMOJI_ACKNOWLEDGEMENT_STATUS_SUBTITLE");
		}

		UISwitch *toggle = (UISwitch *)cell.accessoryView;
		if (!toggle || ![toggle isKindOfClass:[UISwitch class]]) {
			toggle = [[UISwitch alloc] init];
		}

		NSString *switchKey = [self switchKeyForIndexPath:indexPath];
		toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:switchKey];
		[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
		toggle.tag = 1000 + (indexPath.section *1000) + indexPath.row;
		cell.accessoryView = toggle;

		cell.textLabel.numberOfLines = 0;
		cell.detailTextLabel.numberOfLines = 0;
		return cell;

	}
	else if (indexPath.section == 1) { // Read Receipts
		cell = [self switchCellFromTableView:tableView];
		cell.imageView.image = nil;

		if (indexPath.row == 0) {
			cell.textLabel.text = TGLoc(@"DISABLE_MESSAGE_READ_RECEIPT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_MESSAGE_READ_RECEIPT_SUBTITLE");
            cell.detailTextLabel.text = [cell.detailTextLabel.text stringByAppendingFormat:@"\n%@", TGLoc(@"MANUAL_READ_HINT")];
            NSString *manualReadStatus = [[NSUserDefaults standardUserDefaults] stringForKey:@"TGExtraFEManualReadStatus"];
            if (manualReadStatus.length > 0) cell.detailTextLabel.text = [cell.detailTextLabel.text stringByAppendingFormat:@"\n%@: %@", TGLoc(@"MANUAL_READ_DIAGNOSTIC"), TGDiagnosticSummary(manualReadStatus, @"DIAGNOSTIC_LOG_AVAILABLE")];
		}
		else if (indexPath.row == 1) {
			cell.textLabel.text = TGLoc(@"DISABLE_STORY_READ_RECEIPT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_STORY_READ_RECEIPT_SUBTITLE");
		}

		UISwitch *toggle = (UISwitch *)cell.accessoryView;
		if (!toggle || ![toggle isKindOfClass:[UISwitch class]]) {
			toggle = [[UISwitch alloc] init];
		}

		NSString *switchKey = [self switchKeyForIndexPath:indexPath];
		toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:switchKey];
		[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
		toggle.tag = 1000 + (indexPath.section *1000) + indexPath.row;
		cell.accessoryView = toggle;

		cell.textLabel.numberOfLines = 0;
		cell.detailTextLabel.numberOfLines = 0;
		return cell;
	}
	else if (indexPath.section == 2) { // MISC
		if (indexPath.row == 3) {
			cell = [self normalCellFromTableView:tableView];
			cell.textLabel.text = TGLoc(@"RETAINED_ARCHIVE_TITLE");
			cell.detailTextLabel.text = TGLoc(@"RETAINED_ARCHIVE_SUBTITLE");
			cell.imageView.image = [UIImage systemImageNamed:@"tray.full"];
			cell.imageView.tintColor = UIColor.systemBlueColor;
			cell.accessoryView = nil;
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.numberOfLines = 0;
			return cell;
		}
		if (indexPath.row == 4) {
			cell = [self normalCellFromTableView:tableView];
			cell.textLabel.text = TGLoc(@"CLEAR_RETAINED_MESSAGES_TITLE");
			cell.detailTextLabel.text = TGLoc(@"CLEAR_RETAINED_MESSAGES_SUBTITLE");
			NSString *cleanupStatus = [TGExtraFEDeletedMessageCleaner statusForUI:self];
			if (cleanupStatus.length > 0) {
				cell.detailTextLabel.text = [cell.detailTextLabel.text
					stringByAppendingFormat:@"\n%@: %@", TGLoc(@"MANUAL_READ_DIAGNOSTIC"), cleanupStatus];
			}
			cell.imageView.image = [UIImage systemImageNamed:@"trash"];
			cell.imageView.tintColor = UIColor.systemRedColor;
			cell.accessoryView = nil;
			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.numberOfLines = 0;
			return cell;
		}
		cell = [self switchCellFromTableView:tableView];
		cell.imageView.image = nil;

		if (indexPath.row == 0) {
			cell.textLabel.text = TGLoc(@"DISABLE_ALL_ADS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"DISABLE_ALL_ADS_SUBTITLE");
			NSString *adStatus = [[NSUserDefaults standardUserDefaults] stringForKey:@"TGExtraFEAdsStatus"];
			if (adStatus.length > 0) {
				cell.detailTextLabel.text = [cell.detailTextLabel.text stringByAppendingFormat:@"\n%@: %@", TGLoc(@"MANUAL_READ_DIAGNOSTIC"), TGDiagnosticSummary(adStatus, @"ADS_BLOCKED_STATUS")];
			}
		}
		else if (indexPath.row == 1) {
			cell.textLabel.text = TGLoc(@"ENABLE_SAVING_PROTECTED_CONTENT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"ENABLE_SAVING_PROTECTED_CONTENT_SUBTITLE");
		}
		else if (indexPath.row == 2) {
			cell.textLabel.text = TGLoc(@"ANTI_REVOKE_TITLE");
			cell.detailTextLabel.text = TGLoc(@"ANTI_REVOKE_SUBTITLE");
		}
		else if (indexPath.row == 5) {
			cell.textLabel.text = TGLoc(@"ANTI_SELF_DESTRUCT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"ANTI_SELF_DESTRUCT_SUBTITLE");
		}
		else if (indexPath.row == 6) {
			cell.textLabel.text = TGLoc(@"ANTI_SCREENSHOT_TITLE");
			cell.detailTextLabel.text = TGLoc(@"ANTI_SCREENSHOT_SUBTITLE");
		}
		else if (indexPath.row == 7) {
			cell.textLabel.text = TGLoc(@"CONFIRM_CALLS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"CONFIRM_CALLS_SUBTITLE");
		}
		else if (indexPath.row == 8) {
			cell.textLabel.text = TGLoc(@"HIDE_STORIES_TITLE");
			cell.detailTextLabel.text = TGLoc(@"HIDE_STORIES_SUBTITLE");
		}
		else if (indexPath.row == 9) {
			cell.textLabel.text = TGLoc(@"AUTOMATIC_SCHEDULE_TITLE");
			NSString *subtitle = TGLoc(@"AUTOMATIC_SCHEDULE_SUBTITLE");
			NSString *status = [[NSUserDefaults standardUserDefaults] stringForKey:@"TGExtraFEAutomaticScheduleStatus"];
			NSString *networkStatus = [[NSUserDefaults standardUserDefaults] stringForKey:@"TGExtraFENetworkCompatibilityStatus"];
			if (networkStatus.length > 0) NSLog(@"[TGExtraFE Network] %@", networkStatus);
			NSArray<NSNumber *> *ids = [[NSUserDefaults standardUserDefaults] arrayForKey:@"TGExtraFEAutomaticScheduleRecentIds"];
			if (status.length > 0) {
				NSMutableString *details = [NSMutableString stringWithFormat:@"%@\n%@: %@", subtitle, TGLoc(@"MANUAL_READ_DIAGNOSTIC"), TGScheduleSummary(status)];
				if (ids.count > 0) {
					NSMutableArray<NSString *> *values = [NSMutableArray arrayWithCapacity:ids.count];
					for (NSNumber *value in ids) [values addObject:value.stringValue];
					if (![status hasPrefix:@"Programmazione nativa"] && ![status hasPrefix:@"Hook nativo"]) {
						[details appendFormat:@"\n%@: %@", TGLoc(@"RECENT_RPC"), [values componentsJoinedByString:@", "]];
					}
				}
				cell.detailTextLabel.text = details;
			} else {
				cell.detailTextLabel.text = subtitle;
			}
		}
		else if (indexPath.row == 10) {
			cell.textLabel.text = TGLoc(@"DEFAULT_SILENT_MESSAGES_TITLE");
			NSString *subtitle = TGLoc(@"DEFAULT_SILENT_MESSAGES_SUBTITLE");
			NSString *status = [[NSUserDefaults standardUserDefaults]
				stringForKey:@"TGExtraFEDefaultSilentStatus"];
			cell.detailTextLabel.text = status.length > 0
				? [NSString stringWithFormat:@"%@\n%@: %@", subtitle, TGLoc(@"MANUAL_READ_DIAGNOSTIC"), TGDiagnosticSummary(status, @"SILENT_APPLIED_STATUS")]
				: subtitle;
		}
		else if (indexPath.row == 11) {
			cell.textLabel.text = TGLoc(@"REVEAL_SPOILERS_TITLE");
			cell.detailTextLabel.text = TGLoc(@"REVEAL_SPOILERS_SUBTITLE");
		}

		UISwitch *toggle = (UISwitch *)cell.accessoryView;
		if (!toggle || ![toggle isKindOfClass:[UISwitch class]]) {
			toggle = [[UISwitch alloc] init];
		}

		NSString *switchKey = [self switchKeyForIndexPath:indexPath];
		toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:switchKey];
		[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
		toggle.tag = 1000 + (indexPath.section *1000) + indexPath.row;
		cell.accessoryView = toggle;

		cell.textLabel.numberOfLines = 0;
		cell.detailTextLabel.numberOfLines = 0;
		return cell;

	}
	if (indexPath.section == 3) { // File Picker Fix
		if (indexPath.row ==0) { //Enable File Picker Fix
			cell = [self switchCellFromTableView:tableView];

			cell.imageView.image = [UIImage systemImageNamed:@"folder.fill.badge.gear"];
			cell.imageView.tintColor = [self dynamicColorBW];
			cell.textLabel.text = TGLoc(@"FIX_FILE_PICKER_TITLE");
			cell.detailTextLabel.text = TGLoc(@"FIX_FILE_PICKER_SUBTITLE");

			UISwitch *toggle = (UISwitch *)cell.accessoryView;
			if (!toggle || ![toggle isKindOfClass:[UISwitch class]]) {
				toggle = [[UISwitch alloc] init];
			}

			NSString *switchKey = [self switchKeyForIndexPath:indexPath];
			toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:switchKey];
			[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
			toggle.tag = 1000 + (indexPath.section *1000) + indexPath.row;
			cell.accessoryView = toggle;

			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.numberOfLines = 0;
			return cell;
		}

		if (indexPath.row == 1) {
			cell = [self normalCellFromTableView:tableView];
			cell.imageView.image = nil;

		    cell.textLabel.text = TGLoc(@"CLEAR_FILE_PICKER_CACHE_TITLE");
		    cell.detailTextLabel.text = TGLoc(@"CLEAR_FILE_PICKER_CACHE_SUBTITLE");
		    cell.imageView.image = [UIImage systemImageNamed:@"trash"];
		    cell.imageView.tintColor = [UIColor redColor];

		    // Initially show a UIActivityIndicator
		    UIActivityIndicatorView *loadingIcon = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
		    [loadingIcon startAnimating];
		    cell.accessoryView = loadingIcon;

		    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
				if (!self.cacheSize) {
					self.cacheSize = [self sizeOfUglyFileFixDirectory];
				}

		        dispatch_async(dispatch_get_main_queue(), ^{
					UITableViewCell *currentCell = [tableView cellForRowAtIndexPath:visibleIndexPath];
					if (currentCell == cell) {
						UILabel *sizeLabel = [[UILabel alloc] init];
						sizeLabel.text = self.cacheSize;
						cell.accessoryView = sizeLabel;

						[sizeLabel sizeToFit];
					}
		        });
		    });

			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.numberOfLines = 0;
			return cell;
		}
	}

	if (indexPath.section == 4) { // Fake Location
		if (indexPath.row ==0) {
			cell = [self switchCellFromTableView:tableView];

			cell.imageView.image = [UIImage systemImageNamed:@"location.fill"];
			cell.imageView.tintColor = [self dynamicColorBW];
			cell.textLabel.text = TGLoc(@"ENABLE_FAKE_LOCATION_TITLE");
			cell.detailTextLabel.text = TGLoc(@"ENABLE_FAKE_LOCATION_SUBTITLE");

			UISwitch *toggle = (UISwitch *)cell.accessoryView;
			if (!toggle || ![toggle isKindOfClass:[UISwitch class]]) {
				toggle = [[UISwitch alloc] init];
			}

			NSString *switchKey = [self switchKeyForIndexPath:indexPath];
			toggle.on = [[NSUserDefaults standardUserDefaults] boolForKey:switchKey];
			[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
			toggle.tag = 1000 + (indexPath.section *1000) + indexPath.row;
			cell.accessoryView = toggle;
		}

		if (indexPath.row == 1) {
			cell = [self normalCellFromTableView:tableView];

			cell.imageView.image = [UIImage systemImageNamed:@"location.fill"];
			cell.imageView.tintColor = [self dynamicColorBW];
			cell.textLabel.text = TGLoc(@"SELECT_FAKE_LOCATION_TITLE");

			NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
			CGFloat savedLongitude = [defaults floatForKey:FAKE_LONGITUDE_KEY];
			CGFloat savedLatitude = [defaults floatForKey:FAKE_LATITUDE_KEY];

			NSString *savedCord = savedCord = [NSString stringWithFormat:@"lon :%f\nlat :%f", savedLongitude ? : 0, savedLatitude ? : 0];

			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.text = savedCord;
		}
		cell.detailTextLabel.numberOfLines = 0;
		return cell;
	}

	if (indexPath.section == 5) { // Language
		cell = [self normalCellFromTableView:tableView];
		if (indexPath.row == 0) {
			cell.textLabel.text = TGLoc(@"LANGUAGE_CHANGE");
			cell.detailTextLabel.text = @"";
			cell.imageView.image = [UIImage systemImageNamed:@"globe"];
			cell.imageView.tintColor = [self dynamicColorBW];
			cell.imageView.layer.cornerRadius = 40/8;
			cell.imageView.layer.masksToBounds = YES;
			cell.accessoryView = nil;

			cell.textLabel.numberOfLines = 0;
			cell.detailTextLabel.numberOfLines = 0;
			return cell;
		}
	}

	if (indexPath.section == 6) { // Credits
		cell = [self normalCellFromTableView:tableView];

		if (indexPath.row == 0) {
			cell.textLabel.text = @"Chocolate Fluffy (Dumb Whore)";
			cell.detailTextLabel.text = @"Developer";
			cell.detailTextLabel.textColor = [UIColor lightGrayColor];
			NSData *imageData = [[NSData alloc] initWithBase64EncodedString:CHOCOPNG options:NSDataBase64DecodingIgnoreUnknownCharacters];
			cell.imageView.image = [UIImage imageWithData:imageData scale:2.0];
			cell.imageView.layer.cornerRadius = 40/8;
			cell.imageView.layer.masksToBounds = YES;
			cell.accessoryView = nil;

		}
		if (indexPath.row == 1) {
			cell.textLabel.text = @"TheWinner02";
			cell.detailTextLabel.text = @"Forker";
			cell.detailTextLabel.textColor = [UIColor lightGrayColor];
			NSData *imageData = [[NSData alloc] initWithBase64EncodedString:TW02PNG options:NSDataBase64DecodingIgnoreUnknownCharacters];
			cell.imageView.image = [UIImage imageWithData:imageData scale:2.0];
			cell.imageView.layer.cornerRadius = 40/8;
			cell.imageView.layer.masksToBounds = YES;
			cell.accessoryView = nil;

		}
		else if (indexPath.row == 2) {
			cell.textLabel.text = TGLoc(@"DISCLAIMER");
			cell.detailTextLabel.text = @"A note from whore";
			cell.imageView.image = [UIImage systemImageNamed:@"note.text"];
			cell.imageView.tintColor = [self dynamicColorBW];
			cell.accessoryView = nil;
			cell.detailTextLabel.textColor = [UIColor lightGrayColor];
		}
		cell.textLabel.numberOfLines = 0;
		cell.detailTextLabel.numberOfLines = 0;
		return cell;
	}

    return cell;
}

# pragma mark - UITableViewDelegate

- (void)openMenuCategory:(TGMenuCategory)category {
    TGExtraFE *submenu = [TGExtraFE new];
    submenu.categoryTitleKey = TGMenuItems[category].titleKey;
    switch (category) {
        case TGMenuPrivacy:
            submenu.settingsSections = @[TGSettingsRows(GHOST_MODE, 0, 17), TGSettingsRows(READ_RECEIPT, 0, 2)];
            break;
        case TGMenuMessages:
            submenu.settingsSections = @[
                TGSettingsRows(MISC, 9, 3),
                [TGSettingsRows(MISC, 1, 1) arrayByAddingObjectsFromArray:TGSettingsRows(MISC, 5, 2)]
            ];
            break;
        case TGMenuDeleted:
            submenu.settingsSections = @[TGSettingsRows(MISC, 2, 3)];
            [TGExtraFEDeletedMessageCleaner copyUIBindingFrom:self toUI:submenu];
            break;
        case TGMenuInterface:
            submenu.settingsSections = @[[TGSettingsRows(MISC, 0, 1) arrayByAddingObjectsFromArray:TGSettingsRows(MISC, 8, 1)]];
            break;
        case TGMenuTools:
            submenu.settingsSections = @[TGSettingsRows(MISC, 7, 1), TGSettingsRows(FILE_FIXER, 0, 2),
                                         TGSettingsRows(FAKE_LOCATION, 0, 2), TGSettingsRows(LANGUAGE, 0, 1)];
            break;
        case TGMenuAbout:
            submenu.settingsSections = @[TGSettingsRows(CREDITS, 0, 3)];
            break;
    }
    [self.navigationController pushViewController:submenu animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.settingsSections) {
        [self openMenuCategory:(TGMenuCategory)indexPath.row];
        return;
    }
    indexPath = self.settingsSections[indexPath.section][indexPath.row];
	if (indexPath.section == MISC && indexPath.row == 3) {
		NSMutableDictionary *strings = [NSMutableDictionary dictionary];
		NSDictionary *keys = @{@"title": @"RETAINED_ARCHIVE_TITLE", @"empty": @"RETAINED_ARCHIVE_EMPTY",
			@"loading": @"RETAINED_ARCHIVE_LOADING", @"account": @"RETAINED_ARCHIVE_ACCOUNT",
			@"unknown": @"RETAINED_ARCHIVE_UNKNOWN", @"chat": @"RETAINED_ARCHIVE_CHAT",
			@"topic": @"RETAINED_ARCHIVE_TOPIC", @"count": @"RETAINED_ARCHIVE_COUNT",
			@"missingCount": @"RETAINED_ARCHIVE_MISSING_COUNT", @"note": @"RETAINED_ARCHIVE_NOTE",
			@"unavailable": @"RETAINED_ARCHIVE_UNAVAILABLE", @"text": @"RETAINED_ARCHIVE_TEXT",
			@"photo": @"RETAINED_ARCHIVE_PHOTO", @"video": @"RETAINED_ARCHIVE_VIDEO",
			@"audio": @"RETAINED_ARCHIVE_AUDIO", @"file": @"RETAINED_ARCHIVE_FILE",
			@"contact": @"RETAINED_ARCHIVE_CONTACT", @"location": @"RETAINED_ARCHIVE_LOCATION",
			@"poll": @"RETAINED_ARCHIVE_POLL", @"sticker": @"RETAINED_ARCHIVE_STICKER",
			@"attachment": @"RETAINED_ARCHIVE_ATTACHMENT", @"showRecords": @"RETAINED_ARCHIVE_SHOW_RECORDS",
			@"noReadable": @"RETAINED_ARCHIVE_NO_READABLE", @"hidden": @"RETAINED_ARCHIVE_HIDDEN",
			@"registryOnly": @"RETAINED_ARCHIVE_REGISTRY_ONLY", @"countOne": @"RETAINED_ARCHIVE_COUNT_ONE",
			@"missingCountOne": @"RETAINED_ARCHIVE_MISSING_COUNT_ONE", @"cleanChat": @"RETAINED_ARCHIVE_CLEAN_CHAT",
			@"cleanConfirm": @"RETAINED_ARCHIVE_CLEAN_CONFIRM", @"cleanResult": @"RETAINED_ARCHIVE_CLEAN_RESULT",
			@"cleanRemaining": @"RETAINED_ARCHIVE_CLEAN_REMAINING", @"cleanFailed": @"RETAINED_ARCHIVE_CLEAN_FAILED",
			@"cleanUnknown": @"RETAINED_ARCHIVE_CLEAN_UNKNOWN", @"cleanEmpty": @"RETAINED_ARCHIVE_CLEAN_EMPTY",
			@"ok": @"OK", @"cancel": @"CANCEL"};
		for (NSString *key in keys) strings[key] = TGLoc(keys[key]);
		[TGExtraFERetainedArchiveController presentFromUI:self strings:strings];
		return;
	}
	if (indexPath.section == MISC && indexPath.row == 4) {
		[self clearRetainedMessages];
		return;
	}

	if (indexPath.section == FILE_FIXER) { // File Picker Fix
		if (indexPath.row == 1) {
			[self clearFilePickerFixCache];
		}
	}

	if (indexPath.section == FAKE_LOCATION) { // Fake Location
		if (indexPath.row == 1) {
			[self showLocationSelector];
		}
	}

	if (indexPath.section == LANGUAGE) { // Language
		if (indexPath.row == 0) {
			[self showLanguageSelector];
		}
	}

    if (indexPath.section == CREDITS) {
		if (indexPath.row == 0) {
			NSString *base64String = @"aHR0cHM6Ly90Lm1lL3VsdGltYXRlUG9pc29u";
	        NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:base64String options:0];
	        NSString *decodedURL = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];

	        NSURL *url = [NSURL URLWithString:decodedURL];
	        if ([[UIApplication sharedApplication] canOpenURL:url]) {
	            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
	        }
		}
		else if (indexPath.row == 1) {
			NSString *base64String = @"aHR0cHM6Ly90Lm1lL3R3MDJjbG91ZA==";
	        NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:base64String options:0];
	        NSString *decodedURL = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];

	        NSURL *url = [NSURL URLWithString:decodedURL];
	        if ([[UIApplication sharedApplication] canOpenURL:url]) {
	            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
	        }
		}
		else if (indexPath.row == 2) {
		    [self showDisclaimer];
		}
    }
}

- (void)switchChanged:(UISwitch *)sender {
    NSInteger adjustedTag = sender.tag - 1000;
    NSInteger section = adjustedTag / 1000;
    NSInteger row = adjustedTag % 1000;

    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:row inSection:section];
    NSString *switchKey = [self switchKeyForIndexPath:indexPath];

    if (switchKey) {
        [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:switchKey];
        if ([switchKey isEqualToString:kDisableMessageReadReceipt]) {
            [TGExtraFEManualReadController refreshButtons];
        }
        if ([switchKey isEqualToString:kHideStories]) {
            TGExtraFERefreshStoryVisibility();
        }
        if ([switchKey isEqualToString:kRevealSpoilers]) {
            [TGExtraFESpoilerController refresh];
        }
    }
}

- (NSString *)switchKeyForIndexPath:(NSIndexPath *)indexPath {
    switch (indexPath.section) {
        case 0:
            switch (indexPath.row) {
                case 0: return kDisableOnlineStatus;
                case 1: return kDisableTypingStatus;
                case 2: return kDisableRecordingVideoStatus;
                case 3: return kDisableUploadingVideoStatus;
                case 4: return kDisableRecordingVoiceStatus;
                case 5: return kDisableUploadingVoiceStatus;
                case 6: return kDisableUploadingPhotoStatus;
                case 7: return kDisableUploadingFileStatus;
                case 8: return kDisableChoosingLocationStatus;
                case 9: return kDisableChoosingContactStatus;
                case 10: return kDisablePlayingGameStatus;
                case 11: return kDisableRecordingRoundVideoStatus;
                case 12: return kDisableUploadingRoundVideoStatus;
                case 13: return kDisableSpeakingInGroupCallStatus;
                case 14: return kDisableChoosingStickerStatus;
                case 15: return kDisableEmojiInteractionStatus;
                case 16: return kDisableEmojiAcknowledgementStatus;
                default: return nil;
            }
        case 1:
            switch (indexPath.row) {
                case 0: return kDisableMessageReadReceipt;
                case 1: return kDisableStoriesReadReceipt;
                default: return nil;
            }
        case 2:
            switch (indexPath.row) {
                case 0: return kDisableAllAds;
                case 1: return kDisableForwardRestriction;
                case 2: return kAntiRevoke;
                case 5: return kAntiSelfDestruct;
                case 6: return kDisableScreenshotNotification;
                case 7: return kConfirmCalls;
                case 8: return kHideStories;
                case 9: return kAutomaticSchedule;
                case 10: return kDefaultSilentMessages;
                case 11: return kRevealSpoilers;
                default: return nil;
            }
        case 3:
            switch (indexPath.row) {
                case 0: return FILE_PICKER_FIX_KEY;
                default: return nil;
            }
        case 4:
            switch (indexPath.row) {
                case 0: return FAKE_LOCATION_ENABLED_KEY;
                default: return nil;
            }
        default:
            return nil;
    }
}

- (NSString *)sizeOfUglyFileFixDirectory {
    unsigned long long totalSize = 0;
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSString *directory in @[FILE_PICKER_PATH, LEGACY_FILE_PICKER_PATH]) {
        NSString *cachePath = [NSTemporaryDirectory() stringByAppendingPathComponent:directory];
        for (NSString *path in [fileManager subpathsAtPath:cachePath]) {
            NSString *fullPath = [cachePath stringByAppendingPathComponent:path];
            BOOL isDirectory = NO;
            if ([fileManager fileExistsAtPath:fullPath isDirectory:&isDirectory] && !isDirectory) {
                NSDictionary *attributes = [fileManager attributesOfItemAtPath:fullPath error:nil];
                totalSize += [attributes fileSize];
            }
        }
    }

    // Format the size into MB or GB
    NSString *formattedSize;
    if (totalSize >= 1024 * 1024 * 1024) { // if the size is >= 1GB
        formattedSize = [NSString stringWithFormat:@"%.2f GB", totalSize / (1024.0 * 1024.0 * 1024.0)];
    } else {
        formattedSize = [NSString stringWithFormat:@"%.2f MB", totalSize / (1024.0 * 1024.0)];
    }
	return formattedSize;
}

- (void)showDisclaimer {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"DISCLAIMER")
		              message:TGLoc(@"AUTHOR_MESSAGE")
		       preferredStyle:UIAlertControllerStyleAlert];

    UIAlertAction *okAction = [UIAlertAction actionWithTitle:TGLoc(@"OK")
                                                       style:UIAlertActionStyleDefault
                                                     handler:nil];

    [alert addAction:okAction];

    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showLanguageSelector {
	LanguageSelector *ui = [LanguageSelector new];
	UINavigationController *navVC = [[UINavigationController alloc] initWithRootViewController:ui];
	[self presentViewController:navVC animated:YES completion:nil];
}

- (void)showLocationSelector {
	LocationSelector *ui = [LocationSelector new];
	UINavigationController *navVC = [[UINavigationController alloc] initWithRootViewController:ui];
	[self presentViewController:navVC animated:YES completion:nil];
}

- (void)clearRetainedMessages {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"CLEAR_RETAINED_MESSAGES_TITLE")
        message:TGLoc(@"CLEAR_RETAINED_MESSAGES_CONFIRM") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"CLEAR_RETAINED_MESSAGES_TITLE")
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        [TGExtraFEDeletedMessageCleaner clearForUI:self completion:^(NSInteger removed, NSInteger unresolved, NSString *error) {
            NSString *message = error ?: [NSString stringWithFormat:TGLoc(@"CLEAR_RETAINED_MESSAGES_RESULT"), (long)removed];
            if (!error && unresolved > 0) {
                message = [message stringByAppendingFormat:@"\n\n%@", TGLoc(@"CLEAR_RETAINED_MESSAGES_LEGACY")];
            }
            UIAlertController *result = [UIAlertController alertControllerWithTitle:TGLoc(@"CLEAR_RETAINED_MESSAGES_TITLE")
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:TGLoc(@"OK") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:result animated:YES completion:nil];
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clearFilePickerFixCache {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"CACHE_CLEAR_WARNING_TITLE")
                                                                   message:TGLoc(@"CACHE_CLEAR_WARNING_MESSAGE")
                                                            preferredStyle:UIAlertControllerStyleAlert];

    UIAlertAction *okAction = [UIAlertAction actionWithTitle:TGLoc(@"OK")
                                                       style:UIAlertActionStyleDestructive
                                                     handler:^(UIAlertAction *action) {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        for (NSString *directory in @[FILE_PICKER_PATH, LEGACY_FILE_PICKER_PATH]) {
            NSString *cachePath = [NSTemporaryDirectory() stringByAppendingPathComponent:directory];
            NSError *error = nil;
            if ([fileManager fileExistsAtPath:cachePath] && ![fileManager removeItemAtPath:cachePath error:&error]) {
                NSLog(@"Failed to remove cache directory: %@", error.localizedDescription);
            }
        }

		self.cacheSize = @"Cleared";

        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadSettingsSection:FILE_FIXER];
        });
    }];

    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:TGLoc(@"CANCEL")
                                                           style:UIAlertActionStyleCancel
                                                         handler:nil];

    [alert addAction:cancelAction];
    [alert addAction:okAction];

    [self presentViewController:alert animated:YES completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:@"LanguageChangedNotification" object:nil];

	[[NSNotificationCenter defaultCenter] removeObserver:self name:@"TGExtraFElocationChanged" object:nil];

}

@end
