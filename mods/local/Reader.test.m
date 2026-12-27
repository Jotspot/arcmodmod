// Reader.m with a made-up engine and window, and its panel and menu row as pictures. ReaderPage.swift itself is tested by tools/test-reader.ts.
// xcrun swiftc -parse-as-library -emit-object -whole-module-optimization -module-name R mods/local/Reader*.swift -o r.o, then
// clang -fobjc-arc -framework AppKit -framework WebKit r.o -L"$(xcrun --show-sdk-path)/usr/lib/swift" -L"$(dirname "$(dirname "$(xcrun --find swiftc)")")/lib/swift/macosx" \
//   -Wl,-rpath,/usr/lib/swift mods/local/Reader.m mods/local/AddressNote.m mods/local/Reader.test.m, then: a.out [folder for pictures]
#import "AddressNote.h"
#import "Reader.h"
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

@interface ArcModReaderKit : NSObject
+ (NSViewController *)panelWithCustomizing:(BOOL)customizing changed:(void (^)(void))changed leave:(void (^)(void))leave;
@end

static NSMutableArray<NSString *> *gAsked;
static NSString *gAnswer = @"\"read\"";
@interface ArcWebContentsDevTools : NSObject
@end
@implementation ArcWebContentsDevTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(__unused NSError **)error {
	NSString *name = [command valueForKey:@"name"], *params = [command valueForKey:@"params"];
	if ([name isEqual:@"evaluate"]) [gAsked addObject:[NSJSONSerialization JSONObjectWithData:[params dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL][@"expression"]];
	completion([name isEqual:@"getFrameTree"] ? @"{\"frameTree\":{\"frame\":{\"id\":\"F\"}}}" : [name isEqual:@"createIsolatedWorld"] ? @"{\"executionContextId\":7}"
		: [NSString stringWithFormat:@"{\"result\":{\"value\":%@}}", gAnswer], nil);
	return YES;
}
@end
@interface Tab : NSObject
@property (strong) ArcWebContentsDevTools *devTools;
@property (strong) NSURL *url;
@property int reloads;
@end
@implementation Tab
- (void)reload { self.reloads++; }
@end
static Tab *gTab;
id ArcModPageInFront(__unused NSWindow *window) { return gTab; }
WKWebView *ArcModWebKitPage(__unused id contents) { return nil; }
void ArcModLogLine(__unused NSString *feature, __unused NSString *text) {}

static int failures;
static void Check(NSString *name, BOOL good) { printf("%s  %s\n", good ? "ok" : "FAILED", name.UTF8String); if (!good) failures++; }
static void Spin(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSView *Named(NSView *view, NSString *name) {
	if ([view.identifier isEqual:name]) return view;
	for (NSView *child in view.subviews) { NSView *found = Named(child, name); if (found) return found; }
	return nil;
}
static void Draw(NSView *view, NSString *file, NSAppearanceName look) {
	NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	window.appearance = [NSAppearance appearanceNamed:look];
	NSView *ground = [[NSView alloc] initWithFrame:view.frame];
	ground.wantsLayer = YES;
	ground.layer.backgroundColor = [NSColor colorWithWhite:[look isEqual:NSAppearanceNameDarkAqua] ? 0.17 : 0.96 alpha:1].CGColor;
	[ground addSubview:view];
	window.contentView = ground;
	[ground layoutSubtreeIfNeeded];
	Spin(0.3);
	NSBitmapImageRep *picture = [ground bitmapImageRepForCachingDisplayInRect:ground.bounds];
	[ground cacheDisplayInRect:ground.bounds toBitmapImageRep:picture];
	[[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES];
}

@interface ArcSiteSettingInfo : NSObject
@property (nonatomic, copy) NSURL *originUrl;
@property (nonatomic) NSUInteger contentSettingsType, siteSetting;
@end
@implementation ArcSiteSettingInfo
@end
@interface ArcBrowserContext : NSObject
@property (nonatomic, copy) NSIndexSet *saved;
@end
@implementation ArcBrowserContext
- (NSArray<ArcSiteSettingInfo *> *)getChangedContentSettingsForOrigin:(__unused NSURL *)origin { ArcSiteSettingInfo *own = [ArcSiteSettingInfo new]; own.contentSettingsType = 6; return @[own]; }
- (void)setContentSettingsForOrigin:(__unused NSURL *)origin withContentSettingTypes:(NSIndexSet *)types withSiteSetting:(__unused NSUInteger)setting { self.saved = types; }
@end
NSWindow *gFront;

int main(int count, const char **arguments) { @autoreleasepool {
	[NSApplication sharedApplication];
	gAsked = [NSMutableArray new];
	gTab = [Tab new];
	gTab.devTools = [ArcWebContentsDevTools new];
	gTab.url = [NSURL URLWithString:@"https://example.com/story"];
	ArcModInstallReader();
	Check(@"available", ArcModReaderAvailable());

	Class (^make)(Class, const char *) = ^(Class parent, const char *name) { Class class = objc_allocateClassPair(parent, name, 0); objc_registerClassPair(class); return class; };
	NSWindow *window = [[make(NSWindow.class, "Arc.BrowserWindow") alloc] initWithContentRect:NSMakeRect(0, 0, 228, 60) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	NSView *sidebar = [[make(NSView.class, "Arc.SidebarView") alloc] initWithFrame:NSMakeRect(0, 0, 228, 60)], *address = [[make(NSView.class, "Arc.CommandBarPlaceholderView") alloc] initWithFrame:NSMakeRect(8, 12, 212, 36)];
	[sidebar addSubview:address];
	[window.contentView addSubview:sidebar];

	Check(@"can open a page on the web", ArcModReaderCanOpen(window) && !ArcModReaderIsOpen(window));
	gTab.url = [NSURL URLWithString:@"arc://settings"];
	Check(@"but not one of Arc's own", !ArcModReaderCanOpen(window));
	gTab.url = [NSURL URLWithString:@"https://example.com/story"];
	ArcModToggleReader(window);
	Spin(0.1);
	ArcModAddressNote *note = (ArcModAddressNote *)Named(sidebar, @"ArcModReaderNote");
	Check(@"it opens, with an icon in the address bar", ArcModReaderIsOpen(window) && [note.symbol isEqual:@"doc.text"] && !note.text && NSWidth(note.frame) == 28);
	ArcModAddressNote *data = ArcModAddressNoteIn(window, @"ArcModDataNote");
	data.text = @"1.1 MB";
	ArcModFitAddressNotes(window);
	[window.contentView layoutSubtreeIfNeeded];
	Check(@"beside what low data mode saved", !note.hidden && !data.hidden && NSMaxX(data.frame) <= NSMinX(note.frame));
	gAnswer = @"\"left\"";
	ArcModToggleReader(window);
	Spin(0.1);
	Check(@"it leaves, and the icon goes", !ArcModReaderIsOpen(window) && !Named(sidebar, @"ArcModReaderNote") && !gTab.reloads);
	gAnswer = @"\"read\"";
	ArcModToggleReader(window);
	Spin(0.1);
	gAnswer = @"true"; // the reader is on the page, but its script isn't
	ArcModToggleReader(window);
	Spin(0.1);
	Check(@"a page that can't be put back is loaded again", gTab.reloads == 1);

	NSString *folder = count > 1 ? @(arguments[1]) : nil;
	// The site settings menu.
	gFront = window;
	gAnswer = @"\"read\"";
	if (!ArcModReaderIsOpen(window)) ArcModToggleReader(window);
	Spin(0.1);
	ArcBrowserContext *context = [ArcBrowserContext new];
	NSURL *origin = [NSURL URLWithString:@"https://example.com"];
	ArcSiteSettingInfo *row = [context getChangedContentSettingsForOrigin:origin].lastObject;
	Check(@"a row after the site's own settings", [context getChangedContentSettingsForOrigin:origin].count == 2 && row.contentSettingsType == 25 && row.siteSetting == 1);
	gAnswer = @"\"left\"";
	[context setContentSettingsForOrigin:origin withContentSettingTypes:[NSIndexSet indexSetWithIndex:25] withSiteSetting:2];
	Spin(0.1);
	Check(@"a click on it leaves, and the engine isn't told", !ArcModReaderIsOpen(window) && !context.saved && [context getChangedContentSettingsForOrigin:origin].lastObject.siteSetting == 2);
	gAnswer = @"\"none\"";
	[context setContentSettingsForOrigin:origin withContentSettingTypes:[NSIndexSet indexSetWithIndex:25] withSiteSetting:1];
	Spin(0.1);
	Check(@"it says when a page has no article", [context getChangedContentSettingsForOrigin:origin].lastObject.siteSetting == 3);
	gTab.url = [NSURL URLWithString:@"https://example.com/other"];
	Check(@"but not of the next page", [context getChangedContentSettingsForOrigin:origin].lastObject.siteSetting == 2);
	NSMutableIndexSet *several = [NSMutableIndexSet indexSetWithIndex:25];
	[several addIndex:6];
	[context setContentSettingsForOrigin:origin withContentSettingTypes:several withSiteSetting:0];
	Check(@"other settings are saved as before", [context.saved isEqual:[NSIndexSet indexSetWithIndex:6]]);
	gTab.url = [NSURL URLWithString:@"arc://settings"];
	Check(@"no row on Arc's own pages", [context getChangedContentSettingsForOrigin:origin].count == 1);
	if (folder) for (NSAppearanceName look in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) for (NSNumber *more in @[@NO, @YES]) {
		NSViewController *panel = [ArcModReaderKit panelWithCustomizing:more.boolValue changed:^{} leave:^{}];
		panel.view.frame = (NSRect){NSZeroPoint, panel.view.fittingSize};
		Draw(panel.view, [folder stringByAppendingFormat:@"/panel-%@%@.png", [look isEqual:NSAppearanceNameAqua] ? @"light" : @"dark", more.boolValue ? @"-more" : @""], look);
	}
	return failures != 0;
} }
