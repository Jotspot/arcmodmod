#import "CardShare.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Arc draws the picture for sharing at 412 by 531 points, with the card, 240 by 360, in its middle.
static const CGFloat kWide = 412, kTall = 531, kCardWide = 240, kCardTall = 360, kCorner = 6, kBar = 72, kTilt = 0.2, kDrift = 14, kDense = 3; // the last: pixels for each point, half as many again as a Retina screen has

static BOOL Still(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
static CAMediaTimingFunction *Curve(CAMediaTimingFunctionName name) { return [CAMediaTimingFunction functionWithName:name]; }
static void Tap(NSHapticFeedbackPattern pattern) { [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:pattern performanceTime:NSHapticFeedbackPerformanceTimeNow]; }
// Without an animation, as every one here is spelled out.
static void Set(void (^change)(void)) {
	[CATransaction begin];
	CATransaction.disableActions = YES;
	change();
	[CATransaction commit];
}
static void Spring(CALayer *layer, NSString *path, id from, id to, double response, double damping, double delay) {
	Set(^{ [layer setValue:to forKeyPath:path]; });
	if (Still()) return;
	CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:path];
	double turn = 2 * M_PI / response;
	spring.stiffness = turn * turn, spring.damping = 2 * damping * turn;
	spring.fromValue = from, spring.toValue = to;
	spring.duration = spring.settlingDuration;
	spring.beginTime = delay > 0 ? CACurrentMediaTime() + delay : 0;
	spring.fillMode = kCAFillModeBackwards;
	[layer addAnimation:spring forKey:path];
}
static id Now(CALayer *layer, NSString *path) { return [layer.presentationLayer ?: layer valueForKeyPath:path]; }

// From 0 to 1 on a spring, one value for each sixtieth of a second.
static NSArray<NSNumber *> *Settle(double response, double damping, double time) {
	NSMutableArray *values = [NSMutableArray new];
	double turn = 2 * M_PI / response, slow = turn * sqrt(1 - damping * damping);
	for (int i = 0, frames = (int)round(time * 60); i <= frames; i++) {
		double t = i / 60.0;
		[values addObject:i == frames ? @1 : @(1 - exp(-damping * turn * t) * (cos(slow * t) + damping * turn / slow * sin(slow * t)))];
	}
	return values;
}
// Arc's own sound for a capture, unless "Play Arc sound effects" is off.
static void Click(void) {
	if ([NSUserDefaults.standardUserDefaults boolForKey:@"playUserInterfaceSoundsDisabled"]) return;
	static NSSound *sound;
	NSString *file = [[NSBundle bundleWithPath:[NSBundle.mainBundle pathForResource:@"ARC_SoundEffects" ofType:@"bundle"]] pathForResource:@"capture" ofType:@"wav"];
	if (!sound && file) sound = [[NSSound alloc] initWithContentsOfFile:file byReference:YES];
	[sound stop];
	[sound play];
}

#pragma mark - The pictures

static CGContextRef Canvas(size_t wide, size_t tall) {
	CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef context = CGBitmapContextCreate(NULL, wide, tall, 8, 0, colors, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease(colors);
	if (context) CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
	return context;
}
static id Finish(CGContextRef context) {
	id image = CFBridgingRelease(CGBitmapContextCreateImage(context));
	CGContextRelease(context);
	return image;
}
static void Round(CGContextRef context, CGRect rect, CGFloat radius) {
	CGPathRef path = CGPathCreateWithRoundedRect(rect, radius, radius, NULL);
	CGContextAddPath(context, path);
	CGPathRelease(path);
}
// The colors around the card, carried on smoothly to where it was: each point there is the middle of its neighbors.
static id Colors(CGImageRef whole) {
	enum { kAcross = 52, kDown = 67 };
	float grid[kDown][kAcross][3];
	CGContextRef context = Canvas(kAcross, kDown);
	if (!context) return nil;
	CGContextDrawImage(context, CGRectMake(0, 0, kAcross, kDown), whole);
	uint8_t *bytes = CGBitmapContextGetData(context);
	size_t row = CGBitmapContextGetBytesPerRow(context);
	int left = (int)((kWide - kCardWide) / 2 / kWide * kAcross) - 1, top = (int)((kTall - kCardTall) / 2 / kTall * kDown) - 1;
	for (int y = 0; y < kDown; y++) for (int x = 0; x < kAcross; x++) for (int c = 0; c < 3; c++) {
		BOOL under = x >= left && x < kAcross - left && y >= top && y < kDown - top;
		grid[y][x][c] = under ? 0 : bytes[(size_t)y * row + (size_t)x * 4 + (size_t)c];
		if (!under) continue;
		// To begin with, a blend of what's left and right of it.
		float part = (float)(x - left + 1) / (kAcross - 2 * left + 1);
		grid[y][x][c] = bytes[(size_t)y * row + (size_t)(left - 1) * 4 + (size_t)c] * (1 - part) + bytes[(size_t)y * row + (size_t)(kAcross - left) * 4 + (size_t)c] * part;
	}
	for (int pass = 0; pass < 500; pass++) for (int y = top; y < kDown - top; y++) for (int x = left; x < kAcross - left; x++) for (int c = 0; c < 3; c++)
		grid[y][x][c] = (grid[y - 1][x][c] + grid[y + 1][x][c] + grid[y][x - 1][c] + grid[y][x + 1][c]) / 4;
	for (int y = 0; y < kDown; y++) for (int x = 0; x < kAcross; x++) {
		for (int c = 0; c < 3; c++) bytes[(size_t)y * row + (size_t)x * 4 + (size_t)c] = (uint8_t)lroundf(grid[y][x][c]);
		bytes[(size_t)y * row + (size_t)x * 4 + 3] = 255;
	}
	id small = Finish(context);
	if (!small || !(context = Canvas((size_t)kWide * 2, (size_t)kTall * 2))) return nil;
	CGContextDrawImage(context, CGRectMake(0, 0, kWide * 2, kTall * 2), (__bridge CGImageRef)small);
	return Finish(context);
}

// On some Macs, Arc's picture comes out as one black sheet. A card always has its paper, its art and its words, so a picture that's almost
// all one color isn't one. Nor is one with black around the card: that's always one of its colors.
static BOOL Blank(CGImageRef whole) {
	enum { kAcross = 41, kDown = 53 };
	CGContextRef context = Canvas(kAcross, kDown);
	if (!context) return NO;
	CGContextDrawImage(context, CGRectMake(0, 0, kAcross, kDown), whole);
	const uint8_t *bytes = CGBitmapContextGetData(context);
	size_t row = CGBitmapContextGetBytesPerRow(context);
	int least[4] = {255, 255, 255, 255}, most[4] = {0}, edge = 0; // the last: the brightest of what's around the card
	for (size_t y = 0; y < kDown; y++) for (size_t x = 0; x < kAcross; x++) for (size_t c = 0; c < 4; c++) {
		int value = bytes[y * row + x * 4 + c];
		least[c] = MIN(least[c], value), most[c] = MAX(most[c], value);
		if (c < 3 && (x < 4 || x >= kAcross - 4 || y < 4 || y >= kDown - 4)) edge = MAX(edge, value);
	}
	CGContextRelease(context);
	return most[3] < 128 || edge < 24 || MAX(most[0] - least[0], MAX(most[1] - least[1], most[2] - least[2])) < 24;
}

@implementation ArcModCardArt {
	@public
	id _face, _reverse, _ground; // both sides, and the colors behind
	NSArray<NSColor *> *_paints;
	NSImage *_picture;
}
+ (instancetype)artFromImage:(CGImageRef)image { return [self artFrom:image png:nil]; }
+ (instancetype)artFromFile:(NSString *)file {
	NSData *data = [NSData dataWithContentsOfFile:file];
	NSBitmapImageRep *pixels = data ? [[NSBitmapImageRep alloc] initWithData:data] : nil;
	return pixels ? [self artFrom:pixels.CGImage png:data] : nil;
}
+ (instancetype)artFrom:(CGImageRef)lazy png:(NSData *)png {
	if (!lazy) return nil;
	CGFloat wide = CGImageGetWidth(lazy), tall = CGImageGetHeight(lazy), scale = wide / kWide;
	if (fabs(tall / wide - kTall / kWide) > 0.01) return nil;
	// Drawn once, here: everything after is quick.
	CGContextRef context = Canvas((size_t)wide, (size_t)tall);
	if (!context) return nil;
	CGContextDrawImage(context, CGRectMake(0, 0, wide, tall), lazy);
	id flat = Finish(context);
	CGImageRef whole = (__bridge CGImageRef)flat;
	if (!whole || Blank(whole)) return nil;
	CGRect card = CGRectMake((wide - kCardWide * scale) / 2, (tall - kCardTall * scale) / 2, kCardWide * scale, kCardTall * scale);
	id cut = CFBridgingRelease(CGImageCreateWithImageInRect(whole, CGRectIntegral(card))), ground = Colors(whole);
	if (!cut || !ground) return nil;
	NSBitmapImageRep *pixels = [[NSBitmapImageRep alloc] initWithCGImage:whole];
	NSColor *(^at)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) { return [pixels colorAtX:(NSInteger)(CGRectGetMinX(card) + x * scale) y:(NSInteger)(CGRectGetMinY(card) + y * scale)] ?: NSColor.whiteColor; };
	// Its paper, and of its art the color that differs most from that: where the art is depends on the card.
	NSColor *paper = [at(kCardWide / 2, 8) colorUsingColorSpace:NSColorSpace.sRGBColorSpace], *ink = nil;
	double most = -1;
	for (CGFloat y = 24; y < 210; y += 12) for (CGFloat x = 24; x < kCardWide - 20; x += 12) {
		NSColor *here = [at(x, y) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
		double differs = fabs(here.redComponent - paper.redComponent) + fabs(here.greenComponent - paper.greenComponent) + fabs(here.blueComponent - paper.blueComponent);
		if (here && differs > most) most = differs, ink = here;
	}
	if (!paper || !ink) return nil;
	ArcModCardArt *art = [self new];
	art->_paints = @[paper, ink, at(-40, 180), at(kCardWide / 2, 100), [ink blendedColorWithFraction:0.45 ofColor:paper] ?: ink];

	// Both sides are drawn at a little more than the size they show, with their corners in the picture.
	CGFloat sharp = 1.15 * kDense;
	CGRect side = CGRectMake(0, 0, round(kCardWide * sharp), round(kCardTall * sharp));
	context = Canvas((size_t)CGRectGetWidth(side), (size_t)CGRectGetHeight(side));
	if (!context) return nil;
	Round(context, side, kCorner * sharp);
	CGContextClip(context);
	CGContextDrawImage(context, side, (__bridge CGImageRef)cut);
	id face = Finish(context);
	// Arc's card has no back in this version. This one is printed on the same paper, in the color of the card's art: arches, like the back of a playing card.
	context = Canvas((size_t)CGRectGetWidth(side), (size_t)CGRectGetHeight(side));
	if (!context) return nil;
	Round(context, side, kCorner * sharp);
	CGContextSetFillColorWithColor(context, art->_paints[0].CGColor);
	CGContextFillPath(context);
	Round(context, CGRectInset(side, 16 * sharp, 16 * sharp), 2 * sharp);
	CGContextClip(context);
	CGContextSetFillColorWithColor(context, art->_paints[1].CGColor);
	CGContextFillRect(context, side);
	CGContextSetStrokeColorWithColor(context, art->_paints[0].CGColor);
	CGContextSetLineWidth(context, 3 * sharp);
	for (CGFloat radius = 14; radius < 420; radius += 14) CGContextStrokeEllipseInRect(context, CGRectMake((kCardWide / 2 - radius) * sharp, (16 - radius) * sharp, 2 * radius * sharp, 2 * radius * sharp));
	art->_face = face, art->_reverse = Finish(context), art->_ground = ground;
	art->_picture = [[NSImage alloc] initWithCGImage:whole size:NSMakeSize(kWide, kTall)];
	art->_png = png ?: [[[NSBitmapImageRep alloc] initWithCGImage:whole] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
	return art->_reverse && art->_png ? art : nil;
}
@end

/// Under the stage's own handling of the mouse.
@interface ArcModStagePart : NSView
@end
@implementation ArcModStagePart
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }
@end

/// White on the card's own color, as Arc has it on its banners.
@interface ArcModStageButton : NSButton
@end
@implementation ArcModStageButton {
	BOOL _hovered;
	NSTrackingArea *_over;
}
+ (instancetype)symbol:(NSString *)symbol title:(NSString *)title target:(id)target action:(SEL)action {
	ArcModStageButton *button = [self buttonWithTitle:title target:target action:action];
	button.bordered = NO;
	button.wantsLayer = YES;
	button.imagePosition = NSImageLeading;
	button.imageHugsTitle = YES;
	[button say:title symbol:symbol];
	return button;
}
- (void)say:(NSString *)title symbol:(NSString *)symbol {
	self.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold]];
	self.contentTintColor = NSColor.whiteColor;
	self.attributedTitle = [[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:title] attributes:@{NSForegroundColorAttributeName: NSColor.whiteColor, NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]}];
	self.accessibilityLabel = title;
}
- (NSSize)intrinsicContentSize { return NSMakeSize(98, 32); }
- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_over) return;
	_over = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
	[self addTrackingArea:_over];
}
- (void)mouseEntered:(__unused NSEvent *)event { _hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(__unused NSEvent *)event { _hovered = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
	[[NSColor colorWithWhite:0 alpha:self.highlighted ? 0.42 : _hovered ? 0.34 : 0.24] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:9 yRadius:9] fill];
	[super drawRect:dirty];
}
@end

@interface ArcModCardStage () <NSSharingServicePickerDelegate, NSDraggingSource, NSFilePromiseProviderDelegate>
@end
@implementation ArcModCardStage {
	ArcModCardArt *_art;
	NSRect _start; // where the card is on the page
	void (^_save)(void), (^_closed)(void);
	ArcModStagePart *_back, *_front; // what the colors and the card are in
	NSView *_grain;
	CALayer *_ground, *_space, *_lift, *_shade; // the colors; the card's depth, all of the card, and its shadow
	CATransformLayer *_lean, *_flip; // both sides of the card, as the pointer tilts them and as they turn over
	CALayer *_face;
	CAGradientLayer *_shine;
	CAShapeLayer *_hole;
	NSArray<ArcModStageButton *> *_buttons;
	NSStackView *_bar;
	NSTrackingArea *_over;
	NSPoint _pressed;
	BOOL _closing;
	NSUInteger _copies;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

+ (instancetype)showOver:(NSView *)page art:(ArcModCardArt *)art card:(NSRect)card save:(void (^)(void))save closed:(void (^)(void))closed {
	if (!art) return nil;
	ArcModCardStage *stage = [[self alloc] initWithFrame:page.bounds];
	stage.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	stage.board = NSPasteboard.generalPasteboard;
	stage->_art = art;
	stage->_start = [stage flip:card in:page];
	stage->_save = [save copy], stage->_closed = [closed copy];
	[stage build];
	[page addSubview:stage positioned:NSWindowAbove relativeTo:nil];
	[stage.window makeFirstResponder:stage];
	[stage open];
	return stage;
}
- (NSRect)flip:(NSRect)rect in:(NSView *)page { return page.flipped ? rect : NSMakeRect(NSMinX(rect), NSHeight(page.bounds) - NSMaxY(rect), NSWidth(rect), NSHeight(rect)); }

- (void)build {
	self.wantsLayer = YES;
	self.layer.masksToBounds = YES;
	_back = [[ArcModStagePart alloc] initWithFrame:self.bounds], _front = [[ArcModStagePart alloc] initWithFrame:self.bounds];
	for (ArcModStagePart *part in @[_back, _front]) {
		part.wantsLayer = YES;
		part.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[self addSubview:part];
	}
	_ground = [CALayer layer];
	_ground.contents = _art->_ground;
	_ground.contentsGravity = kCAGravityResizeAspectFill;
	[_back.layer addSublayer:_ground];
	_hole = [CAShapeLayer layer]; // only while the colors spread

	_space = [CALayer layer];
	CATransform3D depth = CATransform3DIdentity;
	depth.m34 = -1.0 / 700;
	_lift = [CALayer layer];
	_lift.bounds = CGRectMake(0, 0, kCardWide, kCardTall);
	_shade = [CALayer layer];
	_shade.frame = _lift.bounds;
	_shade.shadowOpacity = 0;
	_shade.shadowRadius = 22;
	_shade.shadowOffset = CGSizeMake(0, 16);
	CGPathRef outline = CGPathCreateWithRoundedRect(CGRectInset(_lift.bounds, 2, 2), kCorner, kCorner, NULL);
	_shade.shadowPath = outline;
	CGPathRelease(outline);
	_lean = [CATransformLayer layer], _flip = [CATransformLayer layer];
	_lean.frame = _flip.frame = _lift.bounds;
	CALayer *stand = [CALayer layer]; // its depth is its own, so that a card that turns never goes through its shadow
	stand.frame = _lift.bounds;
	stand.sublayerTransform = depth;
	_face = [CALayer layer];
	_face.contents = _art->_face;
	CALayer *behind = [CALayer layer];
	behind.contents = _art->_reverse;
	behind.transform = CATransform3DMakeRotation(M_PI, 0, 1, 0);
	for (CALayer *one in @[behind, _face]) {
		one.frame = _lift.bounds;
		one.doubleSided = NO;
		one.allowsEdgeAntialiasing = YES;
		[_flip addSublayer:one];
	}
	_shine = [CAGradientLayer layer]; // light on the card's face, which moves as it's tilted
	_shine.type = kCAGradientLayerRadial;
	_shine.colors = @[(id)[NSColor colorWithWhite:1 alpha:0.5].CGColor, (id)[NSColor colorWithWhite:1 alpha:0].CGColor];
	_shine.frame = _lift.bounds;
	_shine.cornerRadius = kCorner;
	_shine.opacity = 0;
	[self light:CGPointMake(0.5, 0.5)];
	[_face addSublayer:_shine];
	[_lean addSublayer:_flip];
	[_lift addSublayer:_shade];
	[stand addSublayer:_lean];
	[_lift addSublayer:stand];
	[_space addSublayer:_lift];
	[_front.layer addSublayer:_space];
	// What's tilted is first drawn flat, at the scale its layers say they have. That's 1 for a new layer, half of a Retina screen's.
	for (CALayer *layer in @[_ground, _space, _lift, _shade, stand, _lean, _flip, _face, behind, _shine]) layer.contentsScale = layer.rasterizationScale = kDense;

	_buttons = @[[ArcModStageButton symbol:@"doc.on.doc" title:@"Copy" target:self action:@selector(copy:)], [ArcModStageButton symbol:@"square.and.arrow.down" title:@"Save\u2026" target:self action:@selector(save:)],
		[ArcModStageButton symbol:@"square.and.arrow.up" title:@"Share\u2026" target:self action:@selector(share:)]];
	_bar = [NSStackView stackViewWithViews:_buttons];
	_bar.spacing = 8;
	_bar.wantsLayer = YES;
	[self addSubview:_bar];
	self.accessibilityRole = NSAccessibilityGroupRole;
	self.accessibilityLabel = @"Share your card";
}

// The light's middle, as a part of the card.
- (void)light:(CGPoint)middle {
	_shine.startPoint = middle;
	_shine.endPoint = CGPointMake(middle.x + 230 / kCardWide, middle.y + 230 / kCardTall);
}

#pragma mark - Where things are

- (CGFloat)scale { return MIN(1.15, MAX(0.5, (NSHeight(self.bounds) - kBar - 56) / kCardTall)); }
- (CGPoint)middle { return CGPointMake(NSMidX(self.bounds), 28 + (NSHeight(self.bounds) - kBar - 28) / 2); }
- (CGPoint)home { return CGPointMake(NSMidX(_start), NSMidY(_start)); }
- (CGFloat)homeScale { return NSWidth(_start) / kCardWide; }
- (id)circle:(CGFloat)radius { return CFBridgingRelease(CGPathCreateWithEllipseInRect(CGRectMake(self.home.x - radius, self.home.y - radius, 2 * radius, 2 * radius), NULL)); }
- (CGFloat)far { return hypot(MAX(self.home.x, NSWidth(self.bounds) - self.home.x), MAX(self.home.y, NSHeight(self.bounds) - self.home.y)) + 20; }
- (void)layout {
	[super layout];
	NSSize bar = _bar.fittingSize;
	_bar.frame = NSMakeRect(round((NSWidth(self.bounds) - bar.width) / 2), NSHeight(self.bounds) - kBar + 12, bar.width, bar.height);
	if (_closing) return;
	Set(^{
		self->_ground.frame = NSInsetRect(self.bounds, -kDrift, -kDrift);
		self->_space.frame = self->_hole.frame = self.bounds;
		self->_lift.position = self.middle;
		[self->_lift setValue:@(self.scale) forKeyPath:@"transform.scale"];
	});
}

#pragma mark - Coming and going

- (void)open {
	[self layoutSubtreeIfNeeded];
	Tap(NSHapticFeedbackPatternAlignment);
	if (Still()) {
		_shade.shadowOpacity = 0.3f;
		CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.fromValue = @0, fade.duration = 0.2;
		return [self.layer addAnimation:fade forKey:@"fade"];
	}
	// The colors spread from behind the card.
	CABasicAnimation *spread = [CABasicAnimation animationWithKeyPath:@"path"];
	spread.fromValue = [self circle:NSWidth(_start) * 0.3];
	spread.toValue = [self circle:self.far];
	spread.duration = 0.5;
	spread.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3f :0 :0.1f :1];
	_hole.path = (__bridge CGPathRef)[self circle:self.far];
	_back.layer.mask = _hole;
	[CATransaction begin];
	CATransaction.completionBlock = ^{ if (!self->_closing) self->_back.layer.mask = nil; };
	[_hole addAnimation:spread forKey:@"spread"];
	[CATransaction commit];
	// The card comes up, turns over once, and settles.
	Spring(_lift, @"position", [NSValue valueWithPoint:self.home], [NSValue valueWithPoint:self.middle], 0.5, 0.72, 0);
	Spring(_lift, @"transform.scale", @(self.homeScale), @(self.scale), 0.5, 0.62, 0);
	Spring(_shade, @"shadowOpacity", @0, @0.3, 0.5, 1, 0);
	[self turnOver:-1];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ [self grain]; });
	// The buttons follow, one after the other.
	[_buttons enumerateObjectsUsingBlock:^(ArcModStageButton *button, NSUInteger index, __unused BOOL *stop) {
		double delay = 0.25 + 0.05 * (double)index;
		Spring(button.layer, @"sublayerTransform.translation.y", @24, @0, 0.4, 0.7, delay);
		CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.fromValue = @0, fade.duration = 0.2, fade.beginTime = CACurrentMediaTime() + delay, fade.fillMode = kCAFillModeBackwards;
		[button.layer addAnimation:fade forKey:@"fade"];
	}];
}
// Once around, on a spring. More turns can be added while it's still going.
- (void)turnOver:(int)way {
	if (Still()) return;
	double time = 1.1;
	NSMutableArray *angles = [NSMutableArray new], *widths = [NSMutableArray new];
	for (NSNumber *part in Settle(0.85, 0.72, time)) {
		double angle = 2 * M_PI * way * (part.doubleValue - 1);
		[angles addObject:@(angle)], [widths addObject:@(MAX(0.12, fabs(cos(angle))))];
	}
	CAKeyframeAnimation *turn = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.y"], *shade = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale.x"];
	turn.values = angles, shade.values = widths;
	turn.duration = shade.duration = time;
	turn.additive = YES;
	[_flip addAnimation:turn forKey:nil];
	[_shade addAnimation:shade forKey:@"turn"];
	[self sweep:0.4];
}
// Light passes over the card once.
- (void)sweep:(double)delay {
	if (Still()) return;
	CABasicAnimation *from = [CABasicAnimation animationWithKeyPath:@"startPoint"], *to = [CABasicAnimation animationWithKeyPath:@"endPoint"];
	CGPoint first = CGPointMake(-0.7, -0.3), last = CGPointMake(1.8, 1.3);
	CGFloat x = 230 / kCardWide, y = 230 / kCardTall;
	from.fromValue = [NSValue valueWithPoint:first], from.toValue = [NSValue valueWithPoint:last];
	to.fromValue = [NSValue valueWithPoint:NSMakePoint(first.x + x, first.y + y)], to.toValue = [NSValue valueWithPoint:NSMakePoint(last.x + x, last.y + y)];
	CAKeyframeAnimation *light = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
	light.values = @[@0, @1, @0];
	CAAnimationGroup *all = [CAAnimationGroup animation];
	all.animations = @[from, to, light];
	all.duration = 0.65;
	all.beginTime = CACurrentMediaTime() + delay;
	all.timingFunction = Curve(kCAMediaTimingFunctionEaseInEaseOut);
	[_shine addAnimation:all forKey:@"sweep"];
}
// Arc's own film grain, from its welcome: four large pictures in turn. It comes once the card is on its way, as reading them takes a moment, and fades in by itself.
- (void)grain {
	Class grain = NSClassFromString(@"_TtC5ARCUI21AnimatedGrainViewImpl");
	if (_grain || _closing || !self.window || Still() || ![grain isSubclassOfClass:NSView.class]) return;
	_grain = [[grain alloc] initWithFrame:self.bounds];
	_grain.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	_grain.alphaValue = 0.6; // Arc's 0.4 is for its dark welcome; over a card's colors that's milky
	[_back addSubview:_grain];
}
- (void)finish {
	if (!self.superview) return;
	void (^closed)(void) = _closed;
	_closed = nil;
	[self removeFromSuperview];
	if (closed) closed();
}
- (void)close {
	if (_closing) return;
	_closing = YES;
	double time = Still() ? 0.15 : 0.38;
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) { context.duration = 0.12; self->_bar.animator.alphaValue = 0; } completionHandler:nil];
	if (Still()) {
		CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.toValue = @0, fade.duration = time, fade.fillMode = kCAFillModeForwards, fade.removedOnCompletion = NO;
		[self.layer addAnimation:fade forKey:@"fade"];
	} else {
		CABasicAnimation *shrink = [CABasicAnimation animationWithKeyPath:@"path"];
		shrink.fromValue = (_back.layer.mask ? Now(_hole, @"path") : nil) ?: [self circle:self.far], shrink.toValue = [self circle:1];
		shrink.duration = time - 0.04;
		shrink.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.5f :0 :0.2f :1];
		[_hole addAnimation:shrink forKey:@"spread"];
		Set(^{ self->_hole.path = (__bridge CGPathRef)[self circle:1]; self->_back.layer.mask = self->_hole; });
		[self tilt:CGPointZero time:0.15];
		// Still turning: the short way back to its face.
		if (_flip.animationKeys.count) {
			CATransform3D now = (_flip.presentationLayer ?: _flip).transform;
			[_flip removeAllAnimations];
			[_shade removeAnimationForKey:@"turn"];
			Spring(_flip, @"transform.rotation.y", @(atan2(-now.m13, now.m11)), @0, 0.3, 0.9, 0);
		}
		Spring(_lift, @"position", Now(_lift, @"position"), [NSValue valueWithPoint:self.home], 0.34, 0.86, 0);
		Spring(_lift, @"transform.scale", Now(_lift, @"transform.scale"), @(self.homeScale), 0.34, 0.86, 0);
		Spring(_shade, @"shadowOpacity", Now(_shade, @"shadowOpacity"), @0, 0.3, 1, 0);
	}
	// It holds on to itself until the card is back.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(time * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (self.superview) Tap(NSHapticFeedbackPatternLevelChange);
		[self finish];
	});
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if (!self.window && _closed) { void (^closed)(void) = _closed; _closed = nil; _closing = YES; closed(); }
}
- (void)cancelOperation:(__unused id)sender { [self close]; }

#pragma mark - In the hand

- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_over) return;
	_over = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
	[self addTrackingArea:_over];
}
// `lean` is from -1 to 1 each way: the side under the pointer goes down, and the light and the shadow with it.
- (void)tilt:(CGPoint)lean time:(double)time {
	if (Still()) return;
	NSDictionary *turns = @{@"transform.rotation.y": @(kTilt * lean.x), @"transform.rotation.x": @(-kTilt * lean.y)};
	for (NSString *path in turns) {
		CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:path];
		turn.fromValue = Now(_lean, path);
		turn.duration = time;
		turn.timingFunction = Curve(kCAMediaTimingFunctionEaseOut);
		Set(^{ [self->_lean setValue:turns[path] forKeyPath:path]; });
		[_lean addAnimation:turn forKey:path];
	}
	[CATransaction begin];
	CATransaction.animationDuration = time;
	CATransaction.animationTimingFunction = Curve(kCAMediaTimingFunctionEaseOut);
	[self light:CGPointMake(0.5 + 0.5 * lean.x, 0.5 + 0.5 * lean.y)];
	_ground.position = CGPointMake(NSMidX(self.bounds) - kDrift * lean.x, NSMidY(self.bounds) - kDrift * lean.y); // further away than the card
	_shine.opacity = (float)MIN(0.55, 0.55 * hypot(lean.x, lean.y));
	_shade.shadowOffset = CGSizeMake(-10 * lean.x, 16 - 6 * lean.y);
	[CATransaction commit];
}
- (BOOL)onCard:(NSPoint)point {
	CGFloat scale = self.scale;
	return NSPointInRect(point, NSMakeRect(self.middle.x - kCardWide * scale / 2, self.middle.y - kCardTall * scale / 2, kCardWide * scale, kCardTall * scale));
}
- (void)mouseMoved:(NSEvent *)event {
	if (_closing) return;
	NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	CGFloat x = (point.x - self.middle.x) / (kCardWide * self.scale / 2), y = (point.y - self.middle.y) / (kCardTall * self.scale / 2);
	// It follows the pointer over it, and less and less beside it.
	CGFloat out = MAX(1, MAX(fabs(x), fabs(y))), hold = 1 / (out * out);
	[self tilt:CGPointMake(x * hold, y * hold) time:out > 1 ? 0.25 : 0.12];
}
- (void)mouseExited:(__unused NSEvent *)event { if (!_closing) [self tilt:CGPointZero time:0.4]; }
- (void)mouseDown:(NSEvent *)event {
	_pressed = [self convertPoint:event.locationInWindow fromView:nil];
	if ([self onCard:_pressed]) Spring(_lift, @"transform.scale", Now(_lift, @"transform.scale"), @(self.scale * 0.95), 0.3, 0.6, 0);
}
- (void)mouseUp:(__unused NSEvent *)event {
	if (_closing) return;
	// A click turns it over, away from the side that was pushed.
	if ([self onCard:_pressed]) { Spring(_lift, @"transform.scale", Now(_lift, @"transform.scale"), @(self.scale), 0.35, 0.5, 0); Tap(NSHapticFeedbackPatternAlignment); [self turnOver:_pressed.x < self.middle.x ? -1 : 1]; }
	else [self close];
}
// Dragged out, it's a picture for any app.
- (void)mouseDragged:(NSEvent *)event {
	NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	if (_closing || ![self onCard:_pressed] || hypot(point.x - _pressed.x, point.y - _pressed.y) < 4) return;
	NSFilePromiseProvider *file = [[NSFilePromiseProvider alloc] initWithFileType:UTTypePNG.identifier delegate:self];
	NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:file];
	CGFloat tall = 200, wide = tall * kWide / kTall;
	[item setDraggingFrame:NSMakeRect(point.x - wide / 2, point.y - tall / 2, wide, tall) contents:_art->_picture];
	_pressed = NSMakePoint(-1, -1);
	NSDraggingSession *session = [self beginDraggingSessionWithItems:@[item] event:event source:self];
	session.animatesToStartingPositionsOnCancelOrFail = YES;
}
- (NSDragOperation)draggingSession:(__unused NSDraggingSession *)session sourceOperationMaskForDraggingContext:(__unused NSDraggingContext)context { return NSDragOperationCopy; }
- (void)draggingSession:(__unused NSDraggingSession *)session endedAtPoint:(__unused NSPoint)point operation:(NSDragOperation)operation {
	if (_closing) return;
	Spring(_lift, @"transform.scale", Now(_lift, @"transform.scale"), @(self.scale), 0.35, 0.5, 0);
	if (operation != NSDragOperationNone) Tap(NSHapticFeedbackPatternGeneric);
}
- (NSString *)filePromiseProvider:(__unused NSFilePromiseProvider *)provider fileNameForType:(__unused NSString *)type { return @"Arc Card.png"; }
- (void)filePromiseProvider:(__unused NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url completionHandler:(void (^)(NSError *))done {
	NSError *error = nil;
	[_art.png writeToURL:url options:NSDataWritingAtomic error:&error];
	done(error);
}
#pragma mark - The buttons

// A second card comes off the first and goes into the button, which then says so.
- (void)copy:(__unused id)sender {
	NSData *data = _closing ? nil : _art.png;
	if (!data) return NSBeep();
	[self.board clearContents];
	if (![self.board setData:data forType:NSPasteboardTypePNG]) return NSBeep();
	Click();
	ArcModStageButton *button = _buttons.firstObject;
	NSUInteger copy = ++_copies;
	double time = Still() ? 0 : 0.42;
	if (!Still()) {
		CALayer *twin = [CALayer layer];
		twin.contents = _face.contents;
		twin.bounds = _lift.bounds;
		NSRect goal = [self convertRect:button.bounds fromView:button];
		CGPoint to = CGPointMake(NSMidX(goal), NSMidY(goal)), from = self.middle;
		Set(^{ twin.position = to; twin.opacity = 0; [self->_front.layer addSublayer:twin]; });
		CGMutablePathRef arc = CGPathCreateMutable();
		CGPathMoveToPoint(arc, NULL, from.x, from.y);
		CGPathAddQuadCurveToPoint(arc, NULL, from.x - 210, from.y - 40, to.x, to.y);
		CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
		fly.path = arc;
		CGPathRelease(arc);
		CABasicAnimation *shrink = [CABasicAnimation animationWithKeyPath:@"transform.scale"], *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
		shrink.fromValue = @(self.scale), shrink.toValue = @0.07;
		turn.fromValue = @0, turn.toValue = @-0.35;
		CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
		fade.values = @[@1, @1, @0], fade.keyTimes = @[@0, @0.85, @1];
		CAAnimationGroup *all = [CAAnimationGroup animation];
		all.animations = @[fly, shrink, turn, fade];
		all.duration = time;
		all.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.45f :0 :0.65f :1];
		[CATransaction begin];
		CATransaction.completionBlock = ^{ [twin removeFromSuperlayer]; };
		[twin addAnimation:all forKey:@"copy"];
		[CATransaction commit];
		Spring(_lift, @"transform.scale", @(self.scale * 0.96), @(self.scale), 0.4, 0.5, 0);
	}
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(time * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (self->_closing) return;
		[button say:@"Copied" symbol:@"checkmark"];
		Tap(NSHapticFeedbackPatternLevelChange);
		[self nudge:button];
	});
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((time + 1.6) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (copy == self->_copies) [button say:@"Copy" symbol:@"doc.on.doc"]; });
}
- (void)nudge:(NSView *)button {
	if (Still()) return;
	CGFloat x = NSWidth(button.bounds) / 2, y = NSHeight(button.bounds) / 2;
	CATransform3D wide = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), 1.09, 1.09, 1), -x, -y, 0);
	Spring(button.layer, @"transform", [NSValue valueWithCATransform3D:wide], [NSValue valueWithCATransform3D:CATransform3DIdentity], 0.35, 0.45, 0);
}
- (void)save:(__unused id)sender { if (!_closing && _save) _save(); }
- (void)share:(NSButton *)sender {
	if (_closing) return;
	NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:@[_art->_picture]];
	picker.delegate = self;
	[picker showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMinY];
}
- (void)sharingServicePicker:(__unused NSSharingServicePicker *)picker didChooseSharingService:(NSSharingService *)service { if (service) [self send]; }
// Off it goes, over the top, and the next one comes up.
- (void)send {
	if (_closing) return;
	Tap(NSHapticFeedbackPatternLevelChange);
	if (Still()) return;
	CGPoint middle = self.middle;
	CABasicAnimation *up = [CABasicAnimation animationWithKeyPath:@"position.y"], *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
	up.toValue = @(-kCardTall), turn.toValue = @0.22;
	CAAnimationGroup *away = [CAAnimationGroup animation];
	away.animations = @[up, turn];
	away.duration = 0.38;
	away.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.55f :-0.35f :0.8f :0.4f]; // it dips first
	away.fillMode = kCAFillModeForwards, away.removedOnCompletion = NO;
	[_lift addAnimation:away forKey:@"away"];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (!self->_closing) [self paper]; });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[self->_lift removeAnimationForKey:@"away"];
		if (self->_closing) return;
		Spring(self->_lift, @"position", [NSValue valueWithPoint:NSMakePoint(middle.x, NSHeight(self.bounds) + kCardTall)], [NSValue valueWithPoint:self.middle], 0.55, 0.74, 0);
		[self sweep:0.25];
	});
}
// Bits of paper in the card's colors come down from where it left.
- (void)paper {
	CGContextRef context = Canvas(16, 24);
	if (!context) return;
	CGContextSetGrayFillColor(context, 1, 1);
	Round(context, CGRectMake(1, 1, 14, 22), 3);
	CGContextFillPath(context);
	id bit = Finish(context);
	NSMutableArray *cells = [NSMutableArray new];
	for (NSColor *paint in _art->_paints) {
		CAEmitterCell *cell = [CAEmitterCell emitterCell];
		cell.contents = bit;
		cell.contentsScale = 2;
		cell.color = paint.CGColor;
		cell.birthRate = 170;
		cell.lifetime = 2.6f;
		cell.velocity = 330, cell.velocityRange = 190;
		cell.emissionLongitude = M_PI_2; // down
		cell.emissionRange = M_PI * 0.85;
		cell.yAcceleration = 420;
		cell.spin = 0, cell.spinRange = 11;
		cell.scale = 1, cell.scaleRange = 0.45;
		cell.alphaSpeed = -0.35f;
		[cells addObject:cell];
	}
	CAEmitterLayer *rain = [CAEmitterLayer layer];
	rain.frame = self.bounds;
	rain.emitterPosition = CGPointMake(NSMidX(self.bounds), 6);
	rain.emitterSize = CGSizeMake(kCardWide, 1);
	rain.emitterShape = kCAEmitterLayerLine;
	rain.emitterCells = cells;
	rain.beginTime = CACurrentMediaTime();
	Set(^{ [self->_front.layer addSublayer:rain]; });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ Set(^{ rain.birthRate = 0; }); });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [rain removeFromSuperlayer]; });
}
@end
