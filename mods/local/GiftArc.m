#import "GiftArc.h"
#import "Log.h"

NSString *const ArcModShareAddress = @"https://github.com/Jotspot/arcmodmod";

// Arc's own menu item for the sheet. Its maker is the item's target, and stays so while the item is hidden.
static NSMenuItem *GiftItem(NSMenu *menu) {
	for (NSMenuItem *item in menu.itemArray) {
		if (item.action == NSSelectorFromString(@"onClickMenuItem:") && [NSStringFromClass([item.target class]) isEqualToString:@"ReferralCodeFeature.ReferralCodeMenuProvider"]) return item;
		NSMenuItem *found = item.submenu ? GiftItem(item.submenu) : nil;
		if (found) return found;
	}
	return nil;
}
static NSWindow *GiftSheet(void) {
	for (NSWindow *window in NSApp.windows) if (window.sheetParent && [NSStringFromClass(window.class) containsString:@"ReferralCodeDialogSheetWindow"]) return window;
	return nil;
}
// Arc puts the sheet on a browser window, which can be behind Settings.
static void BringSheet(NSView *view, int tries) {
	NSWindow *sheet = GiftSheet();
	if (sheet) return [sheet.sheetParent makeKeyAndOrderFront:nil];
	if (tries) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{ BringSheet(view, tries - 1); }); return; }
	ArcModLogLine(@"gift", @"Arc's sheet didn't come; showing the Mac's share menu");
	if (view.window) [[[NSSharingServicePicker alloc] initWithItems:@[[NSURL URLWithString:ArcModShareAddress]]] showRelativeToRect:view.bounds ofView:view preferredEdge:NSRectEdgeMaxY];
}
void ArcModShareArcModMod(NSView *view) {
	NSMenuItem *item = GiftItem(NSApp.mainMenu);
	if (!item) ArcModLogLine(@"gift", @"no menu item of Arc's for its sheet");
	if (item && !GiftSheet()) [NSApp sendAction:item.action to:item.target from:item];
	BringSheet(view, item ? 30 : 0);
}
