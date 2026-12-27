// Tests "Capture Image" with stand-ins for Arc and the engine. No menu is shown. Run from the repository:
//   clang -fobjc-arc -Wall -Wextra -Werror -framework AppKit mods/local/ClipImage.m mods/local/ClipImage.test.m -o /tmp/clip && /tmp/clip
#import "ClipImage.h"
#import <objc/runtime.h>

void ArcModLogLine(__unused NSString *feature, __unused NSString *text) {}
static int gFailed;
static void Check(NSString *what, BOOL right) { printf("%s %s\n", right ? "ok  " : "FAIL", what.UTF8String); if (!right) gFailed++; }

static NSString *gFrame = @"inner"; // where the page's list has the picture; nil: nowhere
static NSData *gPicture;
static NSMutableArray<NSString *> *gAsked;
@interface Tools : NSObject
@end
@implementation Tools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(__unused NSError **)error {
	NSString *name = [command valueForKey:@"name"];
	[gAsked addObject:[NSString stringWithFormat:@"%@.%@ %@", [command valueForKey:@"domain"], name, [command valueForKey:@"params"]]];
	id result = [name isEqual:@"getResourceContent"] ? @{@"content": [gPicture base64EncodedStringWithOptions:0], @"base64Encoded": @YES}
		: @{@"frameTree": @{@"frame": @{@"id": @"outer"}, @"resources": @[@{@"url": @"https://example.com/other.png"}],
			@"childFrames": @[@{@"frame": @{@"id": @"inner"}, @"resources": gFrame ? @[@{@"url": @"https://example.com/a.png"}] : @[]}]}};
	completion([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:NULL] encoding:NSUTF8StringEncoding], nil);
	return YES;
}
@end
@interface ArcWebContents : NSObject
@property (nonatomic) Tools *devTools;
@property (nonatomic) NSView *nativeView;
@end
@implementation ArcWebContents
@end
@interface Element : NSObject
@property (nonatomic) NSURL *sourceAttributeURL;
@property (nonatomic) NSInteger nodeType;
@end
@implementation Element
@end
__attribute__((objc_runtime_name("ADK.WebContentChromium"))) @interface Page : NSObject
@property (nonatomic) NSImage *captured;
@property (nonatomic) int captures;
@property (nonatomic) int told;
@end
@implementation Page
- (BOOL)webContents:(__unused id)contents willShowContextMenu:(__unused id)menu withElement:(__unused id)element { self.told++; return YES; }
- (void)webContents:(__unused id)contents didCaptureImage:(NSImage *)image { self.captured = image; self.captures++; }
@end
static void NoPopUp(__unused id self, __unused SEL command, __unused id menu, __unused id event, __unused id view) {}

static NSMenu *Menu(void) {
	NSMenu *menu = [NSMenu new];
	for (NSString *title in @[@"Save Image As…", @"Copy Image", @"Copy Image Address", @"Inspect"]) [menu addItemWithTitle:title action:nil keyEquivalent:@""];
	return menu;
}
static NSMenu *Click(Page *page, ArcWebContents *contents, NSInteger node, NSString *address, NSView *view) {
	Element *element = [Element new];
	element.nodeType = node, element.sourceAttributeURL = [NSURL URLWithString:address];
	Check(@"Arc is still told of the click", [page webContents:contents willShowContextMenu:nil withElement:element]);
	NSMenu *menu = Menu();
	[NSMenu popUpContextMenu:menu withEvent:[NSEvent new] forView:view];
	return menu;
}
static void Choose(NSMenu *menu, NSInteger index, Page *page) {
	int before = page.captures;
	[menu performActionForItemAtIndex:index];
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:2];
	while (page.captures == before && end.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

int main(void) { @autoreleasepool {
	[NSApplication sharedApplication]; // which carries out a menu item; it never runs
	method_setImplementation(class_getClassMethod(NSMenu.class, @selector(popUpContextMenu:withEvent:forView:)), (IMP)NoPopUp);
	gAsked = [NSMutableArray new];
	NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:30 pixelsHigh:20 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	gPicture = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
	ArcModInstallClipImage();
	Page *page = [Page new];
	ArcWebContents *contents = [ArcWebContents new];
	contents.devTools = [Tools new], contents.nativeView = [NSView new];
	NSView *inside = [NSView new], *elsewhere = [NSView new];
	[contents.nativeView addSubview:inside];

	NSMenu *menu = Click(page, contents, 1, @"https://example.com/a.png", inside);
	Check(@"a picture's menu has the item, under Copy Image Address", menu.numberOfItems == 5 && [[menu itemAtIndex:3].title isEqual:@"Capture Image"]);
	Choose(menu, 3, page);
	Check(@"Arc gets the picture the page already has", page.captures == 1 && page.captured.size.width == 30 && gAsked.count == 2 && [gAsked[1] containsString:@"inner"]);
	menu = Menu();
	[NSMenu popUpContextMenu:menu withEvent:[NSEvent new] forView:inside];
	Check(@"the next menu doesn't have it", menu.numberOfItems == 4);
	Check(@"nor does a link's", Click(page, contents, 0, @"https://example.com/a.png", inside).numberOfItems == 4);
	Check(@"nor a menu outside the page", Click(page, contents, 1, @"https://example.com/a.png", elsewhere).numberOfItems == 4);
	menu = Click(page, contents, 1, [@"data:image/png;base64," stringByAppendingString:[gPicture base64EncodedStringWithOptions:0]], inside);
	Choose(menu, 3, page);
	Check(@"a picture written into the page itself is taken from there", page.captures == 2 && gAsked.count == 2);
	Check(@"Arc's own answer was always asked", page.told == 4);
	printf(gFailed ? "FAILED\n" : "PASSED\n");
	return gFailed > 0;
} }
