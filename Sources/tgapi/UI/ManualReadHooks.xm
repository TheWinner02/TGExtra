#import "../Headers.h"
#import <objc/runtime.h>

static BOOL TGExtraFEIsChatController(UIViewController *controller) {
    NSString *name = NSStringFromClass(controller.class);
    return [name hasSuffix:@"ChatControllerImpl"] || [name hasSuffix:@"ChatController"];
}

%hook UIViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (TGExtraFEIsChatController(self)) [TGExtraFEManualReadController updateForController:self];
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (TGExtraFEIsChatController(self)) [TGExtraFEManualReadController updateForController:self];
}
- (void)viewWillDisappear:(BOOL)animated {
    if (TGExtraFEIsChatController(self)) [TGExtraFEManualReadController hideForController:self];
    %orig;
}
%end

// Chat items are coalesced by the Swift coordinator. Settings items are
// merged before the native bar receives the new list.
%hook UINavigationItem
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item {
    UIBarButtonItem *leading = TGExtraFESettingsLeadingItem(self, item);
    if (leading != item && leading == self.leftBarButtonItem) return;
    %orig(leading);
    if (leading != item) TGExtraFERefreshSettingsTrailingItems(self);
}
- (void)setLeftBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    UIBarButtonItem *leading = TGExtraFESettingsLeadingItem(self, item);
    if (leading != item && leading == self.leftBarButtonItem) return;
    %orig(leading, animated);
    if (leading != item) TGExtraFERefreshSettingsTrailingItems(self);
}
- (void)setRightBarButtonItem:(UIBarButtonItem *)item {
    NSArray<UIBarButtonItem *> *items = item ? @[item] : @[];
    if ([TGExtraFEManualReadController queueRightItemsForNavigationItem:self proposedItems:items]) return;
    NSArray<UIBarButtonItem *> *merged = TGExtraFESettingsMenuItems(self, items);
    if (merged != items) {
        if (![merged isEqualToArray:self.rightBarButtonItems]) [self setRightBarButtonItems:merged animated:NO];
        return;
    }
    %orig;
}
- (void)setRightBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated {
    NSArray<UIBarButtonItem *> *items = item ? @[item] : @[];
    if ([TGExtraFEManualReadController queueRightItemsForNavigationItem:self proposedItems:items]) return;
    NSArray<UIBarButtonItem *> *merged = TGExtraFESettingsMenuItems(self, items);
    if (merged != items) {
        if (![merged isEqualToArray:self.rightBarButtonItems]) [self setRightBarButtonItems:merged animated:animated];
        return;
    }
    %orig;
}
- (void)setRightBarButtonItems:(NSArray<UIBarButtonItem *> *)items {
    if ([TGExtraFEManualReadController queueRightItemsForNavigationItem:self proposedItems:items ?: @[]]) return;
    NSArray<UIBarButtonItem *> *merged = TGExtraFESettingsMenuItems(self, items);
    if (merged != items && [merged isEqualToArray:self.rightBarButtonItems]) return;
    %orig(merged);
}
- (void)setRightBarButtonItems:(NSArray<UIBarButtonItem *> *)items animated:(BOOL)animated {
    if ([TGExtraFEManualReadController queueRightItemsForNavigationItem:self proposedItems:items ?: @[]]) return;
    NSArray<UIBarButtonItem *> *merged = TGExtraFESettingsMenuItems(self, items);
    if (merged != items && [merged isEqualToArray:self.rightBarButtonItems]) return;
    %orig(merged, animated);
}
%end
