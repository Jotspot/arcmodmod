// clang -fobjc-arc -framework AppKit -framework QuartzCore mods/local/LowData.m mods/local/AddressNote.m mods/local/LowData.test.m, then: a.out [picture.png]
// The engine is made up here: what LowData.m tells it is written down. That Chromium does as it's told was checked in headless Chrome.
#import <QuartzCore/QuartzCore.h>
#import "AddressNote.h"
#import "LowData.h"
#import <objc/message.h>

static NSMutableArray<NSDictionary *> *gTold;
@interface ArcWebContentsDevTools : NSObject
@property (copy) void (^news)(NSNumber *, NSString *, NSError *);
@end
@implementation ArcWebContentsDevTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(__unused NSError **)error {
	[gTold addObject:@{@"name": [NSString stringWithFormat:@"%@.%@", [command valueForKey:@"domain"], [command valueForKey:@"name"]],
		@"params": [NSJSONSerialization JSONObjectWithData:[[command valueForKey:@"params"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]}];
	completion(@"{}", nil);
	return YES;
}
- (NSNumber *)subscribe:(__unused id)event autoEnable:(__unused BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification { self.news = notification; return @1; }
@end
@interface ArcWebContents : NSObject
@property (strong) ArcWebContentsDevTools *devTools;
@property (strong) NSURL *url;
@property BOOL isLoading;
@property int reloads;
@end
@implementation ArcWebContents
- (instancetype)initWithWebContents:(__unused const void *)contents { if ((self = [super init])) _devTools = [ArcWebContentsDevTools new]; return self; }
- (void)reload { self.reloads++; }
@end
@interface ArcWebContentsConfiguration : NSObject
@property BOOL disallowAutoplay, forceAllowAutoplay;
@end
@implementation ArcWebContentsConfiguration
@end
static ArcWebContents *gFront;
id ArcModPageInFront(__unused NSWindow *window) { return gFront; }
id ArcModWebKitPage(__unused id contents) { return nil; }

@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (BOOL)isVisible { return YES; }
@end

static int failures;
static void Check(NSString *what, BOOL ok) { printf("%s  %s\n", ok ? "ok" : "FAILED", what.UTF8String); failures += !ok; }
static void Spin(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSString *Ask(ArcWebContents *page, NSString *url, NSString *kind) {
	[gTold removeAllObjects];
	NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"requestId": @"r", @"resourceType": kind, @"request": @{@"url": url}} options:0 error:NULL];
	page.devTools.news(@1, [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], nil);
	return gTold.lastObject[@"name"] ?: @"nothing";
}
static NSView *Named(NSView *view, NSString *name) {
	if ([view.identifier isEqual:name]) return view;
	for (NSView *child in view.subviews) { NSView *found = Named(child, name); if (found) return found; }
	return nil;
}

@interface Crossing : NSObject
@property (nonatomic, strong) NSTrackingArea *trackingArea;
@end
@implementation Crossing
@end

int main(int count, const char **arguments) { @autoreleasepool {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	NSString *domain = NSProcessInfo.processInfo.processName;
	[defaults removePersistentDomainForName:domain];
	[NSApplication sharedApplication];
	gTold = [NSMutableArray new];
	ArcModInstallLowData();
	Check(@"available", ArcModLowDataAvailable());
	ArcWebContents *page = [[ArcWebContents alloc] initWithWebContents:NULL];
	page.url = [NSURL URLWithString:@"https://www.example.com/a"];
	gFront = page;
	Spin(0.05);
	Check(@"nothing is asked of the engine while it's off", !gTold.count && ![ArcWebContentsConfiguration new].disallowAutoplay);

	ArcModSetDataLevel(ArcModDataLow);
	NSArray *names = [gTold valueForKey:@"name"], *patterns = [gTold.lastObject[@"params"] objectForKey:@"patterns"];
	Check(@"low: the saver signal and what's held", [names isEqual:@[@"Emulation.setDataSaverOverride", @"Fetch.enable"]] && [[patterns valueForKey:@"resourceType"] containsObject:@"Font"] && ![[patterns valueForKey:@"resourceType"] containsObject:@"Image"]);
	Check(@"new tabs don't play by themselves", [ArcWebContentsConfiguration new].disallowAutoplay);
	ArcWebContentsConfiguration *forced = [ArcWebContentsConfiguration new];
	forced.forceAllowAutoplay = YES;
	Check(@"unless Arc says so", !forced.disallowAutoplay && forced.forceAllowAutoplay);
	Check(@"a font is held", [Ask(page, @"https://example.com/f.woff2", @"Font") isEqual:@"Fetch.failRequest"]);
	Check(@"a picture isn't", [Ask(page, @"https://example.com/p.png", @"Image") isEqual:@"Fetch.continueRequest"]);
	Check(@"an ad's script is", [Ask(page, @"https://securepubads.g.doubleclick.net/tag.js", @"Script") isEqual:@"Fetch.failRequest"]);
	Check(@"a page behind an ad's link isn't", [Ask(page, @"https://ad.doubleclick.net/click", @"Document") isEqual:@"Fetch.continueRequest"]);
	Check(@"nor a site with a name like it", [Ask(page, @"https://notdoubleclick.net/a.js", @"Script") isEqual:@"Fetch.continueRequest"]);
	Check(@"Browse for Me's own requests are left to it", [Ask(page, @"https://search.arc.net/arcmod", @"XHR") isEqual:@"nothing"]);

	ArcModSetDataLevel(ArcModDataUltra);
	Check(@"ultra low: a picture and a video are held", [Ask(page, @"https://example.com/p.png", @"Image") isEqual:@"Fetch.failRequest"] && [Ask(page, @"https://example.com/v.mp4", @"Media") isEqual:@"Fetch.failRequest"]);

	// The note, in a window like Arc's.
	Class (^make)(Class, const char *) = ^(Class parent, const char *name) { Class class = objc_allocateClassPair(parent, name, 0); objc_registerClassPair(class); return class; };
	Class sidebarClass = make(NSView.class, "Arc.SidebarView"), addressClass = make(NSView.class, "Arc.CommandBarPlaceholderView"), windowClass = make(TestWindow.class, "Arc.BrowserWindow"),
		siteClass = make(NSTextField.class, "CommandBar.CommandBarTextField"), buttonsClass = make(NSView.class, "Arc.CommandBarPlaceholderButtonsView");
	NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 228, 60) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
	NSView *sidebar = [[sidebarClass alloc] initWithFrame:NSMakeRect(0, 0, 228, 60)], *address = [[addressClass alloc] initWithFrame:NSMakeRect(8, 12, 212, 36)];
	sidebar.wantsLayer = address.wantsLayer = YES;
	sidebar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.16 green:0.15 blue:0.22 alpha:1].CGColor;
	address.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.12].CGColor;
	address.layer.cornerRadius = 10;
	NSTextField *site = [siteClass new];
	site.editable = site.bordered = site.drawsBackground = NO;
	site.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
	site.textColor = NSColor.whiteColor;
	site.stringValue = @"example.com";
	site.frame = NSMakeRect(12, 10, 190, 16);
	[address addSubview:site];
	// Arc's row of buttons is as wide as those that show, and ends 4 points before the address does.
	NSView *buttons = [[buttonsClass alloc] initWithFrame:NSMakeRect(208, 4, 0, 28)], *button = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
	NSStackView *stack = [NSStackView stackViewWithViews:@[button]];
	stack.translatesAutoresizingMaskIntoConstraints = YES;
	stack.frame = NSMakeRect(0, 0, 28, 28);
	button.wantsLayer = YES;
	button.hidden = YES;
	CALayer *lit = [CALayer layer];
	lit.frame = NSMakeRect(0, 0, 28, 28);
	lit.cornerRadius = 9;
	lit.backgroundColor = [NSColor colorWithWhite:1 alpha:0.2].CGColor;
	[button.layer addSublayer:lit];
	[buttons addSubview:stack];
	[address addSubview:buttons];
	[sidebar addSubview:address];
	[window.contentView addSubview:sidebar];
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeMainNotification object:window];
	[window.contentView layoutSubtreeIfNeeded];
	ArcModAddressNote *note = (ArcModAddressNote *)Named(sidebar, @"ArcModDataNote");
	printf("    \"%s\", tip \"%s\"\n", note.text.UTF8String, note.toolTip.UTF8String);
	NSTextField *words = note.subviews.lastObject;
	[note layoutSubtreeIfNeeded];
	Check(@"all of its words show", NSWidth(words.frame) >= words.cell.cellSize.width && NSMaxX(words.frame) <= NSWidth(note.bounds));
	Check(@"the note counts each kind's size", [note.text isEqual:@"1.3 MB"]); // font 36 + script 80 and what it would load, 200 in all + picture 25 + video 1000
	NSColor *ink = [note.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	Check(@"in the address's type, in yellow", ((NSTextField *)note.subviews.lastObject).font.pointSize == 13 && [note.symbol isEqual:@"arrow.down"] && ink.redComponent > ink.blueComponent + 0.2 && ink.greenComponent > ink.blueComponent);
	Check(@"at the end of the address", !note.hidden && fabs(NSMaxX(note.frame) - NSMaxX(address.frame) + 4) <= 1 && NSHeight(note.frame) == 28 && fabs(NSMidY(note.frame) - NSMidY(address.frame)) <= 1);
	if (count > 1) {
		[window.contentView displayIfNeeded];
		NSBitmapImageRep *picture = [window.contentView bitmapImageRepForCachingDisplayInRect:window.contentView.bounds];
		[window.contentView cacheDisplayInRect:window.contentView.bounds toBitmapImageRep:picture];
		[[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(arguments[1]) atomically:YES];
	}
	button.hidden = NO;
	buttons.frame = NSMakeRect(180, 4, 28, 28); // no more than Arc does: nothing is asked of the note, and no time passes
	Check(@"it makes way for Arc's buttons at once", !note.hidden && fabs(NSMaxX(note.frame) - NSMaxX(address.frame) + 32) <= 1);
	CABasicAnimation *slide = (CABasicAnimation *)[note.layer animationForKey:@"slide"];
	Check(@"and slides there", NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || (slide.duration == 0.15 && fabs([slide.fromValue doubleValue] - note.layer.position.x - 28) < 1));
	[note updateTrackingAreas];
	Crossing *crosses = [Crossing new]; // an event made by hand has no tracking area
	for (NSTrackingArea *area in note.trackingAreas) if (area.owner == note) crosses.trackingArea = area; // another is its tooltip's
	Check(@"it knows when the pointer is over it", crosses.trackingArea != nil);
	[note mouseEntered:(NSEvent *)crosses];
	CALayer *behind = note.layer.sublayers.firstObject;
	Check(@"under the pointer it lights up in the color of Arc's", note.hovered && behind.opacity == 1 && CGColorEqualToColor(behind.backgroundColor, lit.backgroundColor));
	if (count > 3) {
		Spin(0.3);
		NSBitmapImageRep *lights = [window.contentView bitmapImageRepForCachingDisplayInRect:window.contentView.bounds];
		[window.contentView cacheDisplayInRect:window.contentView.bounds toBitmapImageRep:lights];
		[[lights representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(arguments[3]) atomically:YES];
	}
	[note mouseExited:(NSEvent *)crosses];
	Check(@"and goes out after", !note.hovered && behind.opacity == 0);
	__block BOOL during = NO;
	void (^menuOpens)(NSView *) = note.pressed;
	note.pressed = ^(__unused NSView *view) { during = behind.opacity == 1; };
	[note accessibilityPerformPress];
	Check(@"it stays lit while its menu is open", during && behind.opacity == 0);
	note.pressed = menuOpens;
	site.stringValue = @"a-very-long-address.example.com";
	ArcModFitAddressNotes(window);
	Check(@"and for a long address", note.hidden);
	button.hidden = YES;
	site.stringValue = @"example.com";
	buttons.frame = NSMakeRect(208, 4, 0, 28);
	Check(@"and it's back when there's room", !note.hidden && fabs(NSMaxX(note.frame) - NSMaxX(address.frame) + 4) <= 1);
	Ask(page, @"https://example.com/v.mp4", @"Media");
	Spin(1.5);
	Check(@"the same file counts once", [note.toolTip containsString:@"4 files"]);
	Ask(page, @"https://example.com/v.webm", @"Media");
	Ask(page, @"https://example.com/f.woff", @"Font");
	Spin(1.5);
	Check(@"and so does the same one in another format", [note.text isEqual:@"1.3 MB"]);
	NSMenu *menu = ArcModLowDataMenu();
	[menu.delegate menuNeedsUpdate:menu];
	[menu.delegate menuNeedsUpdate:menu];
	Check(@"the menu has this page's and the total, once", [menu.itemArray[0].title isEqual:@"About 1.3 MB Less on This Page"] && [menu.itemArray[1].title hasPrefix:@"About 1.3 MB Less Since"] && menu.numberOfItems == 8);
	page.isLoading = YES;
	page.url = [NSURL URLWithString:@"https://www.example.com/b"];
	Spin(1.5);
	Check(@"the next page adds to it", [note.text isEqual:@"1.3 MB"] && ![note.toolTip containsString:@"This page"]);
	Ask(page, @"https://example.com/w.mp4", @"Media");
	Ask(page, @"https://example.com/more/w.mp4", @"Media");
	Spin(1.5);
	Check(@"as a running total", [note.text isEqual:@"3.3 MB"] && [note.toolTip containsString:@"2 files, about 2.0 MB"]);
	Check(@"downloads of ArcMod's own wait", ArcModSavesData());

	((void (*)(id, SEL, id))objc_msgSend)(menu.itemArray.lastObject.target, menu.itemArray.lastObject.action, nil);
	Check(@"a site can load everything", page.reloads == 1 && [Ask(page, @"https://example.com/p.png", @"Image") isEqual:@"Fetch.continueRequest"]);
	ArcModSetDataLevel(ArcModDataNormal);
	names = [gTold valueForKey:@"name"];
	Check(@"off: the engine is let go, and the note is gone", [names containsObject:@"Fetch.disable"] && !Named(sidebar, @"ArcModDataNote"));
	Check(@"and downloads go on", !ArcModSavesData());

	// Yellow on themes.
	double (^light)(NSColor *) = ^(NSColor *color) {
		double sum = 0, weigh[3] = {0.2126, 0.7152, 0.0722}, parts[3] = {color.redComponent, color.greenComponent, color.blueComponent};
		for (int i = 0; i < 3; i++) sum += weigh[i] * (parts[i] <= 0.04045 ? parts[i] / 12.92 : pow((parts[i] + 0.055) / 1.055, 2.4));
		return sum;
	};
	struct { const char *name; double red, green, blue; BOOL bright; } themes[] = {{"black", 0.1, 0.1, 0.12, YES}, {"dark blue", 0.15, 0.2, 0.45, YES}, {"purple", 0.4, 0.25, 0.6, YES}, {"light blue", 0.49, 0.55, 0.64, YES},
		{"white", 0.95, 0.95, 0.96, NO}, {"yellow", 0.98, 0.85, 0.3, NO}, {"mustard", 0.7, 0.55, 0.15, NO}, {"orange", 0.95, 0.6, 0.25, NO}, {"pink", 0.95, 0.75, 0.82, NO}, {"mint", 0.7, 0.9, 0.8, NO}};
	enum { kThemes = sizeof themes / sizeof *themes };
	NSView *swatches = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 5 * 110, 2 * 44)];
	for (int i = 0; i < kThemes; i++) {
		NSColor *behind = [NSColor colorWithSRGBRed:themes[i].red green:themes[i].green blue:themes[i].blue alpha:1], *yellow = ArcModYellowOn(behind);
		double one = light(behind) + 0.05, other = light(yellow) + 0.05, contrast = MAX(one, other) / MIN(one, other);
		Check([NSString stringWithFormat:@"yellow on %s: %.1f to 1", themes[i].name, contrast], contrast >= (themes[i].bright ? 1.9 : 4) && (yellow.redComponent == 1) == themes[i].bright);
		NSTextField *swatch = [NSTextField labelWithString:@"640 KB"];
		NSView *ground = [[NSView alloc] initWithFrame:NSMakeRect(i % 5 * 110, i / 5 * 44, 110, 44)];
		ground.wantsLayer = YES;
		ground.layer.backgroundColor = behind.CGColor;
		swatch.textColor = yellow;
		swatch.font = site.font;
		swatch.frame = NSMakeRect(22, 14, 80, 16);
		[ground addSubview:swatch];
		[swatches addSubview:ground];
	}
	if (count > 2) {
		NSBitmapImageRep *picture = [swatches bitmapImageRepForCachingDisplayInRect:swatches.bounds];
		[swatches cacheDisplayInRect:swatches.bounds toBitmapImageRep:picture];
		[[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(arguments[2]) atomically:YES];
	}
	NSData *(^json)(NSString *) = ^(NSString *text) { return [text dataUsingEncoding:NSUTF8StringEncoding]; };
	NSString *theme = @"{\"sidebar\":{\"containers\":[{\"global\":{}},{\"spaces\":[\"A\",{\"id\":\"A\",\"customInfo\":{\"windowTheme\":{\"background\":{\"single\":{\"_0\":{\"contentOverBackgroundAppearance\":\"dark\",\"style\":{\"color\":{\"_0\":%@}}}}}}}}]}]}}";
	BOOL lightWords = NO;
	NSColor *read = ArcModThemeColor(json(@"{\"lastFocusedSpaceID\":\"A\"}"), json([NSString stringWithFormat:theme, @"{\"blendedGradient\":{\"_0\":{\"baseColors\":[{\"red\":1,\"green\":0,\"blue\":0},{\"red\":0,\"green\":1,\"blue\":0}]}}}"]), NO, &lightWords);
	Check(@"a gradient's colors are averaged", fabs(read.redComponent - 0.41) < 0.01 && fabs(read.greenComponent - 0.41) < 0.01 && lightWords);
	Check(@"another space's theme isn't used", !ArcModThemeColor(json(@"{\"lastFocusedSpaceID\":\"B\"}"), json([NSString stringWithFormat:theme, @"{}"]), NO, NULL));
	Check(@"nor what can't be read", !ArcModThemeColor(json(@"[1]"), json(@"\"x\""), NO, NULL) && !ArcModThemeColor(nil, nil, NO, NULL));
	[defaults removePersistentDomainForName:domain];
	return failures ? 1 : 0;
} }
