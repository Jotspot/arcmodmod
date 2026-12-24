#import "CustomIcon.h"
#import "Log.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Pictures are kept as 1024-pixel PNGs in ArcMod's data folder, so they stay when the app is rebuilt or the original is moved.
// If a chosen file is gone, ArcMod shows Arc's icon.

static NSString *const kChosenKey = @"ArcModCustomIcon";
static const NSInteger kPixels = 1024;

static NSString *Folder(void) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	return [[support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"] stringByAppendingPathComponent:@"ArcMod Icons"];
}

static NSString *PathOf(NSString *name) { return [Folder() stringByAppendingPathComponent:[name.lastPathComponent stringByAppendingPathExtension:@"png"]]; }

NSString *ArcModCustomIconName(void) {
	NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:kChosenKey];
	return name.length && [NSFileManager.defaultManager fileExistsAtPath:PathOf(name)] ? name : nil;
}

NSImage *ArcModCustomIconNamed(NSString *name) {
	NSImage *image = name.length ? [[NSImage alloc] initWithContentsOfFile:PathOf(name)] : nil;
	image.size = NSMakeSize(512, 512);
	return image.valid ? image : nil;
}

NSImage *ArcModCustomIcon(void) {
	static NSString *shown;
	static NSImage *image;
	NSString *name = ArcModCustomIconName();
	if (!name) return shown = nil, image = nil;
	if (!image || ![name isEqualToString:shown]) image = ArcModCustomIconNamed(name), shown = name;
	return image;
}

void ArcModChooseCustomIcon(NSString *name) {
	if (name) [NSUserDefaults.standardUserDefaults setObject:name forKey:kChosenKey];
	else [NSUserDefaults.standardUserDefaults removeObjectForKey:kChosenKey];
}

NSArray<NSString *> *ArcModCustomIconNames(void) {
	NSMutableArray<NSString *> *names = [NSMutableArray new];
	for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:Folder() error:NULL])
		if ([file.pathExtension isEqualToString:@"png"]) [names addObject:file.stringByDeletingPathExtension];
	return [names sortedArrayUsingSelector:@selector(compare:)]; // they start with the time they were added
}

NSBitmapImageRep *ArcModIconFromPicture(NSImage *picture) {
	NSSize size = picture.size;
	if (!picture.valid || size.width <= 0 || size.height <= 0) return nil;
	NSBitmapImageRep *(^canvas)(void (^)(void)) = ^NSBitmapImageRep *(void (^draw)(void)) {
		NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:kPixels pixelsHigh:kPixels bitsPerSample:8
			samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
		bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace] ?: bitmap;
		[NSGraphicsContext saveGraphicsState];
		NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
		NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
		draw();
		[NSGraphicsContext restoreGraphicsState];
		return bitmap;
	};
	const CGFloat side = kPixels;
	void (^drawIn)(NSRect, CGFloat) = ^(NSRect box, CGFloat scale) {
		NSSize drawn = NSMakeSize(size.width * scale, size.height * scale);
		[picture drawInRect:NSMakeRect(NSMidX(box) - drawn.width / 2, NSMidY(box) - drawn.height / 2, drawn.width, drawn.height)
			fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
	};
	// Stretched to the canvas, only to look at the picture's own corners.
	NSBitmapImageRep *corners = canvas(^{ [picture drawInRect:NSMakeRect(0, 0, side, side)]; });
	BOOL shaped = YES;
	for (int corner = 0; corner < 4; ++corner)
		shaped = shaped && [corners colorAtX:corner & 1 ? kPixels - 3 : 2 y:corner & 2 ? kPixels - 3 : 2].alphaComponent < 0.1;
	if (shaped) return canvas(^{ drawIn(NSMakeRect(0, 0, side, side), side / MAX(size.width, size.height)); });
	// Apple's icon grid: an 824-point square in 1024, with room around it.
	return canvas(^{
		NSRect box = NSMakeRect(100, 100, 824, 824);
		[[NSBezierPath bezierPathWithRoundedRect:box xRadius:185 yRadius:185] addClip];
		drawIn(box, 824 / MIN(size.width, size.height));
	});
}

NSString *ArcModAddCustomIcon(NSURL *file) {
	NSImage *picture = [[NSImage alloc] initWithContentsOfURL:file];
	// The largest version in the file, for formats like .icns.
	NSImageRep *best = nil;
	for (NSImageRep *version in picture.representations) if (version.pixelsWide > best.pixelsWide) best = version;
	if (best.pixelsWide > 0 && best.pixelsHigh > 0) {
		best.size = NSMakeSize(best.pixelsWide, best.pixelsHigh);
		picture = [[NSImage alloc] initWithSize:best.size];
		[picture addRepresentation:best];
	}
	NSData *data = [ArcModIconFromPicture(picture) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
	NSString *name = [NSString stringWithFormat:@"%012.0f-%@", NSDate.date.timeIntervalSince1970 * 10, [NSUUID.UUID.UUIDString substringToIndex:8]];
	NSError *error = nil;
	if (!data || ![NSFileManager.defaultManager createDirectoryAtPath:Folder() withIntermediateDirectories:YES attributes:nil error:&error] ||
		![data writeToFile:PathOf(name) options:NSDataWritingAtomic error:&error]) {
		ArcModLogLine(@"custom icon", [NSString stringWithFormat:@"couldn't keep the picture (%@ %ld)", error.domain ?: @"unreadable", (long)error.code]);
		return nil;
	}
	return name;
}

void ArcModRemoveCustomIcon(NSString *name) {
	[NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:PathOf(name)] resultingItemURL:nil error:NULL];
	if ([[NSUserDefaults.standardUserDefaults stringForKey:kChosenKey] isEqualToString:name]) ArcModChooseCustomIcon(nil);
}

#pragma mark - The row in Settings

static const CGFloat kCell = 52;

@interface ArcModIconButton : NSButton
@property (nonatomic, copy) NSString *name; // nil: Arc's
@property (nonatomic) BOOL chosen;
@end
@implementation ArcModIconButton
- (void)drawRect:(__unused NSRect)dirty {
	if (self.chosen) {
		NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:12 yRadius:12];
		ring.lineWidth = 2;
		[NSColor.controlAccentColor setStroke];
		[ring stroke];
	}
	[self.image drawInRect:NSInsetRect(self.bounds, 4, 4) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
		fraction:self.highlighted ? 0.6 : 1 respectFlipped:YES hints:nil];
}
- (NSSize)intrinsicContentSize { return NSMakeSize(kCell, kCell); }
@end

@interface ArcModIconRow : NSView
@property (nonatomic, strong) NSImage *arcs;
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic, strong) NSLayoutConstraint *height;
@end

@implementation ArcModIconRow
- (BOOL)isFlipped { return YES; }

- (void)fill {
	for (NSView *view in self.subviews.copy) [view removeFromSuperview];
	NSString *chosen = ArcModCustomIconName();
	[self addIcon:self.arcs name:nil label:@"Arc's icon" chosen:!chosen];
	NSUInteger number = 0;
	for (NSString *name in ArcModCustomIconNames()) {
		NSImage *image = ArcModCustomIconNamed(name);
		if (image) [self addIcon:image name:name label:[NSString stringWithFormat:@"Your icon %lu", (unsigned long)++number] chosen:[name isEqualToString:chosen]];
	}
	NSButton *add = [NSButton buttonWithTitle:@"Add…" target:self action:@selector(add:)];
	add.frame = NSMakeRect(0, 0, 64, kCell);
	add.bezelStyle = NSBezelStyleRounded;
	[self addSubview:add];
	self.needsLayout = YES;
}

- (void)addIcon:(NSImage *)image name:(NSString *)name label:(NSString *)label chosen:(BOOL)chosen {
	ArcModIconButton *button = [[ArcModIconButton alloc] initWithFrame:NSMakeRect(0, 0, kCell, kCell)];
	button.image = image;
	button.name = name;
	button.chosen = chosen;
	button.bordered = NO;
	button.target = self;
	button.action = @selector(choose:);
	button.toolTip = name ? @"Right-click to remove it" : label;
	button.accessibilityLabel = chosen ? [label stringByAppendingString:@", in use"] : label;
	if (name) {
		button.menu = [NSMenu new];
		NSMenuItem *remove = [button.menu addItemWithTitle:@"Move to Trash" action:@selector(remove:) keyEquivalent:@""];
		remove.target = self;
		remove.representedObject = name;
	}
	[self addSubview:button];
}

// Wraps onto more lines when there are many.
- (void)layout {
	[super layout];
	CGFloat x = 0, y = 0;
	for (NSView *view in self.subviews) {
		if (x > 0 && x + NSWidth(view.frame) > NSWidth(self.bounds)) x = 0, y += kCell + 6;
		view.frameOrigin = NSMakePoint(x, y);
		x += NSWidth(view.frame) + 6;
	}
	if (self.height.constant != y + kCell) self.height.constant = y + kCell;
}

- (void)choose:(ArcModIconButton *)sender { [self use:sender.name]; }
- (void)use:(NSString *)name {
	ArcModChooseCustomIcon(name);
	[self fill];
	if (self.changed) self.changed();
}

- (void)remove:(NSMenuItem *)sender {
	BOOL used = [ArcModCustomIconName() isEqualToString:sender.representedObject];
	ArcModRemoveCustomIcon(sender.representedObject);
	[self fill];
	if (used && self.changed) self.changed();
}

- (void)add:(__unused id)sender {
	NSOpenPanel *panel = [NSOpenPanel openPanel];
	panel.allowedContentTypes = @[UTTypeImage, UTTypeICNS];
	panel.message = @"Choose a picture for ArcMod's icon. A square one works best.";
	panel.prompt = @"Use as Icon";
	void (^answered)(NSModalResponse) = ^(NSModalResponse response) {
		if (response != NSModalResponseOK || !panel.URL) return;
		NSString *name = ArcModAddCustomIcon(panel.URL);
		if (name) {
			[self use:name];
			return;
		}
		NSAlert *alert = [NSAlert new];
		alert.messageText = @"Couldn't use that picture";
		alert.informativeText = @"It may be damaged, or in a format macOS can't read. Try a PNG or JPEG.";
		[alert runModal];
	};
	if (self.window) [panel beginSheetModalForWindow:self.window completionHandler:answered];
	else answered([panel runModal]);
}
@end

NSView *ArcModIconStrip(NSImage *arcs, void (^changed)(void)) {
	ArcModIconRow *row = [ArcModIconRow new];
	row.translatesAutoresizingMaskIntoConstraints = NO;
	row.arcs = arcs;
	row.changed = changed;
	row.height = [row.heightAnchor constraintEqualToConstant:kCell];
	row.height.active = YES;
	[row fill];
	return row;
}
