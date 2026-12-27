#import "ClipImage.h"
#import "Log.h"
#import <objc/runtime.h>

// Arc's own engine had an item for this in the page's menu, and told Arc with webContents:didCaptureImage: (0x100539604). Everything behind that is still in Arc:
// its picture editor, the list of Easels to save to, and "New Easel". arc-engine has no such item, so nothing ever calls it. This adds the item and makes the call.
// Arc hears of the click first (webContents:willShowContextMenu:withElement:, 0x10053850c), with a model of the menu; the Mac's menu opens after it.

@protocol ArcModClipTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
@end
@protocol ArcModClipContents
- (id<ArcModClipTools>)devTools;
- (NSView *)nativeView;
@end
@protocol ArcModClipElement
- (NSURL *)sourceAttributeURL;
- (NSInteger)nodeType;
@end
@protocol ArcModClipDelegate
- (void)webContents:(id)contents didCaptureImage:(NSImage *)image;
@end

@interface ArcModClipCommand : NSObject
@property (nonatomic, copy) NSString *name, *params;
@end
@implementation ArcModClipCommand
- (NSString *)domain { return @"Page"; }
@end

static const NSInteger kPicture = 1; // the engine's nodeType for one
static const NSTimeInterval kSoon = 2;
static const NSUInteger kMost = 64 << 20;

static void Log(NSString *text) { ArcModLogLine(@"clip", text); }

@interface ArcModClip : NSObject
@property (nonatomic, weak) id<ArcModClipDelegate> delegate;
@property (nonatomic, weak) id<ArcModClipContents> contents;
@property (nonatomic, copy) NSURL *address;
@property (nonatomic) NSTimeInterval asked;
@end

static void Ask(id<ArcModClipContents> contents, NSString *name, NSDictionary *params, void (^then)(NSDictionary *)) {
	ArcModClipCommand *command = [ArcModClipCommand new];
	command.name = name;
	command.params = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:NULL] encoding:NSUTF8StringEncoding];
	BOOL sent = [[contents devTools] execute:command completion:^(NSString *result, NSError *error) {
		id value = error || !result ? nil : [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
		dispatch_async(dispatch_get_main_queue(), ^{ then([value isKindOfClass:NSDictionary.class] ? value : nil); });
	} error:NULL];
	if (!sent) then(nil);
}

// The frame that has the picture, in the page's own list of what it loaded.
static NSString *FrameWith(NSDictionary *tree, NSString *address) {
	for (NSDictionary *resource in tree[@"resources"]) if ([resource[@"url"] isEqual:address]) return tree[@"frame"][@"id"];
	for (NSDictionary *child in tree[@"childFrames"]) {
		NSString *found = FrameWith(child, address);
		if (found) return found;
	}
	return nil;
}

@implementation ArcModClip
- (void)clip:(__unused id)sender {
	NSString *address = self.address.absoluteString;
	if ([self.address.scheme isEqual:@"data"]) return [self take:[NSData dataWithContentsOfURL:self.address]];
	// What the page already has, so a picture that needs the user's sign-in comes too.
	id<ArcModClipContents> contents = self.contents;
	if (!contents) return;
	Ask(contents, @"getResourceTree", @{}, ^(NSDictionary *all) {
		NSString *frame = FrameWith(all[@"frameTree"], address);
		if (!frame) return [self fetch];
		Ask(contents, @"getResourceContent", @{@"frameId": frame, @"url": address}, ^(NSDictionary *got) {
			NSString *words = got[@"content"];
			NSData *data = ![words isKindOfClass:NSString.class] ? nil : [got[@"base64Encoded"] boolValue] ? [[NSData alloc] initWithBase64EncodedString:words options:0] : [words dataUsingEncoding:NSUTF8StringEncoding];
			if (data.length && [[NSImage alloc] initWithData:data]) [self take:data]; else [self fetch];
		});
	});
}
- (void)fetch {
	if (![@[@"https", @"http"] containsObject:self.address.scheme ?: @""]) return [self take:nil];
	NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
	[[session dataTaskWithURL:self.address completionHandler:^(NSData *data, __unused NSURLResponse *response, __unused NSError *error) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self take:data]; });
	}] resume];
	[session finishTasksAndInvalidate];
}
- (void)take:(NSData *)data {
	NSImage *image = data.length && data.length <= kMost ? [[NSImage alloc] initWithData:data] : nil;
	id<ArcModClipContents> contents = self.contents;
	if (!image.valid || image.size.width < 1 || image.size.height < 1) {
		Log(@"the picture couldn't be read");
		return NSBeep();
	}
	if (contents) [self.delegate webContents:contents didCaptureImage:image];
}
@end

static ArcModClip *gClip; // the picture under the last right-click, until its menu opens

static BOOL (*gWillShow)(id, SEL, id, id, id);
static BOOL WillShow(id self, SEL command, id contents, id menu, id element) {
	gClip = nil;
	if ([element respondsToSelector:@selector(nodeType)] && [element respondsToSelector:@selector(sourceAttributeURL)] && [element nodeType] == kPicture) {
		NSURL *address = [(id<ArcModClipElement>)element sourceAttributeURL];
		if ([address isKindOfClass:NSURL.class] && address.absoluteString.length) {
			gClip = [ArcModClip new];
			gClip.delegate = self, gClip.contents = contents, gClip.address = address, gClip.asked = NSProcessInfo.processInfo.systemUptime;
		}
	}
	return gWillShow(self, command, contents, menu, element);
}

static void Add(NSMenu *menu, NSView *view) {
	ArcModClip *clip = gClip;
	NSView *page = clip.contents.nativeView;
	if (!clip || NSProcessInfo.processInfo.systemUptime - clip.asked > kSoon || !page || !view || !([view isDescendantOf:page] || [page isDescendantOf:view])) return;
	gClip = nil;
	NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Capture Image" action:@selector(clip:) keyEquivalent:@""];
	item.target = clip;
	item.representedObject = clip; // the item's target is weak
	// Under "Copy Image" and "Copy Image Address"; at the end when the menu is in another language.
	NSInteger place = -1;
	for (NSString *title in @[@"copy image", @"copy image address"])
		for (NSMenuItem *each in menu.itemArray) if ([each.title.lowercaseString isEqual:title]) place = [menu indexOfItem:each] + 1;
	if (place < 0) {
		[menu addItem:NSMenuItem.separatorItem];
		place = menu.numberOfItems;
	}
	[menu insertItem:item atIndex:place];
}
static void (*gPopUp)(id, SEL, NSMenu *, NSEvent *, NSView *);
static void PopUp(id self, SEL command, NSMenu *menu, NSEvent *event, NSView *view) {
	Add(menu, view);
	gPopUp(self, command, menu, event, view);
}
static BOOL (*gPopUpAt)(NSMenu *, SEL, NSMenuItem *, NSPoint, NSView *);
static BOOL PopUpAt(NSMenu *self, SEL command, NSMenuItem *item, NSPoint point, NSView *view) {
	Add(self, view);
	return gPopUpAt(self, command, item, point, view);
}

void ArcModInstallClipImage(void) {
	SEL will = NSSelectorFromString(@"webContents:willShowContextMenu:withElement:"), did = NSSelectorFromString(@"webContents:didCaptureImage:");
	Class delegate = NSClassFromString(@"ADK.WebContentChromium"); // Arc's class for a tab's page
	Class contents = NSClassFromString(@"ArcWebContents");
	Method up = class_getClassMethod(NSMenu.class, @selector(popUpContextMenu:withEvent:forView:)), at = class_getInstanceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:));
	Method first = class_getInstanceMethod(delegate, will), second = class_getInstanceMethod(delegate, did);
	if (!first || method_getNumberOfArguments(first) != 5 || !second || method_getNumberOfArguments(second) != 4 || ![contents instancesRespondToSelector:@selector(devTools)] || ![contents instancesRespondToSelector:@selector(nativeView)] || !up || !at) return Log(@"not the expected build; pictures have no Capture Image");
	gWillShow = (BOOL (*)(id, SEL, id, id, id))method_setImplementation(first, (IMP)WillShow);
	gPopUp = (void (*)(id, SEL, NSMenu *, NSEvent *, NSView *))method_setImplementation(up, (IMP)PopUp);
	gPopUpAt = (BOOL (*)(NSMenu *, SEL, NSMenuItem *, NSPoint, NSView *))method_setImplementation(at, (IMP)PopUpAt);
}
