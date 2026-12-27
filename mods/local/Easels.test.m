// For tools/test-easels.ts, which puts this in a copy of ArcMod in place of ArcMod.dylib. It runs before any of Arc's own code, never lets that
// start, and shows no window: what it draws with is Arc's real editor, in a window that is only in memory.
#import <Foundation/Foundation.h>
#define ArcModLogLine ArcModRealLogLine
#import "Log.h"
#undef ArcModLogLine
static NSMutableArray<NSString *> *gLines, *gOpened;
static void ArcModLogLine(NSString *tag, NSString *text) { [gLines addObject:[NSString stringWithFormat:@"%@: %@", tag, text]]; }
#import "Easels.m"
#import "ArcField.h"
#import <execinfo.h>

void ArcModOpenInTab(NSString *address) { [gOpened addObject:address]; }
static int gFailed;
static void Check(NSString *name, BOOL right) { gFailed += !right; printf("%s %s\n", right ? "ok  " : "FAIL", name.UTF8String); }
static void Wait(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

@interface TestPage : NSObject
@property(nonatomic) NSURL *url;
@property(nonatomic) NSView *nativeView;
@property(nonatomic) NSString *script;
@end
@implementation TestPage
- (void)executeJavascript:(NSString *)script completion:(__unused void (^)(NSString *, BOOL))completion { self.script = script; }
@end
@interface TestWindow : NSWindow // the editor takes no clicks in a window that isn't in front
@end
@implementation TestWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
- (BOOL)canBecomeKeyWindow { return YES; }
@end

static NSPasteboard *gClipboard; // the general one is the user's
static NSPasteboard *Clipboard(__unused id self, __unused SEL command) { return gClipboard; }

SWIFT(SetTool, void, const void *, void *, const void *, const void *);
extern void *swift_getKeyPath(const void *pattern, const void *arguments);
static void *gTools;
extern void *ArcModTestTools(NSViewController *editor); // Easels.test.swift
// What a click on the toolbar does: SwiftUI's buttons can't be clicked in a window that's off screen.
static void Pick(uint8_t mode) {
	static uint8_t held[16];
	held[0] = mode;
	CFRetain(gTools);
	((SetTool *)(0x1035a463c + Slide()))(held, gTools, swift_getKeyPath((void *)(0x10374fe38 + Slide()), NULL), swift_getKeyPath((void *)(0x10374fe60 + Slide()), NULL));
	Wait(0.15);
}
static NSEvent *Mouse(NSWindow *window, NSEventType type, NSPoint at) {
	return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static void Drag(NSWindow *window, NSPoint from, NSPoint to) {
	NSView *over = [window.contentView.superview hitTest:from];
	[over mouseDown:Mouse(window, NSEventTypeLeftMouseDown, from)];
	if (!NSEqualPoints(from, to)) for (int i = 1; i <= 8; i++) [over mouseDragged:Mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(from.x + (to.x - from.x) * i / 8, from.y + (to.y - from.y) * i / 8))];
	[over mouseUp:Mouse(window, NSEventTypeLeftMouseUp, to)];
	Wait(0.2);
}
static void Draw(NSView *view, NSString *name) {
	const char *folder = getenv("ARCMOD_PICTURES");
	if (!folder) return;
	NSBitmapImageRep *drawn = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
	[view cacheDisplayInRect:view.bounds toBitmapImageRep:drawn];
	[[drawn representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(folder) stringByAppendingPathComponent:name] atomically:YES];
}
static NSDictionary *Saved(NSString *easel) {
	NSData *data = [NSData dataWithContentsOfFile:[FolderOf(easel) stringByAppendingPathComponent:@"Easel.json"]];
	return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}
static NSArray<NSString *> *Kinds(NSString *easel) {
	NSMutableArray *kinds = [NSMutableArray new];
	for (NSDictionary *object in Saved(easel)[@"objects"]) {
		NSDictionary *content = object[@"content"], *type = content[@"shape"][@"type"];
		[kinds addObject:[(type ?: content).allKeys sortedArrayUsingSelector:@selector(compare:)].firstObject];
	}
	return [kinds sortedArrayUsingSelector:@selector(compare:)];
}
static NSWindow *Window(NSString *look) {
	NSWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	window.appearance = [NSAppearance appearanceNamed:look];
	return window;
}
static TestPage *Tab(NSWindow *window, NSString *easel) {
	TestPage *page = [TestPage new];
	page.url = [NSURL URLWithString:[@"https://notes.arcmod.invalid/easel/" stringByAppendingString:easel]];
	page.nativeView = [[NSView alloc] initWithFrame:window.contentView.bounds];
	page.nativeView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[window.contentView addSubview:page.nativeView];
	Tend(page);
	Wait(0.6);
	return page;
}
static ArcModEaselView *ViewOf(TestPage *page) { return objc_getAssociatedObject(page, &kView); }

// Arc's own functions, at the addresses where Arc calls them, which tools/documents-bridge.ts sends to ArcMod's.
SWIFT(ByName, void *, uint64_t, uint64_t, SELF);
SWIFT(ByValue, void *, const void *, SELF);
SWIFT(AddImage, void *, uint64_t, uint64_t, const void *, uint64_t, uint64_t);
SWIFT(CaptureFunction, void *, const void *, const void *, uint64_t, uint64_t, SELF);
SWIFT(Indirect, void, __attribute__((swift_indirect_result)) void *, SELF);
SWIFT(MadeParticipant, void, __attribute__((swift_indirect_result)) void *);
extern BOOL ArcModTestNote(const void *kind, NSString *json, void (^then)(const void *));
extern long ArcModTestSaved(void *publisher);
extern BOOL ArcModTestDone(void *publisher), ArcModTestEnded(void *publisher);
extern NSString *ArcModTestLoaded(void *publisher, const void *kind);
extern NSArray<NSDictionary *> *ArcModTestLibrary(int which, const void *kind);
extern void ArcModTestCapture(const void *kind, void (^participant)(void *), NSImage *image, void (^then)(const void *));
extern NSString *ArcModTestPalette(NSString *easel);
extern NSString *ArcModTestGift(const void *function), *ArcModTestText(uint64_t low, uint64_t high);
#define AT(type, address) ((type *)((address) + Slide()))
static const void *Kind(uintptr_t address) { return AT(TypeFunction, address)(0).type; }
// Swift's String is two words, and an ID is one. A long one made here is kept, as an address in its second word.
typedef struct { uint64_t low, high; } Words;
SWIFT(GiftText, Words, SELF);
extern void ArcModTestWordsOf(NSString *text, uint64_t *words);
static Words ArcModTestWords(NSString *text) { uint64_t both[2]; ArcModTestWordsOf(text, both); return (Words){both[0], both[1]}; }

__attribute__((swiftcall)) void ArcModTestStream(__attribute__((swift_indirect_result)) void *made, int which);
__attribute__((swiftcall)) void ArcModTestStream(__attribute__((swift_indirect_result)) void *made, int which) {
	AT(Indirect, which ? 0x10261e0b8 : 0x10261b86c)(made, NULL);
}
static void Deleted(NSString *easel) {
	Words name = ArcModTestWords(easel);
	Check(@"Arc's delete is answered", ArcModTestDone(AT(ByName, 0x1018f9be8)(name.low, name.high, NULL)));
	Wait(0.3);
}
static NSString *const kNote = @"{\"id\":\"%@\",\"createdAt\":700000000,\"creatorID\":\"arcmod-local\",\"shareStatus\":\"privateDocument\",\"title\":{\"value\":\"%@\",\"lastUpdatedAt\":700000100},"
	"\"data\":{\"type\":\"scratchpad\",\"contents\":{\"blocks\":[\"B\",{\"id\":\"B\",\"version\":1,\"type\":{\"fullBlob\":true},\"content\":[],\"text\":\"Milk and eggs\",\"properties\":[],\"lastUpdatedAt\":700000200}],\"rootBlocks\":[\"B\"]}}}";
static void Native(NSString *easel, NSBitmapImageRep *red, NSInteger count) {
	// Notes. Arc's own client is made, without Firebase, and then saves one, reads it back and deletes it.
	void *client[12] = {0};
	AT(Indirect, 0x101e74da4)(client, NULL);
	void *own = client[1];
	NSString *note = NSUUID.UUID.UUIDString;
	const void *kind = Kind(0x101e5d8b8);
	__block long where = -1;
	BOOL read = ArcModTestNote(kind, [NSString stringWithFormat:kNote, note, @"Shopping"], ^(const void *document) { where = ArcModTestSaved(AT(ByValue, 0x101e666b4)(document, own)); });
	NSString *folder = [[Folder() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"StorableARCDocuments"];
	Check(@"Arc's notes client is made without Firebase, and saves a note on this Mac", read && where == 0 && [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count == 1);
	Words name = ArcModTestWords(note);
	Check(@"and reads it back", [ArcModTestLoaded(AT(ByName, 0x101e66008)(name.low, name.high, own), kind) isEqual:@"Shopping"]);
	NSArray<NSDictionary *> *notes = ArcModTestLibrary(0, Kind(0x100ccdafc));
	Check(@"Arc's Library lists the note, with its words", notes.count == 1 && [notes[0][@"id"] isEqual:note] && [notes[0][@"title"] isEqual:@"Shopping"] && [[notes[0][@"contents"] description] containsString:@"Milk and eggs"]);
	Check(@"Arc's delete is answered for a note", ArcModTestEnded(AT(ByName, 0x101e66930)(name.low, name.high, own)));
	Wait(0.3);
	Check(@"and takes its file away", [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count == 0 && ArcModTestLibrary(0, Kind(0x100ccdafc)).count == 0);

	// Notes of ArcMod's earlier page.
	NSString *older = [[Folder() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"ArcMod Notes"], *file = [NSUUID.UUID.UUIDString stringByAppendingString:@".json"];
	[NSFileManager.defaultManager createDirectoryAtPath:older withIntermediateDirectories:YES attributes:nil error:NULL];
	[[NSString stringWithFormat:@"{\"version\":1,\"arcDocument\":%@}", [NSString stringWithFormat:kNote, file.stringByDeletingPathExtension, @"Older"]] writeToFile:[older stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	extern long ArcModTestAdopt(void);
	Check(@"a note of the earlier page is moved to Arc's once, and kept", ArcModTestAdopt() == 1 && ArcModTestAdopt() == 0 && [NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:file]]
		&& [NSFileManager.defaultManager fileExistsAtPath:[[older stringByAppendingPathComponent:@"Moved"] stringByAppendingPathComponent:file]]);
	name = ArcModTestWords(file.stringByDeletingPathExtension);
	Check(@"and Arc can read it", [ArcModTestLoaded(AT(ByName, 0x101e66008)(name.low, name.high, own), kind) isEqual:@"Older"]);

	// Gift Arc: Arc's sheet, with a link that needs no code of its makers'.
	NSString *code = ArcModTestGift((const void *)(0x10380d700 + Slide()));
	Check(@"Arc's gift sheet gets its code without a server", [code isEqual:@"Jotspot/arcmodmod"]);
	Words part = ArcModTestWords(code), sheet[2] = {{0, 0}, part};
	Words message = AT(GiftText, 0x102d6a6c4)(sheet);
	NSString *said = ArcModTestText(message.low, message.high);
	Check(@"and its message has our page's address", [said isEqual:@"Here’s a link to download Arc Mod Mod, the browser I was telling you about!\n\nhttps://github.com/Jotspot/arcmodmod"]);

	// Easels.
	name = ArcModTestWords(easel);
	void *provider = AT(ByName, 0x1018f8c38)(name.low, name.high, NULL);
	Check(@"Arc's window gets the store of the open Easel", provider && provider == [ArcModEaselStore whole:easel].provider.pointerValue);
	void *(*actions)(void *) = (void *(*)(void *))(const void *)ArcModEaselActions; // LocalLibrary.swift
	extern NSString *ArcModTestTitle(void *publisher);
	Check(@"and tells its tab the title, each time one listens", [ArcModTestTitle(actions(provider)) isEqual:@"Kitchen plan"] && [ArcModTestTitle(actions(provider)) isEqual:@"Kitchen plan"]);
	printf("     its palette: %s\n", ArcModTestPalette(easel).UTF8String);
	NSArray<NSDictionary *> *easels = ArcModTestLibrary(1, Kind(0x100ccee8c));
	Check(@"Arc's Library lists the Easel", easels.count == 1 && [easels[0][@"title"] isEqual:@"Kitchen plan"] && [easels[0][@"id"] isEqual:easel]);
	NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(300, 200)];
	[image addRepresentation:red];
	Words object = ArcModTestWords(NSUUID.UUID.UUIDString), fresh = ArcModTestWords(NSUUID.UUID.UUIDString);
	__block NSInteger with = 0, alone = 0;
	ArcModTestCapture(Type(kCaptureType), ^(void *made) { ((MadeParticipant *)ArcModNative[8])(made); }, image, ^(const void *input) {
		ArcModTestDone(AT(CaptureFunction, 0x101c64f6c)(input, NULL, object.low, object.high, provider));
		with = [ArcModEaselStore whole:easel].count;
		AT(AddImage, 0x1018f8ec0)(fresh.low, fresh.high, input, object.low, object.high);
	});
	Wait(0.9);
	alone = (NSInteger)ArcModEasels().count;
	Check(@"a captured picture is put on an open Easel", with == count + 1 && [Kinds(easel) containsObject:@"webCard"]);
	Check(@"and on a new one, which has a file from then on", alone == 2);
	TestPage *shown = Tab(Window(NSAppearanceNameAqua), easel);
	Wait(0.5);
	Draw(ViewOf(shown), @"easel-capture.png");
}

static void Run(void) {
	gLines = [NSMutableArray new], gOpened = [NSMutableArray new];
	[NSApplication sharedApplication].activationPolicy = NSApplicationActivationPolicyProhibited;
	Check(@"this is the Arc whose editor is known", ArcModEaselsWork());
	if (!ArcModEaselsWork()) return;
	ArcModInstallEasels();
	Check(@"the engine has what the tab needs", gLines.count == 0);
	NSString *easel = NSUUID.UUID.UUIDString;
	Check(@"only an Easel's address is one", !ArcModEaselInAddress([NSURL URLWithString:@"https://notes.arcmod.invalid/"]) && !ArcModEaselInAddress([NSURL URLWithString:@"https://notes.arcmod.invalid/easel/x"])
		&& !ArcModEaselInAddress([NSURL URLWithString:[@"https://example.com/easel/" stringByAppendingString:easel]]) && [ArcModEaselInAddress([NSURL URLWithString:[@"https://notes.arcmod.invalid/easel/" stringByAppendingString:easel]]) isEqual:easel]);

	NSWindow *window = Window(NSAppearanceNameAqua);
	TestPage *page = Tab(window, easel);
	ArcModEaselView *view = ViewOf(page);
	Check(@"Arc's editor covers the page, with its toolbar", view.superview == page.nativeView && Find(view, @"InputPicker") && Find(view, @"ShareButton"));
	Check(@"a new one is empty", view.store.count == 0);
	[view save];
	Check(@"and has no file until something is on it", !Saved(easel));

	gTools = ArcModTestTools(view.editor);
	Pick(0), Drag(window, NSMakePoint(200, 500), NSMakePoint(350, 400));
	Pick(1), Drag(window, NSMakePoint(420, 500), NSMakePoint(520, 400));
	Pick(2), Drag(window, NSMakePoint(200, 330), NSMakePoint(380, 260));
	Pick(3), Drag(window, NSMakePoint(600, 500), NSMakePoint(760, 420));
	Pick(7), Drag(window, NSMakePoint(300, 580), NSMakePoint(300, 580));
	NSTextView *typing = (NSTextView *)window.firstResponder;
	Check(@"the text tool puts the cursor in a new text", [typing isKindOfClass:NSTextView.class]);
	if ([typing isKindOfClass:NSTextView.class]) [typing insertText:@"Kitchen plan" replacementRange:typing.selectedRange];
	NSResponder *before = window.firstResponder;
	[view focus];
	Check(@"coming back to the tab leaves the cursor there", window.firstResponder == before);
	Wait(0.3);
	[window makeFirstResponder:Canvas(view.editor)];
	Wait(0.9); // it saves by itself
	Check(@"everything drawn is saved by itself", [Kinds(easel) isEqual:@[@"arrowFrom", @"circle", @"freehandPoints", @"rectangle", @"text"]]);
	Check(@"with the words that were typed, which give it its title", [Saved(easel)[@"title"] isEqual:@"Kitchen plan"] && [page.script isEqual:@"document.title = [\"Kitchen plan\"][0]"]);
	Draw(view, @"easel-light.png");

	// A picture pasted into it, from a clipboard of the test's own.
	gClipboard = [NSPasteboard pasteboardWithUniqueName];
	method_setImplementation(class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard)), (IMP)Clipboard);
	NSBitmapImageRep *red = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:300 pixelsHigh:200 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	for (NSInteger x = 0; x < 300; x++) for (NSInteger y = 0; y < 200; y++) [red setColor:[NSColor colorWithDeviceRed:0.9 green:0.3 blue:0.2 alpha:1] atX:x y:y];
	[gClipboard setData:[red representationUsingType:NSBitmapImageFileTypePNG properties:@{}] forType:NSPasteboardTypePNG];
	NSViewController *canvas = Canvas(view.editor);
	Check(@"the canvas takes a paste", [NSApp targetForAction:@selector(paste:) to:canvas from:nil] == canvas);
	// Arc puts it under the pointer, so it needs the event it came with.
	[NSApp postEvent:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(650, 250)) atStart:YES];
	[NSApp nextEventMatchingMask:NSEventMaskMouseMoved untilDate:[NSDate dateWithTimeIntervalSinceNow:1] inMode:NSDefaultRunLoopMode dequeue:YES];
	[NSApp sendAction:@selector(paste:) to:canvas from:nil];
	Wait(0.9);
	Check(@"a picture can be pasted", view.store.count == 6);
	NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:FolderOf(easel) error:NULL];
	NSArray *pictures = [files filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self ENDSWITH '.png'"]];
	NSString *raw = [NSString stringWithContentsOfFile:[FolderOf(easel) stringByAppendingPathComponent:@"Easel.json"] encoding:NSUTF8StringEncoding error:NULL];
	Check(@"and is kept as a file beside it", pictures.count == 1 && [Kinds(easel) containsObject:@"image"] && [raw containsString:[@"arcmod-easel:" stringByAppendingString:pictures.firstObject ?: @"-"]]);
	Check(@"the file has no folder of this Mac in it", raw && ![raw containsString:@"file://"] && ![raw containsString:NSHomeDirectory()]);
	Check(@"sharing has a picture of it", view.picture.size.width > 900);

	NSInteger drawn = view.store.count;
	Pick(0), Drag(window, NSMakePoint(700, 200), NSMakePoint(800, 100));
	Check(@"undo takes the last one off again", view.store.count == drawn + 1 && ([NSApp sendAction:@selector(undo:) to:view.editor.childViewControllers.firstObject from:nil], Wait(0.2), view.store.count == drawn));

	// The same in a second tab, and what the editor asks of the tab.
	NSWindow *other = Window(NSAppearanceNameDarkAqua);
	TestPage *second = Tab(other, easel);
	Check(@"a second tab with it shares what's on it", ViewOf(second).store == view.store && ViewOf(second).editor != view.editor);
	Draw(ViewOf(second), @"easel-dark.png");
	NSURL *link = [NSURL URLWithString:@"https://example.com/a"];
	extern void ArcModTestLink(NSURL *link, void (^then)(const void *url));
	ArcModTestLink(link, ^(const void *url) { OpenLink(NULL, url, NULL, NULL, NULL, NULL, NULL); });
	ArcModTestLink([NSURL URLWithString:@"file:///etc/hosts"], ^(const void *url) { OpenLink(NULL, url, NULL, NULL, NULL, NULL, NULL); });
	Check(@"a link opens in a tab, and only a web page's", [gOpened isEqual:@[@"https://example.com/a"]]);

	// Going elsewhere, closing, and opening it again.
	page.url = [NSURL URLWithString:@"https://notes.arcmod.invalid/"];
	Tend(page);
	Check(@"the editor goes when the tab goes elsewhere", !ViewOf(page) && page.nativeView.subviews.count == 0);
	second.url = page.url, Tend(second);
	page = Tab(window, easel), view = ViewOf(page);
	Check(@"opened again, everything is there", view.store.count == drawn);
	Draw(view, @"easel-again.png");
	NSDictionary *was = Saved(easel);
	[view save];
	Check(@"opening it changes nothing in the file", [was isEqual:Saved(easel)]);
	gTools = ArcModTestTools(view.editor);
	Pick(1), Drag(window, NSMakePoint(700, 200), NSMakePoint(800, 100));
	[view save];
	Check(@"and it can be drawn on again", [Saved(easel)[@"objects"] count] == (NSUInteger)drawn + 1 && pictures.count == 1 && [Kinds(easel) containsObject:@"image"]);

	Native(easel, red, drawn + 1);
	view = nil, page = nil;

	Check(@"it's listed", ArcModEasels().count == 2 && [[ArcModEasels() valueForKey:@"title"] containsObject:@"Kitchen plan"]);
	NSString *broken = NSUUID.UUID.UUIDString, *path = [FolderOf(broken) stringByAppendingPathComponent:@"Easel.json"];
	[NSFileManager.defaultManager createDirectoryAtPath:FolderOf(broken) withIntermediateDirectories:YES attributes:nil error:NULL];
	[@"{ not json" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	TestPage *damaged = Tab(Window(NSAppearanceNameAqua), broken);
	[ViewOf(damaged) save];
	Check(@"a file that can't be read has no editor, and is left as it is", !ViewOf(damaged).editor && [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] isEqual:@"{ not json"]);
	[gClipboard releaseGlobally];
	Check(@"deleting one takes its folder away", (Deleted(easel), !Saved(easel) && Saved([easel stringByAppendingString:@".trash"])));
	for (NSWindow *each in NSApp.windows) if (each.visible) Check(@"no window was shown", NO);
}
static void Stopped(int signal) { // where, as nothing else says so
	void *frames[24];
	backtrace_symbols_fd(frames, backtrace(frames, 24), 1);
	_exit(128 + signal);
}
static void Raised(NSException *exception) { printf("FAIL %s: %s\n%s\n", exception.name.UTF8String, exception.reason.UTF8String, exception.callStackSymbols.description.UTF8String); }
// AgentSidebar.m puts its colors in one of these. Arc's class lets go of them when it goes, and only the real one shows whether they were held.
static long Holds(void *object) { return (long)CFGetRetainCount(object); }
static void FolderIconKeepsItsColors(void) {
	Class kind = NSClassFromString(@"FolderIcon.FolderIconView");
	void *first = (void *)CFBridgingRetain([NSObject new]), *second = (void *)CFBridgingRetain([NSObject new]);
	for (int each = 0; each < 4; each++) CFRetain(first), CFRetain(second); // so that a missing hold is counted and doesn't crash
	long before = Holds(first), set, replaced, after;
	@autoreleasepool {
		NSView *icon = [[kind alloc] initWithFrame:NSMakeRect(0, 0, 17, 17)];
		ArcModSetField(icon, @"strokeColor", (__bridge id)first);
		set = Holds(first);
		ArcModSetField(icon, @"strokeColor", (__bridge id)second);
		replaced = Holds(first), after = Holds(second);
	}
	Check(@"Arc's folder icon holds a color that's put in it", kind && set == before + 1 && after == before + 1);
	Check(@"and lets go of the one before", replaced == before);
	Check(@"and of the last one, once, when it goes itself", Holds(second) == before);
}

static void SidewaysBarOnlyWhenZoomed(void) {
	NSWindow *window = Window(NSAppearanceNameAqua);
	NSScrollView *scroll = (NSScrollView *)Find(ViewOf(Tab(window, NSUUID.UUID.UUIDString)).editor.view, @"CenteringScrollView");
	scroll.scrollerStyle = NSScrollerStyleLegacy;
	Wait(0.2);
	Check(@"no scroll bar at the bottom of an Easel that isn't zoomed", scroll && !scroll.hasHorizontalScroller && scroll.hasVerticalScroller);
	scroll.magnification = 1.5; Wait(0.2);
	Check(@"one once it's zoomed in", scroll.hasHorizontalScroller);
	scroll.magnification = 0.6; Wait(0.2);
	BOOL out = scroll.hasHorizontalScroller;
	scroll.magnification = 1.5, scroll.magnification = 1; Wait(0.2);
	[window setContentSize:NSMakeSize(600, 500)]; Wait(0.2);
	Check(@"and none zoomed out, back at full size, or in a narrow window", !out && !scroll.hasHorizontalScroller);
}

__attribute__((constructor)) static void Start(void) {
	NSSetUncaughtExceptionHandler(Raised);
	for (int each = 0; each < 5; each++) signal((int[]){SIGABRT, SIGTRAP, SIGSEGV, SIGBUS, SIGILL}[each], Stopped);
	setbuf(stdout, NULL);
	@autoreleasepool { FolderIconKeepsItsColors(); Run(); SidewaysBarOnlyWhenZoomed(); }
	printf("%s\n", gFailed ? "FAILED" : "PASSED");
	_exit(gFailed != 0);
}
