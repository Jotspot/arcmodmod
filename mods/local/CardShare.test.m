// clang -fobjc-arc -framework AppKit -framework QuartzCore -framework Metal -framework UniformTypeIdentifiers mods/local/CardShare.m mods/local/CardShare.test.m, then: a.out [folder for pictures [a picture that Arc made]]
// The window is never shown. The pictures are frames of the animations, drawn off screen.
#import "CardShare.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

static int failures;
static void Check(NSString *what, BOOL ok) { printf("%s  %s\n", ok ? "ok" : "FAILED", what.UTF8String); failures += !ok; }
static void Spin(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
@interface Page : NSView
@end
@implementation Page
- (BOOL)isFlipped { return YES; }
@end
// Arc's grain, with its own picture if the app is here. Only read, and only for the pictures of this test.
__attribute__((objc_runtime_name("_TtC5ARCUI21AnimatedGrainViewImpl")))
@interface Grain : NSView
@end
@implementation Grain
- (instancetype)initWithFrame:(NSRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	self.wantsLayer = YES;
	NSImage *picture = [[NSBundle bundleWithPath:@"/Applications/ArcMod.app/Contents/Resources/ARCUI_ARCUI.bundle"] imageForResource:@"grain-1"];
	CALayer *layer = [CALayer layer];
	layer.contents = (__bridge id)[picture CGImageForProposedRect:NULL context:nil hints:nil];
	layer.contentsGravity = kCAGravityResizeAspectFill;
	layer.opacity = 0.4f;
	layer.frame = self.bounds;
	[self.layer addSublayer:layer];
	return self;
}
@end
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// A stand-in for Arc's picture: 412 by 531 points at four times the size, with the card in its middle.
static NSImage *ArcPicture(void) {
	NSBitmapImageRep *pixels = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:1648 pixelsHigh:2124 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:pixels];
	for (int ring = 9; ring >= 0; ring--) {
		[[NSColor colorWithSRGBRed:0.2 + 0.015 * ring green:0.36 + 0.02 * ring blue:0.78 + 0.01 * ring alpha:1] setFill];
		CGFloat out = 180 * ring;
		if (ring == 9) NSRectFill(NSMakeRect(0, 0, 1648, 2124)); else [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(NSMakeRect(344, 342, 960, 1440), -out, -out)] fill];
	}
	[[NSColor colorWithSRGBRed:1 green:0.99 blue:0.93 alpha:1] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(344, 342, 960, 1440) xRadius:24 yRadius:24] fill];
	[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.13 green:0.3 blue:0.8 alpha:1] endingColor:[NSColor colorWithSRGBRed:0.55 green:0.68 blue:0.95 alpha:1]]
		drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(408, 950, 832, 768) xRadius:12 yRadius:12] angle:20];
	[@"Someone" drawAtPoint:NSMakePoint(408, 780) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:92], NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.13 green:0.3 blue:0.8 alpha:1]}];
	NSGraphicsContext.currentContext = nil;
	NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(412, 531)];
	[image addRepresentation:pixels];
	return image;
}

static id<MTLTexture> gTexture;
static CARenderer *gRenderer;
static id<MTLCommandQueue> gQueue;
static double gLater; // how far ahead of now a frame is drawn
static void Frame(NSView *view, NSString *file) {
	enum { kScale = 2 }; // as on a Retina screen
	size_t wide = (size_t)NSWidth(view.bounds) * kScale, tall = (size_t)NSHeight(view.bounds) * kScale;
	if (!gRenderer) {
		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		MTLTextureDescriptor *what = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:wide height:tall mipmapped:NO];
		what.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		what.storageMode = MTLStorageModeShared;
		gTexture = [device newTextureWithDescriptor:what];
		gQueue = [device newCommandQueue];
		gRenderer = [CARenderer rendererWithMTLTexture:gTexture options:@{kCARendererMetalCommandQueue: gQueue}];
		gRenderer.bounds = CGRectMake(0, 0, wide, tall);
	}
	static CALayer *whole;
	if (!whole) { whole = [CALayer layer]; whole.anchorPoint = CGPointZero; whole.transform = CATransform3DMakeScale(kScale, kScale, 1); }
	CALayer *home = view.layer.superlayer;
	whole.bounds = CGRectMake(0, 0, NSWidth(view.bounds), NSHeight(view.bounds));
	(void)home;
	if (view.layer.superlayer != whole) [whole addSublayer:view.layer];
	gRenderer.layer = whole;
	[CATransaction flush];
	[gRenderer beginFrameAtTime:CACurrentMediaTime() + gLater timeStamp:NULL];
	[gRenderer addUpdateRect:gRenderer.bounds];
	[gRenderer render];
	[gRenderer endFrame];
	id<MTLCommandBuffer> wait = [gQueue commandBuffer];
	[wait commit];
	[wait waitUntilCompleted];
	NSMutableData *bytes = [NSMutableData dataWithLength:wide * tall * 4];
	for (size_t row = 0; row < tall; row++) // the renderer's first row is the lowest
		[gTexture getBytes:(uint8_t *)bytes.mutableBytes + (tall - 1 - row) * wide * 4 bytesPerRow:wide * 4 fromRegion:MTLRegionMake2D(0, row, wide, 1) mipmapLevel:0];
	CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
	CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGImageRef image = CGImageCreate(wide, tall, 8, 32, wide * 4, colors, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, provider, NULL, NO, kCGRenderingIntentDefault);
	[[[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES];
	CGImageRelease(image);
	CGColorSpaceRelease(colors);
	CGDataProviderRelease(provider);
}

int main(int count, const char **arguments) { @autoreleasepool {
	[NSApplication sharedApplication];
	NSString *folder = count > 1 ? @(arguments[1]) : nil;
	NSWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 684, 530) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.releasedWhenClosed = NO;
	Page *page = [[Page alloc] initWithFrame:NSMakeRect(0, 0, 684, 530)];
	page.wantsLayer = YES;
	page.layer.backgroundColor = [NSColor colorWithWhite:0.15 alpha:1].CGColor;
	[window.contentView addSubview:page];
	if (folder) Frame(page, [folder stringByAppendingPathComponent:@"page.png"]);
	__block int saved = 0, closed = 0;
	NSRect card = NSMakeRect(35, 50, 240, 360);
NSImage *odd = [NSImage imageWithSize:NSMakeSize(100, 100) flipped:NO drawingHandler:^BOOL(NSRect rect) { NSRectFill(rect); return YES; }];
	Check(@"a picture that isn't Arc's is refused", ![ArcModCardArt artFromImage:[odd CGImageForProposedRect:NULL context:nil hints:nil]] && ![ArcModCardStage showOver:page art:nil card:card save:nil closed:nil] && !page.subviews.count);
	NSImage *black = [NSImage imageWithSize:NSMakeSize(412, 531) flipped:NO drawingHandler:^BOOL(NSRect rect) { [NSColor.blackColor setFill]; NSRectFill(rect); return YES; }];
	Check(@"nor is a black one, as Arc makes on some Macs", ![ArcModCardArt artFromImage:[black CGImageForProposedRect:NULL context:nil hints:nil]]);
	__block ArcModCardArt *gArt = nil;
	NSImage *arcs = count > 2 ? [[NSImage alloc] initWithContentsOfFile:@(arguments[2])] : ArcPicture();
	id image = (__bridge id)[arcs CGImageForProposedRect:NULL context:nil hints:nil];
	dispatch_semaphore_t made = dispatch_semaphore_create(0);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ gArt = [ArcModCardArt artFromImage:(__bridge CGImageRef)image]; dispatch_semaphore_signal(made); });
	dispatch_semaphore_wait(made, DISPATCH_TIME_FOREVER);
	NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
	[gArt.png writeToFile:file atomically:YES];
	ArcModCardArt *again = [ArcModCardArt artFromFile:file];
	[NSFileManager.defaultManager removeItemAtPath:file error:NULL];
	Check(@"it's made away from the main thread, and comes back from its file", gArt && [again.png isEqual:gArt.png] && ![ArcModCardArt artFromFile:file]);
	double before = CACurrentMediaTime();
	ArcModCardStage *stage = [ArcModCardStage showOver:page art:gArt card:card save:^{ saved++; } closed:^{ closed++; }];
	Check(@"and then the stage opens at once", CACurrentMediaTime() - before < 0.06);
	NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
	stage.board = board; // never the user's
	Check(@"it covers the page", stage.superview == page && NSEqualRects(stage.frame, page.bounds));
	__block int frame = 0;
	void (^film)(int, double) = ^(int frames, double apart) {
		for (int i = 0; i < frames; i++) { if (folder) Frame(page, [folder stringByAppendingFormat:@"/%02d.png", frame++]); Spin(apart); }
	};
	if (folder) {
		// The opening, drawn ahead of time, so that the time it takes to draw doesn't count.
		[CATransaction flush];
		double start = CACurrentMediaTime();
		for (int i = -2; i < 18; i++) { gLater = MAX(0, i) * 0.05 - (CACurrentMediaTime() - start); Frame(page, [folder stringByAppendingFormat:@"/open%02d.png", MAX(0, i)]); }
		gLater = 0;
	}
	Spin(0.8);
	NSButton *copy = nil, *save = nil;
	for (NSView *bar in stage.subviews) for (NSButton *button in bar.subviews) { if ([button.accessibilityLabel isEqual:@"Copy"]) copy = button; if ([button.accessibilityLabel hasPrefix:@"Save"]) save = button; }
	NSPoint (^at)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) { return [page convertPoint:NSMakePoint(x, y) toView:nil]; };
	[stage mouseMoved:[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:at(430, 90) modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0]];
	Spin(0.3);
	film(1, 0);
	[copy performClick:nil];
	// It says so for a moment only, which drawing pictures on a busy Mac can outlast.
	BOOL said = NO;
	for (int i = 0; i < 5; i++) { film(1, 0.11); said |= [copy.accessibilityLabel isEqual:@"Copied"]; }
	for (double end = CACurrentMediaTime() + 1; !said && CACurrentMediaTime() < end; Spin(0.02)) said = [copy.accessibilityLabel isEqual:@"Copied"];
	Check(@"Copy puts a picture on the clipboard, and says so", [[NSBitmapImageRep imageRepWithData:[board dataForType:NSPasteboardTypePNG]] pixelsWide] == 1648 && said);
	film(1, 0);
	Spin(1.7);
	Check(@"and then offers it again", [copy.accessibilityLabel isEqual:@"Copy"]);
	[save performClick:nil];
	Check(@"Save asks where", saved == 1 && stage.superview);
	[(id<NSSharingServicePickerDelegate>)stage sharingServicePicker:[[NSSharingServicePicker alloc] initWithItems:@[]] didChooseSharingService:[[NSSharingService alloc] initWithTitle:@"x" image:[NSImage new] alternateImage:nil handler:^{}]];
	film(9, 0.09);
	Spin(0.6);
	[stage cancelOperation:nil];
	film(5, 0.06);
	Spin(0.6);
	Check(@"Esc puts the card back, once", closed == 1 && !stage.superview);
	ArcModCardStage *second = [ArcModCardStage showOver:page art:gArt card:card save:nil closed:^{ closed++; }];
	// Put back in the middle of its first turn, it takes the short way and doesn't jump.
	Spin(0.25);
	[second close];
	Spin(0.7);
	Check(@"and can be put back while it's still turning", closed == 2 && !second.superview);
	second = [ArcModCardStage showOver:page art:gArt card:card save:nil closed:^{ closed++; }];
	[page removeFromSuperview];
	Check(@"it ends with the page", closed == 3 && second);
	[board releaseGlobally];
	return failures ? 1 : 0;
} }
