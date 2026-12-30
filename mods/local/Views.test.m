// Draws ArcMod's settings and its welcome into pictures, without showing a window, and checks custom icons and the menu.
// tools/test-views.ts makes the bundle this runs in and says where the pictures go.
#define constructor unused // ArcModInit must not run here
#import "../hello/ArcMod.m"
#undef constructor

static int gFailed;
static void Check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); gFailed += !ok; }
static void Wait(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSString *gOut;

static NSBitmapImageRep *Draw(NSView *view, NSString *name) {
	[view layoutSubtreeIfNeeded];
	NSBitmapImageRep *picture = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
	[view cacheDisplayInRect:view.bounds toBitmapImageRep:picture];
	[[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[gOut stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
	return picture;
}

static void Settings(NSAppearanceName look, NSString *name) {
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 1500) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	window.appearance = [NSAppearance appearanceNamed:look];
	window.contentView = ArcModBuildSettingsPane();
	Wait(0.1);
	Draw(window.contentView, name);
}

// Settings ask the engine what it can do. This one only has the names, and Netflix and Spotify on its list.
static NSArray *Listed(__unused id self, __unused SEL _cmd) { return @[@"netflix.com", @"spotify.com"]; }
static void Nothing(__unused id self, __unused SEL _cmd) {}
static void AddEngine(void) {
	NSDictionary *classes = @{@"ArcWebContents": @[@"setUrl:", @"url", @"nativeView", @"navigationController", @"setMuted:", @"muted", @"focusPage", @"close", @"executeJavascript:completion:"],
		@"WebContentsHostView": @[@"hostPageView:"], @"ArcWebContentsNavigationController": @[@"load:initiatorOrigin:", @"goBack", @"goForward", @"reload"]};
	for (NSString *name in classes) {
		Class made = objc_allocateClassPair(NSObject.class, name.UTF8String, 0);
		for (NSString *method in classes[name]) class_addMethod(made, NSSelectorFromString(method), (IMP)Nothing, "v@:");
		objc_registerClassPair(made);
		if (![name isEqual:@"ArcWebContents"]) continue;
		class_addMethod(object_getClass(made), NSSelectorFromString(@"arcmodFairPlayServices"), (IMP)Listed, "@@:");
		class_addMethod(object_getClass(made), NSSelectorFromString(@"arcmodPlaysFairPlay:"), (IMP)Nothing, "v@:");
	}
}
static NSPopUpButton *Menu(NSView *view, NSString *service) {
	if ([view isKindOfClass:NSPopUpButton.class] && [view.identifier isEqual:service]) return (NSPopUpButton *)view;
	for (NSView *part in view.subviews) { NSPopUpButton *found = Menu(part, service); if (found) return found; }
	return nil;
}
static void Sites(NSAppearanceName look, NSString *name) {
	ArcModStreamingSheet *sheet = ArcModMakeStreamingSheet();
	gStreamingSheet = sheet;
	sheet.appearance = [NSAppearance appearanceNamed:look];
	Wait(0.1);
	Draw(sheet.contentView, name);
	NSPopUpButton *menu = Menu(sheet.contentView, @"disneyplus.com");
	Check([menu.titleOfSelectedItem isEqual:@"Automatic"] && [menu indexOfItemWithTitle:@"Chromium with FairPlay"] < 0, @"Disney+ is on Automatic, without FairPlay");
	Check([Menu(sheet.contentView, @"netflix.com") indexOfItemWithTitle:@"Chromium with FairPlay"] > 0, @"Netflix has it");
	[sheet.list.contentView scrollToPoint:NSMakePoint(0, 120)];
	[menu selectItemWithTitle:@"Chromium"];
	[gSettingsTarget pickLayer:menu];
	Wait(0.1);
	Check([Menu(sheet.contentView, @"disneyplus.com").titleOfSelectedItem isEqual:@"Chromium"], @"a choice shows at once in the open sheet");
	Check(fabs(NSMinY(sheet.list.contentView.bounds) - 120) < 1, @"which stays where it was scrolled to");
	[gSettingsTarget resetStreamingSites:nil];
	Check([Menu(sheet.contentView, @"disneyplus.com").titleOfSelectedItem isEqual:@"Automatic"], @"and Reset puts it back");
}

int main(int argc, char **argv) {
	@autoreleasepool {
		if (argc < 2) return 2;
		gOut = @(argv[1]);
		[NSApplication sharedApplication];
		NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
		[defaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
		gSettingsTarget = [ArcModSettingsTarget new];
		AddEngine();
		[defaults setBool:YES forKey:ArcModFairPlayKey];
		Sites(NSAppearanceNameAqua, @"sites-light");
		Sites(NSAppearanceNameDarkAqua, @"sites-dark");

		Check(!ArcModIconBadgeShown() && !ArcModSidebarMarkerShown(), @"no badges by default");
		[defaults setBool:NO forKey:ArcModHideIconBadgeKey];
		Check(ArcModIconBadgeShown(), @"someone who turned the badge on keeps it");
		[defaults removeObjectForKey:ArcModHideIconBadgeKey];

		// Custom icons: a photo is cut to a rounded square, a shaped picture is kept.
		NSImage *photo = [NSImage imageWithSize:NSMakeSize(300, 200) flipped:NO drawingHandler:^BOOL(NSRect rect) { [NSColor.systemOrangeColor setFill]; NSRectFill(rect); return YES; }];
		NSImage *shaped = [NSImage imageWithSize:NSMakeSize(200, 200) flipped:NO drawingHandler:^BOOL(NSRect rect) { [NSColor.systemTealColor setFill]; [[NSBezierPath bezierPathWithOvalInRect:rect] fill]; return YES; }];
		NSBitmapImageRep *cut = ArcModIconFromPicture(photo), *kept = ArcModIconFromPicture(shaped);
		Check(cut.pixelsWide == 1024 && [cut colorAtX:60 y:512].alphaComponent < 0.01 && [cut colorAtX:112 y:112].alphaComponent < 0.01 && [cut colorAtX:512 y:110].alphaComponent > 0.99, @"a photo becomes a rounded square with room around it");
		Check([kept colorAtX:8 y:512].alphaComponent > 0.9 && [kept colorAtX:20 y:20].alphaComponent < 0.01, @"a shaped picture keeps its shape and size");
		NSURL *file = [NSURL fileURLWithPath:[gOut stringByAppendingPathComponent:@"photo.tiff"]];
		[photo.TIFFRepresentation writeToURL:file atomically:YES];
		NSString *name = ArcModAddCustomIcon(file);
		ArcModChooseCustomIcon(name);
		[NSFileManager.defaultManager removeItemAtURL:file error:NULL];
		Check(name && ArcModCustomIcon() && [ArcModCustomIconNames() isEqual:@[name]], @"it's kept after the original is gone");
		NSURL *text = [NSURL fileURLWithPath:[gOut stringByAppendingPathComponent:@"text.png"]];
		[@"not a picture" writeToURL:text atomically:YES encoding:NSUTF8StringEncoding error:NULL];
		Check(!ArcModAddCustomIcon(text), @"a file that isn't a picture is refused");
		[NSFileManager.defaultManager removeItemAtURL:text error:NULL];

		Settings(NSAppearanceNameAqua, @"settings-light");
		Settings(NSAppearanceNameDarkAqua, @"settings-dark");
		NSString *folder = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]] stringByAppendingPathComponent:@"ArcMod Icons"];
		[NSFileManager.defaultManager removeItemAtPath:[[folder stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"png"] error:NULL];
		Check(!ArcModCustomIcon(), @"Arc's icon is back when the file is gone");
		rmdir(folder.fileSystemRepresentation);
		rmdir(folder.stringByDeletingLastPathComponent.fileSystemRepresentation);

		// The menu can be hidden and shown.
		NSApp.mainMenu = [NSMenu new];
		[NSApp.mainMenu addItemWithTitle:@"View" action:nil keyEquivalent:@""].submenu = [[NSMenu alloc] initWithTitle:@"View"];
		ArcModInstallMenu();
		ArcModInstallMenu();
		Check(NSApp.mainMenu.numberOfItems == 2 && [NSApp.mainMenu itemWithTitle:@"ArcMod"], @"one ArcMod menu");
		[defaults setBool:YES forKey:ArcModHideMenuKey];
		ArcModInstallMenu();
		Check(NSApp.mainMenu.numberOfItems == 1, @"hidden with the switch");
		[defaults setBool:NO forKey:ArcModHideMenuKey];
		ArcModInstallMenu();
		Check([NSApp.mainMenu itemWithTitle:@"ArcMod"] != nil, @"and back");

		[defaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
	}
	return gFailed > 0;
}
