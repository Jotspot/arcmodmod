#import "Reader.h"
#import "AddressNote.h"
#import "Log.h"
#import "SafariStreaming.h"
#import <WebKit/WebKit.h>
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kNote = @"ArcModReaderNote", *const kWorld = @"ArcModReader";
static void Log(NSString *text) { ArcModLogLine(@"reader", text); }

/// ReaderPanel.swift: the scripts for the page, and the panel under its icon.
@interface ArcModReaderKit : NSObject
@property (class, readonly) NSString *script, *enter, *leave, *showing, *look;
+ (NSViewController *)panelWithCustomizing:(BOOL)customizing changed:(void (^)(void))changed leave:(void (^)(void))leave;
@end

@protocol ArcModReaderTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
@end
@protocol ArcModReaderTab <NSObject>
- (id<ArcModReaderTools>)devTools;
- (NSURL *)url;
- (void)reload;
@end
typedef id<ArcModReaderTab> Page;

/// A command of the engine's DevTools, as Arc describes one.
@interface ArcModReaderCommand : NSObject
@property (copy, nonatomic) NSString *domain, *name, *params;
@end
@implementation ArcModReaderCommand
@end

static BOOL gAvailable, gRowThere;
static char kNothing; // on a page: the address that turned out to have no article
static NSHashTable *gReading; // the pages with the reader on them
static NSPopover *gPanel;
BOOL ArcModReaderAvailable(void) { return gAvailable; }

#pragma mark - The page

static void Send(Page page, NSString *domain, NSString *name, NSDictionary *params, void (^then)(NSDictionary *result)) {
	ArcModReaderCommand *command = [ArcModReaderCommand new];
	command.domain = domain;
	command.name = name;
	command.params = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:NULL] encoding:NSUTF8StringEncoding];
	BOOL sent = [[page devTools] execute:command completion:^(NSString *result, NSError *error) {
		id read = result && !error ? [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
		dispatch_async(dispatch_get_main_queue(), ^{ then([read isKindOfClass:NSDictionary.class] ? read : nil); });
	} error:NULL];
	if (!sent) then(nil);
}

// Asks an expression beside the page's own scripts, where the page can't see or call it, and gives its answer; nil if it can't run. The engine keeps one world for each
// name, so what an earlier script left there is still there.
static void Run(Page page, NSString *asked, void (^then)(id answer)) {
	NSString *setup = [asked isEqual:ArcModReaderKit.leave] || [asked isEqual:ArcModReaderKit.showing] ? @"" : ArcModReaderKit.script;
	WKWebView *web = ArcModWebKitPage(page);
	if (web) {
		// WebKit waits for a promise only in a function's body.
		[web callAsyncJavaScript:[NSString stringWithFormat:@"%@\nreturn await (%@);", setup, asked] arguments:nil inFrame:nil inContentWorld:[WKContentWorld worldWithName:kWorld] completionHandler:^(id answer, NSError *error) { then(error ? nil : answer); }];
		return;
	}
	Send(page, @"Page", @"getFrameTree", @{}, ^(NSDictionary *tree) {
		id frame = [tree valueForKeyPath:@"frameTree.frame.id"];
		if (![frame isKindOfClass:NSString.class]) return then(nil);
		Send(page, @"Page", @"createIsolatedWorld", @{@"frameId": frame, @"worldName": kWorld}, ^(NSDictionary *world) {
			NSNumber *context = world[@"executionContextId"];
			if (![context isKindOfClass:NSNumber.class]) return then(nil);
			Send(page, @"Runtime", @"evaluate", @{@"expression": [NSString stringWithFormat:@"%@\n%@", setup, asked], @"contextId": context, @"awaitPromise": @YES, @"returnByValue": @YES}, ^(NSDictionary *done) {
				then(done[@"exceptionDetails"] ? nil : [done valueForKeyPath:@"result.value"]);
			});
		});
	});
}

static BOOL Yes(id answer) { return [answer isKindOfClass:NSNumber.class] && [answer boolValue]; }

#pragma mark - The icon in the address bar

static void Show(NSWindow *window);
static NSWindow *BrowserWindow(NSWindow *window) {
	for (; window; window = window.parentWindow) if ([NSStringFromClass(window.class) isEqualToString:@"Arc.BrowserWindow"]) return window;
	return nil;
}
static void Leave(Page page, NSWindow *window) {
	[gPanel close];
	Run(page, ArcModReaderKit.leave, ^(id answer) {
		[gReading removeObject:page];
		Show(window);
		if ([answer isEqual:@"left"]) return;
		// Its script is gone, so the page can't be put back by it.
		Run(page, ArcModReaderKit.showing, ^(id showing) { if (Yes(showing)) [page reload]; });
	});
}
static void OpenPanel(NSWindow *window, NSView *from) {
	Page page = ArcModPageInFront(window);
	if (!page) return;
	if (gPanel.shown) return [gPanel close];
	gPanel = [NSPopover new];
	gPanel.behavior = NSPopoverBehaviorTransient;
	__weak NSWindow *weak = window;
	gPanel.contentViewController = [ArcModReaderKit panelWithCustomizing:NO changed:^{
		Page front = ArcModPageInFront(weak);
		if (front && [gReading containsObject:front]) Run(front, ArcModReaderKit.look, ^(__unused id answer) {});
	} leave:^{ Page front = ArcModPageInFront(weak); if (front) Leave(front, weak); }];
	[gPanel showRelativeToRect:from.bounds ofView:from preferredEdge:from.flipped ? NSRectEdgeMaxY : NSRectEdgeMinY];
}

static void Show(NSWindow *window) {
	if (!window || BrowserWindow(window) != window) return;
	Page page = ArcModPageInFront(window);
	if (!page || ![gReading containsObject:page]) return ArcModRemoveAddressNote(window, kNote);
	ArcModAddressNote *note = ArcModAddressNoteIn(window, kNote);
	if (!note) return;
	note.symbol = @"doc.text";
	note.toolTip = note.accessibilityLabel = @"Reader appearance";
	__weak NSWindow *weak = window;
	note.pressed = ^(NSView *view) { OpenPanel(weak, view); };
	ArcModFitAddressNotes(window);
}

// A page that's loaded again or left has no reader on it. Only asked while one is being read, and only of the page in front.
static void Check(NSWindow *window) {
	Show(window);
	Page page = BrowserWindow(window) == window ? ArcModPageInFront(window) : nil;
	if (!page || ![gReading containsObject:page]) return;
	Run(page, ArcModReaderKit.showing, ^(id answer) {
		if (Yes(answer)) return;
		[gReading removeObject:page];
		Show(window);
	});
}

#pragma mark - Opening and leaving

BOOL ArcModReaderCanOpen(NSWindow *window) {
	Page page = gAvailable ? ArcModPageInFront(window) : nil;
	NSURL *url = [page url];
	return [url isKindOfClass:NSURL.class] && [@[@"https", @"http", @"file"] containsObject:url.scheme.lowercaseString ?: @""];
}
BOOL ArcModReaderIsOpen(NSWindow *window) {
	Page page = gAvailable ? ArcModPageInFront(window) : nil;
	return page && [gReading containsObject:page];
}
void ArcModToggleReader(NSWindow *window) {
	if (!ArcModReaderCanOpen(window)) return;
	Page page = ArcModPageInFront(window);
	if ([gReading containsObject:page]) return Leave(page, window);
	Run(page, ArcModReaderKit.enter, ^(id answer) {
		if (![answer isEqual:@"read"]) {
			Log(answer ? @"no article on this page" : @"the page couldn't be asked");
			if (answer) objc_setAssociatedObject(page, &kNothing, [page url], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			return NSBeep();
		}
		[gReading addObject:page];
		Show(window);
	});
}

static NSEvent *Key(NSEvent *event) {
	NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
	NSWindow *window = BrowserWindow(event.window);
	if (!window) return event;
	if (flags == (NSEventModifierFlagCommand | NSEventModifierFlagOption) && [event.charactersIgnoringModifiers.lowercaseString isEqual:@"r"] && ArcModReaderCanOpen(window)) {
		if (!event.isARepeat) ArcModToggleReader(window);
		return nil;
	}
	// Esc leaves, unless it's for a field, the Command Bar or a panel.
	if (event.keyCode == 53 && !flags && event.window == window && !gPanel.shown && ArcModReaderIsOpen(window) && ![window.firstResponder isKindOfClass:NSText.class]) {
		ArcModToggleReader(window);
		return nil;
	}
	return event;
}

#pragma mark - The site settings menu

// Arc's list under "Settings" has a row for every setting that the engine says was changed on a site. This adds one, of a kind that no site on a Mac asks for (hand tracking,
// for headsets), and tools/reader-row-patch.ts gives rows of that kind the reader's name, icon and state. So the row is Arc's own in every way, and a click on it arrives where
// Arc would save the setting.
static const NSUInteger kRowKind = 25;
enum { RowOn = 1, RowOff = 2, RowNoArticle = 3 };

@interface NSObject (ArcModSiteSetting)
- (void)setOriginUrl:(NSURL *)url;
- (void)setContentSettingsType:(NSUInteger)type;
- (NSUInteger)contentSettingsType;
- (void)setSiteSetting:(NSUInteger)setting;
@end

static NSPopover *SiteMenu(void) {
	for (NSWindow *window in NSApp.windows) {
		if (!window.visible || ![window respondsToSelector:NSSelectorFromString(@"_popover")]) continue;
		NSPopover *popover = [window valueForKey:@"_popover"];
		if ([popover isKindOfClass:NSPopover.class] && [NSStringFromClass(popover.contentViewController.class) hasPrefix:@"SiteControlCenter."]) return popover;
	}
	return nil;
}
#ifdef ARCMOD_READER_TEST
extern NSWindow *gFront; // a test's window is never the main one
static NSWindow *Front(void) { return gFront; }
#else
static NSWindow *Front(void) { return BrowserWindow(SiteMenu().contentViewController.view.window) ?: BrowserWindow(NSApp.mainWindow) ?: BrowserWindow(NSApp.keyWindow); }
#endif

static NSArray *(*gSettings)(id, SEL, NSURL *);
static NSArray *Settings(id self, SEL command, NSURL *origin) {
	NSArray *settings = gSettings(self, command, origin);
	NSWindow *window = NSThread.isMainThread ? Front() : nil;
	if (!window || !ArcModReaderCanOpen(window)) return settings;
	NSMutableArray *all = [NSMutableArray new];
	for (id each in settings) if ([each contentSettingsType] != kRowKind) [all addObject:each];
	Page page = ArcModPageInFront(window);
	id row = [NSClassFromString(@"ArcSiteSettingInfo") new];
	[row setOriginUrl:origin];
	[row setContentSettingsType:kRowKind];
	[row setSiteSetting:ArcModReaderIsOpen(window) ? RowOn : [objc_getAssociatedObject(page, &kNothing) isEqual:[page url]] ? RowNoArticle : RowOff];
	if (row) [all addObject:row];
	return all;
}
static void (*gSetSettings)(id, SEL, NSURL *, NSIndexSet *, NSUInteger);
static void SetSettings(id self, SEL command, NSURL *origin, NSIndexSet *kinds, NSUInteger setting) {
	if (!gRowThere || ![kinds isKindOfClass:NSIndexSet.class] || ![kinds containsIndex:kRowKind]) return gSetSettings(self, command, origin, kinds, setting);
	if (kinds.count > 1) { // "Reset", say
		NSMutableIndexSet *rest = [kinds mutableCopy];
		[rest removeIndex:kRowKind];
		return gSetSettings(self, command, origin, rest, setting);
	}
	if (setting != RowOn && setting != RowOff) return;
	dispatch_async(dispatch_get_main_queue(), ^{
		NSWindow *window = Front();
		[SiteMenu() performClose:nil];
		ArcModToggleReader(window);
	});
}

// Only with the patch in place: without it, the row would be called by the setting's own name.
static BOOL Patched(void) {
#ifdef ARCMOD_READER_TEST
	return YES;
#endif
	for (uint32_t i = 0; i < _dyld_image_count(); i++) {
		const struct mach_header *header = _dyld_get_image_header(i);
		if (!header || header->filetype != MH_EXECUTE) continue;
		if (_dyld_get_image_vmaddr_slide(i) + 0x100000000 != (intptr_t)header) return NO;
		unsigned long size = 0;
		const uint8_t *text = getsegmentdata((const struct mach_header_64 *)header, "__TEXT", &size);
		static const uint32_t start[] = {0xf100641f, 0x54000040}; // cmp x0, #25; b.eq +8
		return text && size > 0x4153440 && !memcmp(text + 0x4153400, start, sizeof start);
	}
	return NO;
}
static void InstallRow(void) {
	Class context = NSClassFromString(@"ArcBrowserContext"), info = NSClassFromString(@"ArcSiteSettingInfo");
	Method read = class_getInstanceMethod(context, NSSelectorFromString(@"getChangedContentSettingsForOrigin:")), save = class_getInstanceMethod(context, NSSelectorFromString(@"setContentSettingsForOrigin:withContentSettingTypes:withSiteSetting:"));
	for (NSString *name in @[@"setOriginUrl:", @"setContentSettingsType:", @"contentSettingsType", @"setSiteSetting:"]) if (![info instancesRespondToSelector:NSSelectorFromString(name)]) read = NULL;
	if (!read || !save || !Patched()) return Log(@"the site settings menu isn't the expected one; the reader is only in the View menu");
	gRowThere = YES;
	gSettings = (NSArray *(*)(id, SEL, NSURL *))method_setImplementation(read, (IMP)Settings);
	gSetSettings = (void (*)(id, SEL, NSURL *, NSIndexSet *, NSUInteger))method_setImplementation(save, (IMP)SetSettings);
}

#pragma mark -

void ArcModInstallReader(void) {
	Class tools = NSClassFromString(@"ArcWebContentsDevTools");
	if (![tools instancesRespondToSelector:@selector(execute:completion:error:)] || !NSClassFromString(@"ArcModReaderKit")) return Log(@"not the expected engine; there's no reader");
	gAvailable = YES;
	gReading = [NSHashTable weakObjectsHashTable];
	InstallRow();
	[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { return Key(event); }];
	NSTimer *timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *each) {
		static BOOL shown;
		if (!gReading.allObjects.count && !shown) return;
		shown = gReading.allObjects.count > 0;
		for (NSWindow *window in NSApp.windows) if (window.visible && !window.miniaturized) Check(window);
	}];
	timer.tolerance = 0.3;
	[NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
