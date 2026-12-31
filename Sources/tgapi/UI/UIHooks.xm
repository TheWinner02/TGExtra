#import <UIKit/UIKit.h>
#import "Headers.h"
#import "../Headers.h"
#import "../Logger/Logger.h"
#import <objc/runtime.h>

#define kMessageDeletedNotification @"TGExtraFEMessageDeletedRealtime"
#define kAutomaticScheduleDidEnqueueNotification @"TGExtraFEAutomaticScheduleDidEnqueue"
#define kDeletedMessageIconTag 8898
static char TGExtraFEHiddenAdViewStateKey;
static char TGExtraFEHiddenStoryViewStateKey;
static NSHashTable<UIView *> *TGExtraFEStoryViews;

static void TGExtraFEApplyStoryVisibility(UIView *view, NSString *className) {
    if (!view || ![NSThread isMainThread]) return;
    NSDictionary *state = objc_getAssociatedObject(view, &TGExtraFEHiddenStoryViewStateKey);
    if (!state && [className rangeOfString:@"Story"].location == NSNotFound) return;
    // An ASDisplayNode's backing UIView has a generic name; keep its owner's
    // classification when UIKit lays out that same view separately.
    if (state && [className containsString:@"ASDisplayView"]) className = state[@"class"];
    BOOL matches = [TGExtraFEStoryFilter isStoryDecorationClass:className];
    if (!matches && !state) return;
    BOOL inViewer = NO;
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        NSString *name = NSStringFromClass(ancestor.class);
        if ([name containsString:@"StoryContainer"] || [name containsString:@"StoryItemSet"]) {
            inViewer = YES;
            break;
        }
    }
    BOOL shouldHide = matches && !inViewer &&
        [[NSUserDefaults standardUserDefaults] boolForKey:kHideStories];
    if (shouldHide) {
        if (!TGExtraFEStoryViews) TGExtraFEStoryViews = [NSHashTable weakObjectsHashTable];
        [TGExtraFEStoryViews addObject:view];
        if (!state) {
            objc_setAssociatedObject(view, &TGExtraFEHiddenStoryViewStateKey,
                @{@"hidden": @(view.hidden), @"alpha": @(view.alpha),
                  @"accessibility": @(view.accessibilityElementsHidden),
                  @"interaction": @(view.userInteractionEnabled), @"class": className},
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!view.hidden) view.hidden = YES;
        if (view.alpha != 0.0) view.alpha = 0.0;
        view.accessibilityElementsHidden = YES;
        view.userInteractionEnabled = NO;
    } else if (state) {
        view.hidden = [state[@"hidden"] boolValue];
        view.alpha = [state[@"alpha"] doubleValue];
        view.accessibilityElementsHidden = [state[@"accessibility"] boolValue];
        view.userInteractionEnabled = [state[@"interaction"] boolValue];
        objc_setAssociatedObject(view, &TGExtraFEHiddenStoryViewStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void TGExtraFERefreshStoryVisibility(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ TGExtraFERefreshStoryVisibility(); });
        return;
    }
    // Include detached views so turning the option off also restores cached cells.
    for (UIView *view in TGExtraFEStoryViews.allObjects) {
        NSDictionary *state = objc_getAssociatedObject(view, &TGExtraFEHiddenStoryViewStateKey);
        TGExtraFEApplyStoryVisibility(view, state[@"class"] ?: NSStringFromClass(view.class));
    }
    NSMutableArray<UIView *> *pending = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            [pending addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    UIWindow *keyWindow = UIApplication.sharedApplication.keyWindow;
    if (keyWindow && ![pending containsObject:keyWindow]) [pending addObject:keyWindow];
    for (NSUInteger index = 0; index < pending.count; index++) {
        UIView *view = pending[index];
        TGExtraFEApplyStoryVisibility(view, NSStringFromClass(view.class));
        [pending addObjectsFromArray:view.subviews];
    }
}

%hook UIView
- (void)layoutSubviews {
    %orig;
    TGExtraFEApplyStoryVisibility(self, NSStringFromClass(self.class));
}
- (void)didMoveToWindow {
    %orig;
    TGExtraFEApplyStoryVisibility(self, NSStringFromClass(self.class));
}
%end

// Menu Open
@interface ASDisplayNode : NSObject
@property (atomic, assign, readonly) UIView *view;
@property (atomic, copy, readonly) NSArray *subnodes;
@property (atomic, copy, readwrite) NSString *accessibilityLabel;
- (void)setNeedsLayout;
@end

@interface ASControlNode : ASDisplayNode
- (void)sendActionsForControlEvents:(NSUInteger)controlEvents withEvent:(UIEvent *)event;
@end

// Telegram has used both of these class names across recent builds.
%hook _TtC10TelegramUI29ChatPresentationInterfaceState
- (BOOL)copyProtectionEnabled {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) return NO;
    return %orig;
}
%end

%hook _TtC30ChatPresentationInterfaceState30ChatPresentationInterfaceState
- (BOOL)copyProtectionEnabled {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) return NO;
    return %orig;
}
%end

%hook _TtC7Postbox7Message
- (BOOL)isCopyProtected {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) return NO;
    return %orig;
}
- (id)adAttribute {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableAllAds]) return nil;
    return %orig;
}
%end

%hook ChatMessageItem
- (BOOL)noForwards {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) return NO;
    return %orig;
}
%end

%hook ApiChat
- (BOOL)noForwards {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableForwardRestriction]) return NO;
    return %orig;
}
%end

static ThreeFingerGestureHandler *gestureHandler = nil;
static __weak TGLocalization *TGLocalizationShared = nil;

%hook TGLocalization

- (id)initWithVersion:(int)a code:(id)b dict:(id)c isActive:(BOOL)d {
    TGLocalization *instance = %orig;
    if (a != 96929692 && instance) {
        TGLocalizationShared = instance;
    }
    return instance;
}

%end

static void TGExtraFEShowMenu(UIWindow *window) {
    UIViewController *presenter = window.rootViewController;
    for (UIViewController *controller = presenter; controller; controller = controller.presentedViewController) {
        if ([controller isKindOfClass:UINavigationController.class] &&
            [((UINavigationController *)controller).viewControllers.firstObject isKindOfClass:TGExtraFE.class]) return;
        presenter = controller;
    }
    if (!presenter.viewIfLoaded.window || presenter.isBeingDismissed ||
        [presenter isKindOfClass:UIAlertController.class]) return;

    TGExtraFE *ui = [TGExtraFE new];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:ui];
    [TGExtraFEDeletedMessageCleaner bindUI:ui presenter:presenter];
    [presenter presentViewController:navigation animated:YES completion:nil];
}

static BOOL TGExtraFEIsChatsLabel(NSString *label) {
    if (label.length == 0) return NO;
    NSString *localized = [TGLocalizationShared get:@"DialogList.TabTitle"];
    if (localized.length > 0 && ![localized isEqualToString:@"DialogList.TabTitle"] &&
        [label isEqualToString:localized]) {
        return YES;
    }
    return [label isEqualToString:@"Chats"] || [label isEqualToString:@"Chat"];
}

@interface TGExtraFEChatsTapGesture : UITapGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic) BOOL usesAccessibilityFrames;
@end

@implementation TGExtraFEChatsTapGesture
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (!self.usesAccessibilityFrames) return YES;
    CGPoint point = [touch locationInView:self.view];
    for (id item in self.view.accessibilityElements) {
        if ([item isKindOfClass:UIAccessibilityElement.class]) {
            UIAccessibilityElement *element = item;
            if (TGExtraFEIsChatsLabel(element.accessibilityLabel) &&
                CGRectContainsPoint(element.accessibilityFrameInContainerSpace, point)) return YES;
        }
    }
    return NO;
}

- (void)openMenu {
    if (self.state != UIGestureRecognizerStateRecognized || !self.view.window) return;
    UIWindow *window = self.view.window;
    dispatch_async(dispatch_get_main_queue(), ^{ TGExtraFEShowMenu(window); });
}
@end

static void TGExtraFEInstallChatsTap(UIView *view, BOOL usesAccessibilityFrames) {
    if (!view) return;
    for (UIGestureRecognizer *existing in view.gestureRecognizers) {
        if ([existing isKindOfClass:TGExtraFEChatsTapGesture.class]) return;
    }
    TGExtraFEChatsTapGesture *gesture = [TGExtraFEChatsTapGesture new];
    gesture.usesAccessibilityFrames = usesAccessibilityFrames;
    gesture.delegate = gesture;
    gesture.numberOfTapsRequired = 5;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesBegan = NO;
    gesture.delaysTouchesEnded = NO;
    [gesture addTarget:gesture action:@selector(openMenu)];
    [view addGestureRecognizer:gesture];
}

static NSHashTable<ASDisplayNode *> *TGExtraFEActiveMessageNodes = nil;

static void TGExtraFEEnsureActiveMessageNodes(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        TGExtraFEActiveMessageNodes = [NSHashTable weakObjectsHashTable];
    });
}

static ASDisplayNode *TGExtraFEFindNodeByClassNamePrefix(ASDisplayNode *node, NSString *prefix) {
    if (!node) return nil;
    if ([NSStringFromClass([node class]) containsString:prefix]) return node;

    for (ASDisplayNode *child in node.subnodes) {
        ASDisplayNode *result = TGExtraFEFindNodeByClassNamePrefix(child, prefix);
        if (result) return result;
    }
    return nil;
}

static UIView *TGExtraFEFindFirstResponder(UIView *view) {
    if (view.isFirstResponder) return view;
    for (UIView *subview in view.subviews) {
        UIView *result = TGExtraFEFindFirstResponder(subview);
        if (result) return result;
    }
    return nil;
}

static BOOL TGExtraFEIsMediaComposerController(UIViewController *controller) {
    if (!controller) return NO;
    NSString *className = NSStringFromClass([controller class]);
    NSArray<NSString *> *markers = @[
        @"AttachmentController",
        @"AttachmentFileController",
        @"MediaPicker",
        @"MediaEditor",
        @"GalleryController"
    ];
    for (NSString *marker in markers) {
        if ([className containsString:marker]) return YES;
    }

    if ([controller isKindOfClass:[UINavigationController class]]) {
        return TGExtraFEIsMediaComposerController(
            ((UINavigationController *)controller).topViewController
        );
    }
    return NO;
}

static void TGExtraFEFinishAutomaticScheduleUI(void) {
    UIWindow *window = UIApplication.sharedApplication.keyWindow;
    if (!window) return;

    UIView *responder = TGExtraFEFindFirstResponder(window);
    if ([responder isKindOfClass:[UITextView class]]) {
        UITextView *textView = (UITextView *)responder;
        UITextPosition *start = textView.beginningOfDocument;
        UITextPosition *end = textView.endOfDocument;
        UITextRange *range = [textView textRangeFromPosition:start toPosition:end];
        if (range) [textView replaceRange:range withText:@""];
        [[NSNotificationCenter defaultCenter]
            postNotificationName:UITextViewTextDidChangeNotification
                          object:textView];
        id<UITextViewDelegate> delegate = textView.delegate;
        if ([delegate respondsToSelector:@selector(textViewDidChange:)]) {
            [delegate textViewDidChange:textView];
        }
    } else if ([responder isKindOfClass:[UITextField class]]) {
        UITextField *textField = (UITextField *)responder;
        textField.text = @"";
        [textField sendActionsForControlEvents:UIControlEventEditingChanged];
    }

    UIViewController *controller = window.rootViewController;
    UIViewController *mediaController = nil;
    while (controller.presentedViewController) {
        controller = controller.presentedViewController;
        if (TGExtraFEIsMediaComposerController(controller)) {
            mediaController = controller;
        }
    }
    if (mediaController) {
        [mediaController dismissViewControllerAnimated:YES completion:nil];
    }
}

@interface TGExtraFEAntiRevokeUpdater : NSObject
+ (instancetype)shared;
@end

@implementation TGExtraFEAntiRevokeUpdater

+ (instancetype)shared {
    static TGExtraFEAntiRevokeUpdater *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [TGExtraFEAntiRevokeUpdater new];
        TGExtraFEEnsureActiveMessageNodes();
        [[NSNotificationCenter defaultCenter] addObserver:instance
                                                 selector:@selector(handleDeleted:)
                                                     name:kMessageDeletedNotification
                                                   object:nil];
    });
    return instance;
}

- (void)handleDeleted:(NSNotification *)notification {
    NSArray<NSNumber *> *deletedIds = notification.userInfo[@"ids"];
    if (deletedIds.count == 0) return;
    [TLParser rememberDeletedMessageIds:deletedIds];

    NSHashTable<ASDisplayNode *> *nodes = nil;
    @synchronized (TGExtraFEActiveMessageNodes) {
        nodes = [TGExtraFEActiveMessageNodes copy];
    }

    for (ASDisplayNode *node in nodes) {
        NSNumber *messageId = [TLParser getMessageIdFromNode:node];
        if (messageId && [deletedIds containsObject:messageId]) {
            [node setNeedsLayout];
            [node.view setNeedsLayout];
        }
    }
}

@end

@implementation ThreeFingerGestureHandler
- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIView *view = gesture.view;
    TGExtraFEShowMenu([view isKindOfClass:UIWindow.class] ? (UIWindow *)view : view.window);
}
@end

%hook ASDisplayNode

- (void)didEnterVisibleState {
    %orig;
    NSString *name = NSStringFromClass(self.class);
    if ([name hasSuffix:@"ChatMessageInteractiveMediaNode"]) {
        [TGExtraFESpoilerController updateNode:self];
    }
}

- (void)layout {
    %orig;

    NSString *className = NSStringFromClass([self class]);
    if ([className hasSuffix:@"ChatMessageInteractiveMediaNode"]) {
        [TGExtraFESpoilerController updateNode:self];
    }
    BOOL isMessageNode = [className containsString:@"ChatMessage"] &&
        [className containsString:@"ItemNode"];
    BOOL hideAdvertisement = NO;
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kDisableAllAds]) {
        @try {
            hideAdvertisement = [className containsString:@"ChatSponsoredMessage"] ||
                [className containsString:@"ChatChannelAdItemNode"] ||
                [className containsString:@"ChatAdPanelNode"] ||
                (isMessageNode && [TGExtraFEAdFilter nodeIsAdvertisement:self]);
        } @catch (NSException *exception) {
            customLog2(@"TGExtraFE ad UI hook exception: %@", exception);
        }
    }

    NSDictionary *adState = objc_getAssociatedObject(self.view, &TGExtraFEHiddenAdViewStateKey);
    if (hideAdvertisement) {
        if (!adState) {
            objc_setAssociatedObject(self.view, &TGExtraFEHiddenAdViewStateKey,
                @{@"hidden": @(self.view.hidden), @"alpha": @(self.view.alpha),
                  @"accessibility": @(self.view.accessibilityElementsHidden)},
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        self.view.hidden = YES;
        self.view.alpha = 0.0;
        self.view.accessibilityElementsHidden = YES;
        [[NSUserDefaults standardUserDefaults] setObject:@"Inserzione riconosciuta e nascosta nella chat"
            forKey:@"TGExtraFEAdsStatus"];
        return;
    } else if (adState) {
        // Restore only state changed by us when the cell is reused or the switch is off.
        self.view.hidden = [adState[@"hidden"] boolValue];
        self.view.alpha = [adState[@"alpha"] doubleValue];
        self.view.accessibilityElementsHidden = [adState[@"accessibility"] boolValue];
        objc_setAssociatedObject(self.view, &TGExtraFEHiddenAdViewStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    TGExtraFEApplyStoryVisibility(self.view, className);

    if (![className containsString:@"ChatMessage"] ||
        ![className containsString:@"ItemNode"]) {
        return;
    }

    TGExtraFEEnsureActiveMessageNodes();
    BOOL isDeleted = [TGExtraFEDeletedMessageCleaner registerNode:self];
    @synchronized (TGExtraFEActiveMessageNodes) {
        [TGExtraFEActiveMessageNodes addObject:self];
    }

    UIImageView *icon = (UIImageView *)[self.view viewWithTag:kDeletedMessageIconTag];

    if (!isDeleted) {
        icon.hidden = YES;
        return;
    }

    if (!icon) {
        icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"trash.fill"]];
        icon.tag = kDeletedMessageIconTag;
        icon.tintColor = [UIColor systemRedColor];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [self.view addSubview:icon];
    }

    ASDisplayNode *statusNode = TGExtraFEFindNodeByClassNamePrefix(self, @"ChatMessageDateAndStatusNode");
    if (statusNode.view) {
        CGRect statusFrame = [self.view convertRect:statusNode.view.bounds fromView:statusNode.view];
        icon.frame = CGRectMake(statusFrame.origin.x - 18.0,
                                statusFrame.origin.y + (statusFrame.size.height - 14.0) / 2.0,
                                14.0,
                                14.0);
        icon.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin |
                                UIViewAutoresizingFlexibleBottomMargin;
    } else {
        icon.frame = CGRectMake(MAX(0.0, self.view.bounds.size.width - 38.0),
                                MAX(0.0, self.view.bounds.size.height - 32.0),
                                16.0,
                                16.0);
        icon.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                UIViewAutoresizingFlexibleTopMargin;
    }

    icon.hidden = NO;
    [self.view bringSubviewToFront:icon];
}

%end

%hook ASControlNode

- (void)sendActionsForControlEvents:(NSUInteger)controlEvents withEvent:(UIEvent *)event {
    if (controlEvents == (1 << 4) &&
        [[NSUserDefaults standardUserDefaults] boolForKey:kConfirmCalls]) {
        NSString *label = [(id)self accessibilityLabel];
        NSString *lower = label.lowercaseString;
        NSSet *audioLabels = [NSSet setWithArray:@[
            @"call", @"phone", @"chiama", @"chiamata", @"appel",
            @"llamar", @"anrufen", @"позвонить", @"звонок"
        ]];
        NSSet *videoLabels = [NSSet setWithArray:@[
            @"video", @"video call", @"videochiamata", @"appel vidéo",
            @"videollamada", @"videoanruf", @"видео", @"видеозвонок"
        ]];
        BOOL isAudio = lower.length > 0 && [audioLabels containsObject:lower];
        BOOL isVideo = lower.length > 0 && [videoLabels containsObject:lower];

        if (isAudio || isVideo) {
            UIWindow *window = UIApplication.sharedApplication.keyWindow;
            UIViewController *controller = window.rootViewController;
            while (controller.presentedViewController) {
                controller = controller.presentedViewController;
            }

            if (controller) {
                NSString *title = [TGExtraFELocalization localizedStringForKey:
                    isVideo ? @"CONFIRM_VIDEO_CALL" : @"CONFIRM_AUDIO_CALL"];
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:title
                                     message:nil
                              preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:[TGExtraFELocalization localizedStringForKey:@"CANCEL"]
                                                          style:UIAlertActionStyleCancel
                                                        handler:nil]];
                [alert addAction:[UIAlertAction actionWithTitle:[TGExtraFELocalization localizedStringForKey:@"CALL_ACTION"]
                                                          style:UIAlertActionStyleDefault
                                                        handler:^(__unused UIAlertAction *action) {
                    %orig(controlEvents, event);
                }]];
                [controller presentViewController:alert animated:YES completion:nil];
                return;
            }
        }
    }
    %orig;
}

%end

%hook TabBarNode

- (void)didEnterHierarchy {
    %orig;
    for (ASDisplayNode *child in ((ASDisplayNode *)self).subnodes) {
        if (TGExtraFEIsChatsLabel(child.accessibilityLabel)) TGExtraFEInstallChatsTap(child.view, NO);
    }
}

%end

%group TGExtraFEComponentTabBar
%hook TGExtraFETabBarComponentView
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (view.window) TGExtraFEInstallChatsTap(view, YES);
}
%end
%end

static char TGExtraFESettingsMenuButtonKey;

@interface TGExtraFEHostNodeStyle : NSObject
@property (nonatomic) CGSize preferredSize;
@end

@interface ASDisplayNode (TGExtraFESettingsLeadingItemHost)
- (instancetype)initWithViewBlock:(UIView *(^)(void))viewBlock;
- (TGExtraFEHostNodeStyle *)style;
@end

@interface UIBarButtonItem (TGExtraFESettingsLeadingItemHost)
- (instancetype)initWithCustomDisplayNode:(ASDisplayNode *)node;
- (ASDisplayNode *)customDisplayNode;
- (void)performActionOnTarget;
@end

@interface TGExtraFESettingsMenuButton : UIBarButtonItem
@property (nonatomic, weak) UIViewController *settingsController;
@property (nonatomic, strong) UIBarButtonItem *nativeLeadingItem;
@property (nonatomic, strong) UIBarButtonItem *combinedLeadingItem;
- (instancetype)initWithSettingsController:(UIViewController *)controller;
- (void)openTGExtraFE;
@end

@implementation TGExtraFESettingsMenuButton
- (instancetype)initWithSettingsController:(UIViewController *)controller {
    self = [super initWithTitle:@"TGExtraFE" style:UIBarButtonItemStylePlain target:nil action:NULL];
    if (self) {
        self.settingsController = controller;
        self.target = self;
        self.action = @selector(openTGExtraFE);
        self.accessibilityIdentifier = @"TGExtraFE.SettingsMenu";
    }
    return self;
}

- (void)openTGExtraFE {
    TGExtraFEShowMenu(self.settingsController.viewIfLoaded.window);
}
@end

UIBarButtonItem *TGExtraFESettingsLeadingItem(UINavigationItem *navigationItem, UIBarButtonItem *item) {
    TGExtraFESettingsMenuButton *menu = objc_getAssociatedObject(navigationItem, &TGExtraFESettingsMenuButtonKey);
    if (!menu || !item.image || item.style != UIBarButtonItemStylePlain ||
        ![item respondsToSelector:@selector(performActionOnTarget)] ||
        ![item respondsToSelector:@selector(customDisplayNode)] || item.customDisplayNode) return item;
    if (menu.nativeLeadingItem == item && menu.combinedLeadingItem) return menu.combinedLeadingItem;
    Class nodeClass = objc_getClass("ASDisplayNode");
    if (![nodeClass instancesRespondToSelector:@selector(initWithViewBlock:)] ||
        ![nodeClass instancesRespondToSelector:@selector(style)] ||
        ![UIBarButtonItem instancesRespondToSelector:@selector(initWithCustomDisplayNode:)]) return item;

    UIFont *font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    CGFloat menuWidth = ceil([menu.title sizeWithAttributes:@{NSFontAttributeName: font}].width) + 18.0;
    __weak TGExtraFESettingsMenuButton *weakMenu = menu;
    ASDisplayNode *node = [[nodeClass alloc] initWithViewBlock:^UIView *{
        UIButton *qr = [UIButton buttonWithType:UIButtonTypeSystem];
        [qr setImage:item.image forState:UIControlStateNormal];
        qr.tintColor = item.tintColor ?: UIColor.labelColor;
        qr.accessibilityLabel = item.accessibilityLabel;
        qr.enabled = item.enabled;
        [qr addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            [item performActionOnTarget];
        }] forControlEvents:UIControlEventTouchUpInside];

        UIButton *entry = [UIButton buttonWithType:UIButtonTypeSystem];
        [entry setTitle:weakMenu.title forState:UIControlStateNormal];
        [entry setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        entry.titleLabel.font = font;
        entry.accessibilityIdentifier = weakMenu.accessibilityIdentifier;
        [entry addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            [weakMenu openTGExtraFE];
        }] forControlEvents:UIControlEventTouchUpInside];

        UIStackView *group = [[UIStackView alloc] initWithArrangedSubviews:@[qr, entry]];
        group.axis = UILayoutConstraintAxisHorizontal;
        group.alignment = UIStackViewAlignmentFill;
        [qr.widthAnchor constraintEqualToConstant:44.0].active = YES;
        [entry.widthAnchor constraintEqualToConstant:menuWidth].active = YES;
        return group;
    }];
    TGExtraFEHostNodeStyle *style = node.style;
    if (![style respondsToSelector:@selector(setPreferredSize:)]) return item;
    style.preferredSize = CGSizeMake(44.0 + menuWidth, 44.0);
    UIBarButtonItem *combined = [[UIBarButtonItem alloc] initWithCustomDisplayNode:node];
    if (!combined) return item;
    menu.nativeLeadingItem = item;
    menu.combinedLeadingItem = combined;
    return combined;
}

NSArray<UIBarButtonItem *> *TGExtraFESettingsMenuItems(UINavigationItem *navigationItem,
                                                     NSArray<UIBarButtonItem *> *items) {
    TGExtraFESettingsMenuButton *button = objc_getAssociatedObject(navigationItem, &TGExtraFESettingsMenuButtonKey);
    if (!button || items.count == 0) return items;
    BOOL hasLeadingButton = button.combinedLeadingItem && navigationItem.leftBarButtonItem == button.combinedLeadingItem;
    BOOL hideTrailingButton = hasLeadingButton;
    for (UIBarButtonItem *item in items) {
        if (item.style == UIBarButtonItemStyleDone || [item.title isEqualToString:@"___done"]) {
            hideTrailingButton = YES;
            break;
        }
    }
    if (hideTrailingButton) {
        if (![items containsObject:button]) return items;
        NSMutableArray<UIBarButtonItem *> *remaining = [items mutableCopy];
        [remaining removeObjectIdenticalTo:button];
        return remaining;
    }
    return [items containsObject:button] ? items : [items arrayByAddingObject:button];
}

void TGExtraFERefreshSettingsTrailingItems(UINavigationItem *navigationItem) {
    NSArray<UIBarButtonItem *> *items = navigationItem.rightBarButtonItems;
    NSArray<UIBarButtonItem *> *merged = TGExtraFESettingsMenuItems(navigationItem, items);
    if (merged != items) [navigationItem setRightBarButtonItems:merged animated:NO];
}

static void TGExtraFEInstallSettingsMenuButton(UIViewController *controller) {
    UINavigationItem *navigationItem = controller.navigationItem;
    UIBarButtonItem *button = objc_getAssociatedObject(navigationItem, &TGExtraFESettingsMenuButtonKey);
    if (!button) {
        button = [[TGExtraFESettingsMenuButton alloc] initWithSettingsController:controller];
        objc_setAssociatedObject(navigationItem, &TGExtraFESettingsMenuButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIBarButtonItem *nativeItem = navigationItem.leftBarButtonItem;
    UIBarButtonItem *leading = TGExtraFESettingsLeadingItem(navigationItem, nativeItem);
    if (leading != nativeItem) [navigationItem setLeftBarButtonItem:leading animated:NO];
    TGExtraFERefreshSettingsTrailingItems(navigationItem);
}

%group TGExtraFESwiftgramSettings
%hook TGExtraFESwiftgramSettingsScreen
- (void)viewWillAppear:(BOOL)animated {
    TGExtraFEInstallSettingsMenuButton((UIViewController *)self);
    %orig;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    TGExtraFEInstallSettingsMenuButton((UIViewController *)self);
}
%end
%end

%group TGExtraFELegacySettings
%hook TGExtraFEPeerInfoScreen
- (void)viewWillAppear:(BOOL)animated {
    UIViewController *controller = (UIViewController *)self;
    if ([TGExtraFESettingsMenuContext isLegacySettingsController:controller]) {
        TGExtraFEInstallSettingsMenuButton(controller);
    }
    %orig;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    if ([TGExtraFESettingsMenuContext isLegacySettingsController:controller]) {
        TGExtraFEInstallSettingsMenuButton(controller);
    }
}
%end
%end

__attribute__((constructor))
static void hook() {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[TGExtraFEAntiRevokeUpdater shared];
		[[NSNotificationCenter defaultCenter]
		    addObserverForName:kAutomaticScheduleDidEnqueueNotification
		                object:nil
		                 queue:[NSOperationQueue mainQueue]
		            usingBlock:^(__unused NSNotification *notification) {
		                TGExtraFEFinishAutomaticScheduleUI();
		            }];
	 	%init(
		    TabBarNode = objc_getClass("TabBarUI.TabBarNode"),
            ChatMessageItem = objc_getClass("_TtC10TelegramUI15ChatMessageItem"),
            ApiChat = objc_getClass("_TtC10TelegramUI11ApiChat"),
            ASControlNode = objc_getClass("ASControlNode"),
            _TtC7Postbox7Message = objc_getClass("_TtC7Postbox7Message"),
            _TtC10TelegramUI29ChatPresentationInterfaceState = objc_getClass("_TtC10TelegramUI29ChatPresentationInterfaceState"),
            _TtC30ChatPresentationInterfaceState30ChatPresentationInterfaceState = objc_getClass("_TtC30ChatPresentationInterfaceState30ChatPresentationInterfaceState")
		);
        Class componentTabBar = objc_getClass("_TtCC15TabBarComponent15TabBarComponent4View");
        if (componentTabBar) {
            %init(TGExtraFEComponentTabBar, TGExtraFETabBarComponentView = componentTabBar);
        }
        Class settingsScreen = objc_getClass("_TtC13ProfileScreen14SettingsScreen");
        if (settingsScreen) {
            %init(TGExtraFESwiftgramSettings, TGExtraFESwiftgramSettingsScreen = settingsScreen);
        }
        Class legacySettingsScreen = objc_getClass("_TtC14PeerInfoScreen18PeerInfoScreenImpl");
        if (legacySettingsScreen) {
            %init(TGExtraFELegacySettings, TGExtraFEPeerInfoScreen = legacySettingsScreen);
        }

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindow *window = UIApplication.sharedApplication.keyWindow;
            if (window) {
                if (!gestureHandler) {
                    gestureHandler = [[ThreeFingerGestureHandler alloc] init];
                }

                UILongPressGestureRecognizer *threeFingerLongPress = [[UILongPressGestureRecognizer alloc]
                    initWithTarget:gestureHandler
                    action:@selector(handleThreeFingerLongPress:)];
                threeFingerLongPress.numberOfTouchesRequired = 3;
                threeFingerLongPress.minimumPressDuration = 0.5;

                [window addGestureRecognizer:threeFingerLongPress];
            }
        });
	});
}
