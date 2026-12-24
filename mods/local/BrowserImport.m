#import "BrowserImport.h"
#import "Log.h"

// Arc, Yab, Dia, Helium and Zen go through ArcMod's import window (mods/import/ImportWindow.swift, tools/import-arc-data.ts).
// The browsers Arc knows itself go through Arc's own dialog, which its "Import from Another Browser" menu item opens. It can
// read Chromium's passwords, with macOS asking first.

@interface ArcModImportSource ()
@property (nonatomic, copy) NSString *bundle;
@end
@implementation ArcModImportSource
- (NSImage *)icon {
	NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.bundle];
	return app ? [NSWorkspace.sharedWorkspace iconForFile:app.path] : nil;
}
@end

static NSString *Support(NSString *path) {
	return [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:path];
}
static BOOL Exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:Support(path)]; }

BOOL ArcModArcHasData(void) { return Exists(@"Arc/User Data/Default"); }

// The same places as `browsers` in tools/import-browser-data.ts.
NSArray<ArcModImportSource *> *ArcModOtherBrowsers(void) {
	NSMutableArray<ArcModImportSource *> *found = [NSMutableArray new];
	for (NSArray<NSString *> *browser in @[@[@"yab", @"Yab", @"dev.serafim.fast", @"Yab/spaces.json"], @[@"dia", @"Dia", @"company.thebrowser.dia", @"Dia/User Data/Default/Preferences"],
		@[@"helium", @"Helium", @"net.imput.helium", @"net.imput.helium/Default/Preferences"], @[@"zen", @"Zen", @"app.zen-browser.zen", @"zen/Profiles"]]) {
		if (!Exists(browser[3])) continue;
		ArcModImportSource *source = [ArcModImportSource new];
		source.identifier = browser[0];
		source.name = browser[1];
		source.bundle = browser[2];
		[found addObject:source];
	}
	return found;
}

void ArcModOpenImportWindow(NSString *identifier) {
	NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
	configuration.arguments = @[@"--from", identifier];
	// A test copy with a home folder of its own passes it on.
	NSString *home = NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"];
	if (home) configuration.environment = @{@"HOME": home, @"CFFIXED_USER_HOME": home};
	configuration.createsNewApplicationInstance = YES; // one that's open already keeps the browser it was opened for
	NSURL *window = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/ArcMod Import.app"];
	[NSWorkspace.sharedWorkspace openApplicationAtURL:window configuration:configuration completionHandler:^(__unused NSRunningApplication *app, NSError *error) {
		if (!error) return;
		dispatch_async(dispatch_get_main_queue(), ^{
			NSAlert *alert = [NSAlert new];
			alert.messageText = @"Couldn't open the import window";
			alert.informativeText = error.localizedDescription;
			[alert runModal];
		});
	}];
}

static NSMenuItem *ArcsImportItem(NSMenu *menu) {
	for (NSMenuItem *item in menu.itemArray) {
		if ([item.title hasPrefix:@"Import from Another Browser"]) return item;
		NSMenuItem *inside = item.submenu ? ArcsImportItem(item.submenu) : nil;
		if (inside) return inside;
	}
	return nil;
}

void ArcModOpenArcsImport(void) {
	NSMenuItem *item = ArcsImportItem(NSApp.mainMenu);
	if (item.submenu) {
		[item.submenu popUpMenuPositioningItem:nil atLocation:NSEvent.mouseLocation inView:nil];
		return;
	}
	[item.menu update];
	if (!item || !item.action || !item.enabled) {
		ArcModLogLine(@"import", item ? @"Arc's import is turned off now" : @"Arc's menu has no import");
		NSAlert *alert = [NSAlert new];
		alert.messageText = @"Arc\u2019s import isn\u2019t available right now";
		alert.informativeText = @"Open a browser window first, then try again.";
		[alert runModal];
		return;
	}
	[item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
}
