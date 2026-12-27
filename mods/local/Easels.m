#import "Easels.h"
#import "Log.h"
#import "Notes.h"
#import <AppKit/AppKit.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Easels. Arc's kept them on its servers for an account, but its editor asks only for a "data provider", and Arc has one that keeps everything in
// memory (for its picture editor). So this is Arc's editor with that one, and EaselStore.swift reads and writes its file. Nobody is signed in, and
// nothing is sent.
//
// The tab is at a page of ours (Notes.m answers for it) and the editor's view lies over it, as SafariStreaming.m does with WebKit's.
// The addresses are of Arc 1.168.0 (88413), arm64; each is checked before anything is called. notes/easels.md says how they were found.

#define SELF __attribute__((swift_context)) void *self
#define SWIFT(name, result, ...) typedef __attribute__((swiftcall)) result name(__VA_ARGS__)
typedef struct { void *type; long state; } Metadata;
SWIFT(TypeFunction, Metadata, long);
SWIFT(StartFunction, void *, void *, SELF);
SWIFT(AddFunction, void, const void *, SELF);
SWIFT(RemoveFunction, void, uint64_t, uint64_t, SELF);
SWIFT(ChangesFunction, void *, SELF);
SWIFT(EditorFunction, void *, void *, const void *, void *, const void *, uint64_t, uint32_t, void *, void *, SELF);
extern void *swift_allocObject(void *type, size_t size, size_t align);
extern void swift_unknownObjectWeakAssign(void *place, void *object);

typedef enum { kStoreType, kStart, kAdd, kRemove, kChanges, kEditorType, kEditor, kDocumentType, kObjectType, kCaptureType, kImageType, kParticipantType, kActionType, kPlaces } Place;
static const struct { uintptr_t address; uint32_t first; } kCode[kPlaces] = {
	[kStoreType] = {0x101c67314, 0xaa0003e8},
	[kStart] = {0x101c66988, 0x6db923e9},
	[kAdd] = {0x101c643d8, 0xa9bb67fa},
	[kRemove] = {0x101c644fc, 0xa9ba6ffc},
	[kChanges] = {0x101c641fc, 0xa9bb67fa},
	[kEditorType] = {0x101c304f8, 0xa9bf7bfd},
	[kEditor] = {0x101c2ebd0, 0xd102c3ff},
	[kDocumentType] = {0x10191b9f8, 0x90014b40},
	[kObjectType] = {0x1019168e4, 0xb00162e1},
	[kCaptureType] = {0x10190091c, 0xaa0003e8},
	[kImageType] = {0x101903e80, 0x90016381},
	[kParticipantType] = {0x101903e6c, 0x90016381},
	[kActionType] = {0x101942e68, 0xf0014a00},
};
static const uintptr_t kProviderTable = 0x10428e3c0, kDelegateOffset = 0x10458c558;

@interface ArcModEaselStore : NSObject // EaselStore.swift
@property(nonatomic, readonly) BOOL unreadable;
@property(nonatomic, copy) void (^changed)(void);
@property(nonatomic, readonly) NSInteger count;
@property(nonatomic, readonly) NSString *title;
@property(nonatomic, readonly) NSValue *provider;
- (instancetype)initWithStore:(void *)store folder:(NSString *)folder;
- (BOOL)saveAndReturnError:(NSError **)error;
+ (instancetype)whole:(NSString *)easel;
+ (void)saveAll;
+ (NSURL *)address:(const void *)url;
@end
@interface ArcModLocalLibrary : NSObject // LocalLibrary.swift
+ (void)changed;
@end
@protocol ArcModEaselPage
- (NSView *)nativeView;
- (NSURL *)url;
- (void)executeJavascript:(NSString *)script completion:(void (^)(NSString *, BOOL))completion;
@end

static void Log(NSString *text) { ArcModLogLine(@"easels", text); }

#pragma mark - Arc's code

static uintptr_t Slide(void) {
	static uintptr_t slide;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		for (uint32_t i = 0; i < _dyld_image_count(); i++) if (_dyld_get_image_header(i)->filetype == MH_EXECUTE) { slide = (uintptr_t)_dyld_get_image_vmaddr_slide(i); break; }
	});
	return slide;
}
BOOL ArcModEaselsWork(void) {
	static BOOL works;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// The classes first: without them this is another program, where the addresses may be nothing at all.
		if (!NSClassFromString(@"EaselUI.EaselViewController") || !NSClassFromString(@"EaselUI.InMemoryEaselDataProvider")) return;
		if (![NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] hasPrefix:@"1.168.0"]) return;
		for (int i = 0; i < kPlaces; i++) if (*(const uint32_t *)(kCode[i].address + Slide()) != kCode[i].first) return;
		works = YES;
	});
	return works;
}
#define ARC(type, place) ((type *)(kCode[place].address + Slide()))
static void *Type(Place place) { return ARC(TypeFunction, place)(0).type; }

// For EaselStore.swift.
const void *ArcModEaselObjectType(void);
const void *ArcModEaselObjectType(void) { return Type(kObjectType); }
const void *ArcModEaselDocumentType(void);
const void *ArcModEaselDocumentType(void) { return Type(kDocumentType); }
void ArcModEaselAdd(void *store, const void *object);
void ArcModEaselAdd(void *store, const void *object) { ARC(AddFunction, kAdd)(object, store); }
void ArcModEaselRemove(void *store, uint64_t first, uint64_t second);
void ArcModEaselRemove(void *store, uint64_t first, uint64_t second) { ARC(RemoveFunction, kRemove)(first, second, store); }
void *ArcModEaselChanges(void *store);
void *ArcModEaselChanges(void *store) { return ARC(ChangesFunction, kChanges)(store); }

static void *MakeStore(void) {
	const char *type = Type(kStoreType);
	void *store = swift_allocObject((void *)type, *(const uint32_t *)(type + 0x30), *(const uint16_t *)(type + 0x34));
	return ARC(StartFunction, kStart)((void *)CFBridgingRetain([[NSImage alloc] initWithSize:NSMakeSize(1, 1)]), store);
}
const void *ArcModEaselActionType(void);
const void *ArcModEaselActionType(void) { return Type(kActionType); }
const void *ArcModEaselCaptureType(void);
const void *ArcModEaselCaptureType(void) { return Type(kCaptureType); }
void ArcModEaselLog(NSString *text);
void ArcModEaselLog(NSString *text) { Log(text); }

// What tools/documents-bridge.ts sends here from Arc's code, in its order. The Swift ones are in LocalLibrary.swift.
extern void ArcModEaselGet(void), ArcModEaselEnsure(void), ArcModEaselAddImage(void), ArcModEaselShare(void), ArcModEaselCreate(void), ArcModEaselLeft(void),
	ArcModEaselDelete(void), ArcModLibraryNotes(void), ArcModLibraryEasels(void), ArcModGiftCode(void), ArcModEaselActions(void);
extern __attribute__((swiftcall)) void *ArcModEaselCapture(const void *input, const void *position, uint64_t first, uint64_t second, void *store);
static __attribute__((swiftcall)) void *Capture(const void *input, const void *position, uint64_t first, uint64_t second, SELF) { return ArcModEaselCapture(input, position, first, second, self); }
// Who put a capture on an Easel: EaselClient.Participant {id, name, avatar}, which Arc made from the account. Both words are short enough to be values.
static __attribute__((swiftcall)) void Participant(__attribute__((swift_indirect_result)) char *made) {
	const struct { uint64_t low, high; } id = {0x6c2d646f6d637261, 0xec0000006c61636f}, name = {0x654d, 0xe200000000000000}; // "arcmod-local", "Me"
	memcpy(made, &id, sizeof id), memcpy(made + 16, &name, sizeof name);
	const char *type = Type(kParticipantType), *image = Type(kImageType);
	const void *const *witnesses = ((const void *const *const *)(const void *)image)[-1];
	((__attribute__((swiftcall)) void (*)(void *, unsigned, unsigned, const void *))witnesses[7])(made + *(const int32_t *)(type + 0x18), 1, 1, image); // no picture
}
__attribute__((visibility("default"), used)) const void *const ArcModNative[] = {
	(const void *)ArcModEaselGet, (const void *)ArcModEaselEnsure, (const void *)ArcModEaselAddImage, (const void *)ArcModEaselShare, (const void *)ArcModEaselCreate,
	(const void *)ArcModEaselLeft, (const void *)ArcModEaselDelete, (const void *)Capture, (const void *)Participant, (const void *)ArcModLibraryNotes, (const void *)ArcModLibraryEasels,
	(const void *)ArcModGiftCode, (const void *)ArcModEaselActions,
};

#pragma mark - Files

static NSString *Folder(void) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	return [[support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"] stringByAppendingPathComponent:@"ArcMod Easels"];
}
static NSString *FolderOf(NSString *easel) { return [Folder() stringByAppendingPathComponent:easel]; }
static BOOL IsName(NSString *text) { return text && [[NSUUID alloc] initWithUUIDString:text]; }

NSString *ArcModEaselInAddress(NSURL *url) {
	if (![url isKindOfClass:NSURL.class] || ![url.scheme isEqual:@"https"] || ![url.host isEqual:@"notes.arcmod.invalid"]) return nil;
	NSArray<NSString *> *parts = url.path.pathComponents;
	return parts.count == 3 && [parts[1] isEqual:@"easel"] && IsName(parts[2]) ? parts[2].uppercaseString : nil;
}

NSArray<NSDictionary *> *ArcModEasels(void) {
	NSMutableArray *easels = [NSMutableArray new];
	for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:Folder() error:NULL]) {
		if (!IsName(name)) continue;
		NSString *path = [FolderOf(name) stringByAppendingPathComponent:@"Easel.json"];
		NSData *data = [NSData dataWithContentsOfFile:path];
		if (!data) continue;
		id file = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
		if (![file isKindOfClass:NSDictionary.class]) file = @{}; // listed all the same, so that it can be found
		NSDate *written = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate ?: NSDate.date;
		id title = file[@"title"], changed = file[@"changed"], created = file[@"created"];
		NSNumber *time = @(written.timeIntervalSinceReferenceDate);
		if (![changed isKindOfClass:NSNumber.class]) changed = time;
		[easels addObject:@{@"id": name.uppercaseString, @"title": [title isKindOfClass:NSString.class] ? title : @"", @"changed": changed, @"created": [created isKindOfClass:NSNumber.class] ? created : changed}];
	}
	[easels sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"changed" ascending:NO]]];
	return easels;
}

NSArray *ArcModEaselList(void) NS_RETURNS_RETAINED; // as a function of Swift's gives one
NSArray *ArcModEaselList(void) { return ArcModEasels(); }
static void Save(ArcModEaselStore *store);
// For EaselStore.swift, which keeps one for each Easel that has been opened.
ArcModEaselStore *ArcModEaselMake(NSString *easel) NS_RETURNS_RETAINED;
ArcModEaselStore *ArcModEaselMake(NSString *easel) {
	if (!ArcModEaselsWork() || !IsName(easel)) return nil;
	ArcModEaselStore *store = [[ArcModEaselStore alloc] initWithStore:MakeStore() folder:FolderOf(easel.uppercaseString)];
	if (store.unreadable) Log(@"one's file can't be read, so it was left as it is");
	__weak ArcModEaselStore *weakStore = store;
	__block BOOL waiting = NO;
	store.changed = ^{
		if (waiting) return;
		waiting = YES;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
			waiting = NO;
			ArcModEaselStore *now = weakStore;
			if (now) Save(now);
		});
	};
	return store;
}
void ArcModEaselSave(ArcModEaselStore *store);
void ArcModEaselSave(ArcModEaselStore *store) { Save(store); }
void ArcModEaselTrash(NSString *easel);
void ArcModEaselTrash(NSString *easel) {
	NSError *error;
	if (!IsName(easel) || ![NSFileManager.defaultManager fileExistsAtPath:FolderOf(easel)]) return;
#ifdef ARCMOD_EASELS_TEST // the Trash is the user's even with another home folder
	[NSFileManager.defaultManager moveItemAtPath:FolderOf(easel) toPath:[FolderOf(easel) stringByAppendingString:@".trash"] error:&error];
#else
	[NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:FolderOf(easel)] resultingItemURL:NULL error:&error];
#endif
	if (error) { Log([NSString stringWithFormat:@"one couldn't be moved to the Trash (%@ %ld)", error.domain, (long)error.code]); NSBeep(); }
	[ArcModLocalLibrary changed];
}

#pragma mark - In a tab

@interface ArcModEaselView : NSView
@property(nonatomic, weak) id page;
@property(nonatomic, copy) NSString *easel;
@property(nonatomic) ArcModEaselStore *store;
@property(nonatomic) NSViewController *editor;
@property(nonatomic, copy) NSString *shownTitle;
- (void)finish;
- (void)share;
@end
static NSHashTable<ArcModEaselView *> *Views(void) {
	static NSHashTable *views;
	if (!views) views = [NSHashTable weakObjectsHashTable];
	return views;
}

// What the editor asks of its tab (EaselUI.EaselViewControllerDelegate), as a Swift table of functions. The delegate is the view.
static __attribute__((swiftcall)) void OpenLink(__unused void *editor, const void *url, __unused void *third, __unused void *fourth, __unused void *fifth, __unused void *sixth, __unused SELF) {
	NSURL *address = [ArcModEaselStore address:url];
	if ([@[@"http", @"https"] containsObject:address.scheme.lowercaseString ?: @""]) ArcModOpenInTab(address.absoluteString);
}
static __attribute__((swiftcall)) void Share(__unused void *editor, SELF) {
	ArcModEaselView *view = (__bridge ArcModEaselView *)self;
	dispatch_async(dispatch_get_main_queue(), ^{ [view share]; });
}
static __attribute__((swiftcall)) void Nothing(void) {}
static const void *const kDelegate[] = {NULL, (const void *)OpenLink, (const void *)Nothing, (const void *)Share, (const void *)Nothing};

static NSView *Find(NSView *view, NSString *kind) {
	if ([NSStringFromClass(view.class) containsString:kind]) return view;
	for (NSView *inner in view.subviews) {
		NSView *found = Find(inner, kind);
		if (found) return found;
	}
	return nil;
}
static NSViewController *Canvas(NSViewController *controller) {
	if ([NSStringFromClass(controller.class) containsString:@"EaselCanvasViewController"]) return controller;
	for (NSViewController *inner in controller.childViewControllers) {
		NSViewController *found = Canvas(inner);
		if (found) return found;
	}
	return nil;
}

@implementation ArcModEaselView
- (instancetype)initWithPage:(id)page easel:(NSString *)easel frame:(NSRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	_page = page, _easel = [easel copy];
	self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.wantsLayer = YES;
	[Views() addObject:self];
	return self;
}
- (BOOL)isOpaque { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
	[self.effectiveAppearance performAsCurrentDrawingAppearance:^{ self.layer.backgroundColor = NSColor.textBackgroundColor.CGColor; }];
}
// Only once the tab is on screen: a launch with many tabs makes no editors.
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if (self.window) [self begin];
	else [self save];
}
- (void)begin {
	if (self.store) return;
	ArcModEaselStore *store = [ArcModEaselStore whole:self.easel];
	if (!store) return;
	self.store = store;
	if (store.unreadable) {
		NSTextField *words = [NSTextField labelWithString:@"This Easel’s file can’t be read. It was left as it is."];
		words.textColor = NSColor.secondaryLabelColor;
		words.translatesAutoresizingMaskIntoConstraints = NO;
		[self addSubview:words];
		[NSLayoutConstraint activateConstraints:@[[words.centerXAnchor constraintEqualToAnchor:self.centerXAnchor], [words.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]]];
		return;
	}
	// The editor takes its own hold of Arc's store, which EaselStore keeps for as long as it lives.
	void *provider = store.provider.pointerValue;
	CFRetain(provider);
	NSViewController *editor = CFBridgingRelease(ARC(EditorFunction, kEditor)(provider, (const void *)(kProviderTable + Slide()), NULL, NULL, 0x0408060000030400, 0x300, NULL, NULL, Type(kEditorType)));
	char *delegate = (char *)(__bridge void *)editor + *(const uintptr_t *)(kDelegateOffset + Slide());
	swift_unknownObjectWeakAssign(delegate, (__bridge void *)self);
	*(const void **)(delegate + sizeof(void *)) = kDelegate;
	self.editor = editor;
	editor.view.frame = self.bounds;
	editor.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[self addSubview:editor.view];
	[self showTitle];
}
- (void)focus {
	NSViewController *canvas = Canvas(self.editor);
	NSResponder *now = self.window.firstResponder;
	if ([now isKindOfClass:NSView.class] && [(NSView *)now isDescendantOf:self]) return; // typing in it already
	if (now != canvas) [self.window makeFirstResponder:canvas ?: self];
}
- (void)showTitle {
	NSString *title = self.store.title.length ? self.store.title : @"Easel";
	id<ArcModEaselPage> page = self.page;
	if ([title isEqual:self.shownTitle] || ![ArcModEaselInAddress([page url]) isEqual:self.easel]) return;
	self.shownTitle = title;
	NSString *list = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:@[title] options:0 error:NULL] encoding:NSUTF8StringEncoding];
	[page executeJavascript:[NSString stringWithFormat:@"document.title = %@[0]", list] completion:^(__unused NSString *result, __unused BOOL ran) {}];
}
- (void)save { if (self.store) Save(self.store); }
// A picture of what's on it, in the Mac's share menu. Arc's own put it on its servers.
- (NSImage *)picture {
	NSScrollView *scroll = (NSScrollView *)Find(self.editor.view, @"CenteringScrollView");
	NSView *whole = [scroll isKindOfClass:NSScrollView.class] ? scroll.documentView : nil;
	NSRect all = whole.bounds;
	if (!whole || NSIsEmptyRect(all)) return nil;
	all.size.height = MIN(NSHeight(all), 12000);
	NSBitmapImageRep *drawn = [whole bitmapImageRepForCachingDisplayInRect:all];
	if (!drawn) return nil;
	[whole cacheDisplayInRect:all toBitmapImageRep:drawn];
	NSImage *image = [[NSImage alloc] initWithSize:all.size];
	[image lockFocus];
	[self.effectiveAppearance performAsCurrentDrawingAppearance:^{ [NSColor.textBackgroundColor setFill]; NSRectFill((NSRect){NSZeroPoint, all.size}); }];
	[drawn drawInRect:(NSRect){NSZeroPoint, all.size}];
	[image unlockFocus];
	return image;
}
- (void)share {
	NSView *button = Find(self.editor.view, @"ShareButton");
	NSImage *picture = [self picture];
	if (!button || !picture) return NSBeep();
	[[[NSSharingServicePicker alloc] initWithItems:@[picture]] showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMinY];
}
- (void)finish {
	[self save];
	[Views() removeObject:self];
	[self.editor.view removeFromSuperview];
	self.editor = nil, self.store = nil;
	[self removeFromSuperview];
}
@end

static void Save(ArcModEaselStore *store) {
	static NSHashTable<ArcModEaselStore *> *told;
	if (!told) told = [NSHashTable weakObjectsHashTable];
	NSError *error;
	if ([store saveAndReturnError:&error]) {
		[told removeObject:store];
		for (ArcModEaselView *view in Views().allObjects) if (view.store == store) [view showTitle];
		return [ArcModLocalLibrary changed];
	}
	Log([NSString stringWithFormat:@"one couldn't be saved (%@ %ld)", error.domain, (long)error.code]);
	NSWindow *window = NSApp.mainWindow;
	if ([told containsObject:store] || !window) return;
	[told addObject:store];
	NSAlert *alert = [NSAlert new];
	alert.messageText = @"This Easel couldn’t be saved.";
	alert.informativeText = [error.localizedDescription stringByAppendingString:@" It will be tried again when something changes."];
	[alert beginSheetModalForWindow:window completionHandler:nil];
}

static char kView;
// Puts the editor over a page of ours, and takes it off when the tab goes elsewhere.
static void Tend(id contents) {
	if (![contents respondsToSelector:@selector(url)] || ![contents respondsToSelector:@selector(nativeView)]) return;
	id<ArcModEaselPage> page = contents;
	NSString *easel = ArcModEaselInAddress([page url]);
	ArcModEaselView *view = objc_getAssociatedObject(contents, &kView);
	NSView *host = [page nativeView];
	if (view && ![view.easel isEqual:easel]) {
		objc_setAssociatedObject(contents, &kView, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[view finish];
		view = nil;
	}
	if (!easel || ![host isKindOfClass:NSView.class]) return;
	if (!view) {
		view = [[ArcModEaselView alloc] initWithPage:contents easel:easel frame:host.bounds];
		objc_setAssociatedObject(contents, &kView, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if (view.superview != host || host.subviews.lastObject != view) {
		view.frame = host.bounds;
		[host addSubview:view positioned:NSWindowAbove relativeTo:nil];
	}
}

static void (*gSetUrl)(id, SEL, NSURL *);
static void SetUrl(id self, SEL command, NSURL *url) {
	gSetUrl(self, command, url);
	if (!ArcModEaselInAddress(url) && !objc_getAssociatedObject(self, &kView)) return;
	__weak id page = self;
	dispatch_async(dispatch_get_main_queue(), ^{ id now = page; if (now) Tend(now); });
}
static void (*gFocusPage)(id, SEL);
static void FocusPage(id self, SEL command) {
	if (ArcModEaselInAddress([(id<ArcModEaselPage>)self url])) Tend(self);
	ArcModEaselView *view = objc_getAssociatedObject(self, &kView);
	if (view.window && view.editor) [view focus];
	else gFocusPage(self, command);
}
static void (*gHostPageView)(NSView *, SEL, NSView *);
static void HostPageView(NSView *self, SEL command, NSView *page) {
	gHostPageView(self, command, page);
	for (NSView *view in self.subviews.copy)
		if ([view isKindOfClass:ArcModEaselView.class] && self.subviews.lastObject != view) [self addSubview:view positioned:NSWindowAbove relativeTo:nil];
}
static void (*gClose)(id, SEL);
static void Close(id self, SEL command) {
	ArcModEaselView *view = objc_getAssociatedObject(self, &kView);
	objc_setAssociatedObject(self, &kView, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	[view finish];
	gClose(self, command);
}

static IMP Replace(Class kind, NSString *name, IMP with) { return method_setImplementation(class_getInstanceMethod(kind, NSSelectorFromString(name)), with); }
// The canvas is as wide as the whole view, so with "Show scroll bars: Always" the bar at the right leaves a sliver of it to scroll to, and the one at the
// bottom never went. There's something to see at the sides only when it's zoomed in.
static void ShowBars(NSScrollView *self, SEL command, NSClipView *clip) {
	struct objc_super above = {self, NSScrollView.class};
	((void (*)(struct objc_super *, SEL, NSClipView *))objc_msgSendSuper)(&above, command, clip);
	BOOL zoomed = self.magnification > 1.001;
	if (self.hasHorizontalScroller != zoomed) self.hasHorizontalScroller = zoomed;
}
static void HideBarUnlessZoomed(void) {
	Class scroll = NSClassFromString(@"EaselUI.CenteringScrollView");
	if (class_getSuperclass(scroll) != NSScrollView.class || !class_addMethod(scroll, @selector(reflectScrolledClipView:), (IMP)ShowBars, "v@:@"))
		Log(@"the canvas isn't the expected one; its scroll bars stay as they are");
}

void ArcModInstallEasels(void) {
	if (!ArcModEaselsWork()) return Log(@"this isn't the Arc whose editor is known; Easels can't open");
	HideBarUnlessZoomed();
	Class contents = NSClassFromString(@"ArcWebContents"), host = NSClassFromString(@"WebContentsHostView");
	for (NSString *name in @[@"setUrl:", @"url", @"nativeView", @"focusPage", @"close", @"executeJavascript:completion:"])
		if (![contents instancesRespondToSelector:NSSelectorFromString(name)]) return Log(@"the engine isn't the expected one; Easels can't open");
	gSetUrl = (void (*)(id, SEL, NSURL *))Replace(contents, @"setUrl:", (IMP)SetUrl);
	gFocusPage = (void (*)(id, SEL))Replace(contents, @"focusPage", (IMP)FocusPage);
	gClose = (void (*)(id, SEL))Replace(contents, @"close", (IMP)Close);
	if ([host instancesRespondToSelector:NSSelectorFromString(@"hostPageView:")]) gHostPageView = (void (*)(NSView *, SEL, NSView *))Replace(host, @"hostPageView:", (IMP)HostPageView);
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
		[ArcModEaselStore saveAll];
	}];
}
