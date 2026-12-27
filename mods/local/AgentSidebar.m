#import "AgentSidebar.h"
#import "ArcField.h"
#import "Log.h"
#import <QuartzCore/QuartzCore.h>
#import <malloc/malloc.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Arc makes real folders only among the pinned tabs, and the user wants an agent's tabs in Today. So its folder is a view of ours in Arc's own
// list, where the tabs are: the row of one of them, the anchor, is made as tall as the folder and shows it in place of its own cell, and the
// rows of the others are hidden with AppKit's own call. They stay ordinary Today tabs, and everything is put back when the folder goes.
//
// The faces are laid over Arc's rows, not put in the pages' icons, which Arc and the engine would keep for the site.

static void Log(NSString *text) { ArcModLogLine(@"agent sidebar", text); }
static NSString *Text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }

#pragma mark - The face

enum { kPoints = 90 };
// The outline of agents/window/face.mjs's hand, from its top and leftwards, as the circle goes.
static const CGFloat kHand[kPoints][2] = {
	{10.75,2.40}, {9.81,2.89}, {9.60,3.96}, {9.60,5.06}, {9.60,6.17}, {9.60,7.28}, {9.60,8.39}, {9.60,9.49}, {9.60,10.60}, {8.90,10.59},
	{8.90,9.49}, {8.90,8.38}, {8.90,7.27}, {8.90,6.17}, {8.90,5.06}, {8.33,4.16}, {7.27,4.11}, {6.62,4.95}, {6.60,6.06}, {6.60,7.16},
	{6.60,8.27}, {6.60,9.38}, {6.60,10.48}, {6.60,11.59}, {6.60,12.70}, {6.33,13.10}, {5.59,12.27}, {4.85,11.45}, {3.86,11.04}, {2.89,11.51},
	{2.60,12.54}, {3.10,13.52}, {3.69,14.45}, {4.28,15.39}, {4.87,16.33}, {5.46,17.26}, {6.05,18.20}, {6.65,19.13}, {7.37,19.97}, {8.22,20.68},
	{9.18,21.23}, {10.22,21.59}, {11.31,21.77}, {12.42,21.79}, {13.51,21.64}, {14.57,21.30}, {15.53,20.77}, {16.37,20.04}, {17.03,19.16}, {17.50,18.16},
	{17.79,17.09}, {17.90,15.99}, {17.90,14.88}, {17.90,13.78}, {17.90,12.67}, {17.90,11.56}, {17.90,10.46}, {17.90,9.35}, {17.90,8.24}, {17.90,7.13},
	{17.58,6.11}, {16.58,5.76}, {15.72,6.39}, {15.60,7.48}, {15.60,8.59}, {15.60,9.69}, {15.54,10.79}, {14.90,10.39}, {14.90,9.28}, {14.90,8.18},
	{14.90,7.07}, {14.90,5.96}, {14.90,4.86}, {14.63,3.81}, {13.65,3.40}, {12.75,3.98}, {12.60,5.06}, {12.60,6.17}, {12.60,7.27}, {12.60,8.38},
	{12.60,9.49}, {12.60,10.59}, {11.90,10.60}, {11.90,9.49}, {11.90,8.39}, {11.90,7.28}, {11.90,6.17}, {11.90,5.06}, {11.90,3.96}, {11.69,2.89},
};

static CGPathRef Outline(BOOL hand) CF_RETURNS_RETAINED;
static CGPathRef Outline(BOOL hand) {
	CGMutablePathRef path = CGPathCreateMutable();
	for (int i = 0; i < kPoints; i++) {
		CGFloat angle = -M_PI_2 - 2 * M_PI * i / kPoints, x = hand ? kHand[i][0] : 12 + 9 * cos(angle), y = hand ? kHand[i][1] : 12 + 9 * sin(angle);
		if (i) CGPathAddLineToPoint(path, NULL, x, y); else CGPathMoveToPoint(path, NULL, x, y);
	}
	CGPathCloseSubpath(path);
	return path;
}
static CGPathRef Line(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) CF_RETURNS_RETAINED;
static CGPathRef Line(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) {
	CGMutablePathRef path = CGPathCreateMutable();
	CGPathMoveToPoint(path, NULL, x1, y1);
	CGPathAddLineToPoint(path, NULL, x2, y2);
	return path;
}

static const CGFloat kPlate = 30; // around the face's 24

@implementation ArcModAgentFace {
	BOOL _plate;
	CALayer *_all, *_gaze, *_lids;
	CAShapeLayer *_round, *_outline, *_left, *_right;
}
- (instancetype)initWithPlate:(BOOL)plate {
	if (!(self = [super initWithFrame:NSMakeRect(0, 0, 16, 16)])) return nil;
	_plate = plate, _ink = NSColor.labelColor;
	self.wantsLayer = YES;
	_all = [CALayer layer], _gaze = [CALayer layer], _lids = [CALayer layer];
	_round = [CAShapeLayer layer], _outline = [CAShapeLayer layer], _left = [CAShapeLayer layer], _right = [CAShapeLayer layer];
	for (CALayer *each in @[_all, _gaze, _lids, _round, _outline, _left, _right]) each.bounds = CGRectMake(0, 0, 24, 24), each.position = CGPointMake(12, 12);
	if (plate) {
		CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(12 - kPlate / 2, 12 - kPlate / 2, kPlate, kPlate), NULL);
		_round.path = circle;
		CGPathRelease(circle);
		[_all addSublayer:_round];
	}
	[_all addSublayer:_outline], [_all addSublayer:_gaze], [_gaze addSublayer:_lids], [_lids addSublayer:_left], [_lids addSublayer:_right];
	for (CAShapeLayer *each in @[_outline, _left, _right]) each.lineWidth = 2, each.lineCap = kCALineCapRound, each.lineJoin = kCALineJoinRound;
	[self.layer addSublayer:_all];
	self.pose = @"watch";
	return self;
}
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)layout {
	[super layout];
	[self fit];
}
- (void)setFrameSize:(NSSize)size {
	[super setFrameSize:size];
	[self fit];
}
- (void)viewDidChangeBackingProperties {
	[super viewDidChangeBackingProperties];
	[self fit];
}
- (void)fit {
	CGFloat scale = NSWidth(self.bounds) / (_plate ? kPlate : 24), sharp = self.window.backingScaleFactor ?: 2;
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_all.position = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
	_all.transform = CATransform3DMakeScale(scale, scale, 1);
	for (CAShapeLayer *each in @[_round, _outline, _left, _right]) each.contentsScale = sharp * MAX(scale, 1);
	[CATransaction commit];
}
- (void)viewDidChangeEffectiveAppearance {
	[super viewDidChangeEffectiveAppearance];
	[self paint];
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if (self.window) [self move]; // a layer forgets its motion when it's taken off the screen
}
- (void)setInk:(NSColor *)ink {
	if ([ink isEqual:_ink]) return;
	_ink = ink;
	[self paint];
}
- (void)paint {
	[self.effectiveAppearance performAsCurrentDrawingAppearance:^{
		CGColorRef ink = self->_ink.CGColor;
		self->_outline.strokeColor = self->_left.strokeColor = self->_right.strokeColor = ink;
		self->_outline.fillColor = [self->_pose isEqual:@"hand"] ? ink : NULL;
		self->_round.fillColor = ([self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua ? [NSColor colorWithWhite:0.17 alpha:1] : NSColor.whiteColor).CGColor;
	}];
}
- (void)setPose:(NSString *)pose {
	if ([pose isEqual:_pose]) return;
	BOOL was = [_pose isEqual:@"hand"], hand = [pose isEqual:@"hand"], drive = [pose isEqual:@"drive"], done = [pose isEqual:@"done"];
	_pose = [pose copy];
	CGPathRef outline = Outline(hand);
	if (was != hand && self.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
		CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"path"];
		turn.fromValue = (__bridge id)_outline.path, turn.duration = 0.45;
		turn.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3 :0 :0.2 :1];
		[_outline addAnimation:turn forKey:@"turn"];
	}
	CGPathRef left = done ? Line(7.5, 12.3, 10.7, 15.5) : drive ? Line(8.4, 11.4, 10.6, 11.4) : Line(9.5, 9.75, 9.5, 12.25);
	CGPathRef right = done ? Line(10.7, 15.5, 16.8, 9) : drive ? Line(15.6, 11.4, 13.4, 11.4) : Line(14.5, 9.75, 14.5, 12.25);
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_outline.path = outline, _left.path = left, _right.path = right;
	_outline.lineWidth = hand ? 0 : 2, _gaze.hidden = hand;
	_all.opacity = drive || [pose isEqual:@"stuck"] ? 0.7 : 1;
	[CATransaction commit];
	CGPathRelease(outline), CGPathRelease(left), CGPathRelease(right);
	[self paint];
	[self move];
}

// Where the eyes go, as in agents/styles/agent.css.
- (void)move {
	for (CALayer *each in @[_gaze, _lids, _outline]) [each removeAnimationForKey:@"move"];
	if (!self.window || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
	static NSDictionary<NSString *, NSArray *> *looks;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		looks = @{
			@"watch": @[@9, @[@0, @0.18, @0.26, @0.44, @0.52, @0.72, @0.8, @0.94, @1], @[@-1.4, @-1.4, @1.5, @1.5, @-1, @-1, @1.2, @1.2, @-1.4], @[@0.1, @0.1, @-0.2, @-0.2, @-0.2, @-0.2, @0.2, @0.2, @0.1]],
			@"read": @[@3.2, @[@0, @0.24, @0.3, @0.54, @0.6, @0.84, @0.94, @1], @[@-1.84, @1.84, @-1.84, @1.84, @-1.84, @1.84, @1.84, @-1.84], @[@-0.6, @-0.6, @0, @0, @0.6, @0.6, @0.6, @-0.6]],
			@"type": @[@0.72, @[@0, @0.2, @0.45, @0.7, @1], @[@-0.46, @-0.7, @-0.2, @-0.62, @-0.46], @[@1.1, @1.1, @1.1, @1.1, @1.1]],
			@"load": @[@2.8, @[@0, @0.18, @0.5, @0.68, @1], @[@0.58, @0.58, @-0.58, @-0.58, @0.58], @[@-1.5, @-1.5, @-1.5, @-1.5, @-1.5]],
			@"think": @[@6.4, @[@0, @0.31, @0.5, @0.81, @1], @[@1.04, @1.04, @-1.04, @-1.04, @1.04], @[@-1.1, @-1.1, @-1.1, @-1.1, @-1.1]],
		};
	});
	CAKeyframeAnimation *(^move)(NSString *, double, NSArray *, NSArray *) = ^(NSString *path, double time, NSArray *times, NSArray *values) {
		CAKeyframeAnimation *made = [CAKeyframeAnimation animationWithKeyPath:path];
		made.duration = time, made.keyTimes = times, made.values = values, made.repeatCount = HUGE_VALF;
		if (@available(macOS 12.0, *)) made.preferredFrameRateRange = CAFrameRateRangeMake(10, 30, 24);
		return made;
	};
	if ([_pose isEqual:@"hand"]) return [_outline addAnimation:move(@"transform.rotation.z", 4.68, @[@0, @0.034, @0.073, @0.107, @0.145, @1], @[@0, @-0.24, @0.17, @-0.09, @0, @0]) forKey:@"move"];
	NSArray *look = looks[[_pose isEqual:@"click"] ? @"read" : _pose];
	if (!look) return;
	NSMutableArray *points = [NSMutableArray new];
	for (NSUInteger i = 0; i < [look[1] count]; i++) [points addObject:[NSValue valueWithSize:NSMakeSize([look[2][i] doubleValue], [look[3][i] doubleValue])]];
	[_gaze addAnimation:move(@"transform.translation", [look[0] doubleValue], look[1], points) forKey:@"move"];
	[_lids addAnimation:move(@"transform.scale.y", 5.3, @[@0, @0.93, @0.96, @1], @[@1, @1, @0.08, @1]) forKey:@"move"];
}
@end

#pragma mark - Arc's folder icon

static id Held(id object, NSString *name) {
	Ivar ivar = object ? class_getInstanceVariable([object class], name.UTF8String) : NULL;
	return ivar ? object_getIvar(object, ivar) : nil;
}
static NSColor *gInk;                   // what Arc's own tabs are written in
static NSColor *gLine, *gBack, *gFront; // a folder of Arc's own in the sidebar, if there is one

// Arc's own icon view (FolderIcon.FolderIconView), open or shut as Arc's folders are. Its setter for that is Swift's alone, so its two
// halves are turned here as it does (0x101647af4). A drawing stands in for it where it isn't as expected.
@interface ArcModFolderIcon : NSView
@property (nonatomic) BOOL open;
- (void)paint;
@end
@implementation ArcModFolderIcon {
	NSView *_arcs;
	BOOL _placed;
}
- (instancetype)initWithFrame:(NSRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	self.wantsLayer = YES;
	Class class = NSClassFromString(@"FolderIcon.FolderIconView");
	BOOL known = [class isSubclassOfClass:NSView.class];
	for (NSString *name in @[@"strokeColor", @"backFillColor", @"frontFillColor", @"$__lazy_storage_$_frontContainerLayer", @"$__lazy_storage_$_backLayer"]) known = known && class_getInstanceVariable(class, name.UTF8String);
	if (known) [self addSubview:_arcs = [[class alloc] initWithFrame:self.bounds]];
	static BOOL said;
	if (!known && !said) said = YES, Log(@"Arc's folder icon wasn't found; one is drawn");
	return self;
}
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }
- (void)setFrameSize:(NSSize)size {
	[super setFrameSize:size];
	_arcs.frame = self.bounds;
}
- (void)setOpen:(BOOL)open {
	if (_placed && open == _open) return;
	_open = open;
	[self turn:_placed && self.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion];
	_placed = YES;
	self.needsDisplay = !_arcs;
}
- (void)turn:(BOOL)moves {
	CATransform3D both = CATransform3DIdentity;
	both.m34 = -1 / 350.0;
	if (_open) both = CATransform3DRotate(CATransform3DTranslate(both, 3, 0, 0), 32 * M_PI / 180, 0, 1, 0);
	[CATransaction begin];
	CATransaction.disableActions = !moves, CATransaction.animationDuration = 0.25;
	CALayer *back = Held(_arcs, @"$__lazy_storage_$_backLayer"), *front = Held(_arcs, @"$__lazy_storage_$_frontContainerLayer");
	CALayer *frontShade = Held(_arcs, @"$__lazy_storage_$_frontShadingLayer"), *backShade = Held(_arcs, @"$__lazy_storage_$_backShadingLayer");
	back.transform = _open ? CATransform3DRotate(both, 28 * M_PI / 180, 1, 0, 0) : both;
	front.transform = _open ? CATransform3DRotate(both, -30 * M_PI / 180, 1, 0, 0) : both;
	frontShade.opacity = _open ? 1 : 0, backShade.opacity = _open ? 1 : 0.2;
	[CATransaction commit];
}
- (void)paint {
	if (!_arcs) return (void)(self.needsDisplay = YES);
	NSColor *ink = gInk ?: NSColor.labelColor;
	BOOL dark = [ink colorUsingColorSpace:NSColorSpace.genericGrayColorSpace].whiteComponent > 0.5;
	NSDictionary<NSString *, NSColor *> *colors = @{@"strokeColor": gLine ?: ink, @"backFillColor": gBack ?: [ink colorWithAlphaComponent:0.25], @"frontFillColor": gFront ?: [NSColor colorWithWhite:dark ? 0.3 : 1 alpha:0.9]};
	BOOL another = NO;
	for (NSString *name in colors) {
		if ([Held(_arcs, name) isEqual:colors[name]]) continue;
		ArcModSetField(_arcs, name, colors[name]);
		another = YES;
	}
	if (another) _arcs.needsLayout = _arcs.needsDisplay = YES;
}
- (void)drawRect:(__unused NSRect)dirty {
	if (_arcs) return;
	static const CGFloat shut[][2] = {{2, 12.2}, {2, 4.3}, {3.3, 3}, {5.8, 3}, {7.3, 4.7}, {12.7, 4.7}, {14, 6}, {14, 12.2}, {12.9, 13.3}, {3.1, 13.3}};
	static const CGFloat back[][2] = {{2, 11.8}, {2, 4.3}, {3.3, 3}, {5.8, 3}, {7.3, 4.7}, {11.6, 4.7}, {12.9, 6}, {12.9, 6.9}};
	static const CGFloat front[][2] = {{2.1, 12.6}, {3.9, 7.4}, {4.9, 6.9}, {13.8, 6.9}, {14.6, 7.9}, {13, 12.5}, {11.8, 13.3}, {2.6, 13.3}};
	void (^draw)(const CGFloat (*)[2], int, BOOL) = ^(const CGFloat (*points)[2], int count, BOOL closed) {
		NSBezierPath *path = [NSBezierPath bezierPath];
		for (int i = 0; i < count; i++) {
			NSPoint point = NSMakePoint(points[i][0], points[i][1]);
			if (i) [path lineToPoint:point]; else [path moveToPoint:point];
		}
		if (closed) [path closePath];
		path.lineWidth = 1.4, path.lineCapStyle = NSLineCapStyleRound, path.lineJoinStyle = NSLineJoinStyleRound;
		[path stroke];
	};
	NSAffineTransform *fits = [NSAffineTransform transform];
	[fits scaleBy:NSWidth(self.bounds) / 16];
	[fits concat];
	[(gInk ?: NSColor.labelColor) setStroke];
	if (_open) draw(back, 8, NO), draw(front, 8, YES); else draw(shut, 10, YES);
}
@end

#pragma mark - A folder's rows

// Measured from Arc's own tabs as they are now: a row with the room after it, where the tab's plate, icon and title begin, and how it's written.
// gRow: from one row to the next; of it, gSpace isn't the row's plate, and gTop of that is above it.
static const CGFloat kMark = 8;
static CGFloat gRow = 40, gSpace, gTop, gLeft, gRight, gIconAt = 10, gTitleAt = 36, gIcon = 16;
static NSFont *gFont;
static const CGFloat kFace = 16, kEnd = 10, kIndent = 14;

@interface ArcModAgentRow : NSView
@property (nonatomic) NSString *task;
@property (nonatomic) NSNumber *page; // nil: the folder itself
@property (nonatomic, copy) void (^act)(ArcModAgentRow *row, NSString *action);
@property (nonatomic, copy) NSMenu *(^menuFor)(ArcModAgentRow *row);
@end

@implementation ArcModAgentRow {
	NSImageView *_icon;
	ArcModFolderIcon *_folder;
	NSTextField *_title, *_note;
	NSButton *_cross;
	ArcModAgentFace *_face, *_mark; // at the row's end, and on the folder
	BOOL _over, _front;
}
- (instancetype)init {
	if (!(self = [super initWithFrame:NSMakeRect(0, 0, 200, 40)])) return nil;
	self.wantsLayer = YES;
	_icon = [NSImageView new];
	_icon.imageScaling = NSImageScaleProportionallyUpOrDown;
	_title = [NSTextField labelWithString:@""], _note = [NSTextField labelWithString:@""];
	_title.lineBreakMode = NSLineBreakByTruncatingTail;
	_note.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
	_face = [[ArcModAgentFace alloc] initWithPlate:NO];
	_cross = [NSButton buttonWithImage:[[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightSemibold]] target:self action:@selector(close:)];
	_cross.bordered = NO, _cross.hidden = YES;
	_folder = [[ArcModFolderIcon alloc] initWithFrame:NSMakeRect(0, 0, 17, 17)];
	_mark = [[ArcModAgentFace alloc] initWithPlate:NO];
	for (NSView *each in @[_icon, _folder, _mark, _title, _note, _face, _cross]) [self addSubview:each];
	[self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]];
	self.accessibilityElement = YES, self.accessibilityRole = NSAccessibilityButtonRole;
	return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(__unused NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSView *)hitTest:(NSPoint)point {
	NSView *hit = [super hitTest:point];
	return !hit || hit == _cross ? hit : self;
}

- (void)showIcon:(NSImage *)icon open:(BOOL)open title:(NSString *)title note:(NSString *)note pose:(NSString *)pose front:(BOOL)front {
	NSColor *ink = gInk ?: NSColor.labelColor;
	_icon.hidden = self.page == nil, _folder.hidden = !_icon.hidden;
	_icon.image = icon, _icon.contentTintColor = [ink colorWithAlphaComponent:0.75];
	if (!self.page) _folder.open = open, [_folder paint];
	_title.stringValue = title, _note.stringValue = note;
	_title.font = gFont ?: [NSFont systemFontOfSize:13];
	_title.textColor = ink, _note.textColor = [ink colorWithAlphaComponent:0.7];
	_face.ink = ink, _cross.contentTintColor = [ink colorWithAlphaComponent:0.75];
	_mark.hidden = _folder.hidden, _mark.ink = gLine ?: ink, _mark.pose = pose.length ? pose : @"watch";
	_face.hidden = !pose.length;
	if (pose.length) _face.pose = pose;
	_front = front;
	NSString *does = self.page ? @"Close Tab" : @"Stop, and Close Its Tabs";
	_cross.toolTip = does, _cross.accessibilityLabel = does;
	self.toolTip = title;
	self.accessibilityLabel = note.length ? [NSString stringWithFormat:@"%@, %@", title, note] : title;
	self.needsLayout = YES;
	[self paint];
}
- (NSRect)plate { return NSMakeRect(gLeft, 0, MAX(0, NSWidth(self.bounds) - gLeft - gRight), NSHeight(self.bounds)); }
- (void)layout {
	[super layout];
	// A tab's cross comes in its face's place; the folder keeps its face, which is a button too.
	CGFloat middle = NSMidY(self.bounds), in = self.page ? kIndent : 0, right = NSMaxX(self.plate) - kEnd, size = self.page ? MIN(gIcon, 16) : 17;
	NSRect icon = NSMakeRect(gIconAt + in + (gIcon - size) / 2, round(middle - size / 2), size, size);
	_icon.frame = icon, _folder.frame = icon;
	// In the middle of the folder's front, which starts a quarter down (0x10164808c) and, open, turns about its corner at the lower left.
	NSPoint front = _folder.open ? NSMakePoint(3.3, 3) : NSMakePoint(0, 2.25);
	_mark.frame = NSMakeRect(NSMidX(icon) + front.x - kMark / 2, NSMidY(icon) + front.y - kMark / 2, kMark, kMark);
	BOOL face = !_face.hidden && !(_over && self.page);
	_face.frame = NSMakeRect(right - kFace, round(middle - kFace / 2), kFace, kFace);
	_face.alphaValue = face;
	if (face) right -= kFace + 8;
	_cross.hidden = !_over;
	_cross.frame = NSMakeRect(right - 19, round(middle - 10), 22, 20);
	if (_over) right -= 24;
	_note.hidden = !_note.stringValue.length || _over;
	[_note sizeToFit], [_title sizeToFit];
	CGFloat from = gTitleAt + in;
	if (!_note.hidden) {
		CGFloat wide = MIN(NSWidth(_note.frame), MAX(0, right - from - 40));
		_note.frame = NSMakeRect(right - wide, round(middle - NSHeight(_note.frame) / 2), wide, NSHeight(_note.frame));
		right -= wide + 8;
	}
	_title.frame = NSMakeRect(from, round(middle - NSHeight(_title.frame) / 2), MAX(0, right - from), NSHeight(_title.frame));
}
- (void)paint { self.needsDisplay = YES; }
- (void)drawRect:(__unused NSRect)dirty {
	if (!_front && !_over) return;
	NSColor *ink = gInk ?: NSColor.labelColor;
	CGFloat white = [ink colorUsingColorSpace:NSColorSpace.genericGrayColorSpace].whiteComponent;
	// Arc's open tab is a light plate on a light sidebar, and a faint one on a dark one.
	[(_front ? [NSColor colorWithWhite:1 alpha:white < 0.5 ? 0.85 : 0.18] : [ink colorWithAlphaComponent:0.08]) setFill];
	[[NSBezierPath bezierPathWithRoundedRect:self.plate xRadius:10 yRadius:10] fill];
}
- (void)mouseEntered:(__unused NSEvent *)event { _over = YES, self.needsLayout = YES, [self paint]; }
- (void)mouseExited:(__unused NSEvent *)event { _over = NO, self.needsLayout = YES, [self paint]; }
- (void)mouseDown:(__unused NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {
	NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
	if (!NSPointInRect(at, self.bounds)) return;
	if (!self.page && !_face.hidden && NSPointInRect(at, NSInsetRect(_face.frame, -5, -8))) return self.act(self, @"chat");
	[self accessibilityPerformPress];
}
- (BOOL)accessibilityPerformPress {
	self.act(self, self.page ? @"show" : @"fold");
	return YES;
}
- (void)close:(__unused id)sender { self.act(self, self.page ? @"close" : @"done"); }
- (NSMenu *)menuForEvent:(__unused NSEvent *)event { return self.menuFor(self); }
@end

#pragma mark - The folder of a task

@interface ArcModAgentFolder : NSView
@property (nonatomic, copy) ArcModAgentAct act;
@property (nonatomic) NSString *anchor;                 // the tab whose row it stands in
@property (nonatomic, weak) NSOutlineView *list;
@property (nonatomic) NSHashTable<NSView *> *covered;   // what of that row is hidden meanwhile
@property (nonatomic, readonly) CGFloat tall;
@property (nonatomic, copy) dispatch_block_t sized;
- (void)show:(NSDictionary *)task;
@end

@implementation ArcModAgentFolder {
	NSDictionary *_task;
	BOOL _shut;
	NSMutableDictionary<NSString *, ArcModAgentRow *> *_rows;
	NSArray<NSString *> *_order;
}
- (instancetype)init {
	if (!(self = [super initWithFrame:NSZeroRect])) return nil;
	_rows = [NSMutableDictionary new], _covered = [NSHashTable weakObjectsHashTable];
	self.autoresizingMask = NSViewWidthSizable;
	return self;
}
- (BOOL)isFlipped { return YES; }
- (CGFloat)tall { return MAX(1, _order.count) * gRow - gSpace; }

- (void)show:(NSDictionary *)task {
	_task = task;
	NSMutableArray<NSString *> *order = [NSMutableArray new];
	NSString *identifier = task[@"id"];
	NSMutableArray<NSDictionary *> *own = [NSMutableArray new];
	BOOL inside = NO, faces = [task[@"faces"] boolValue];
	for (NSDictionary *tab in task[@"tabs"]) if ([tab[@"own"] boolValue]) [own addObject:tab], inside |= [tab[@"front"] boolValue];
	ArcModAgentRow *head = [self row:identifier task:identifier page:nil];
	[head showIcon:nil open:!_shut title:Text(task[@"name"]) note:Text(task[@"note"]) pose:Text(task[@"pose"]) front:_shut && inside];
	[order addObject:identifier];
	if (!_shut) for (NSDictionary *tab in own) {
		NSString *key = [tab[@"page"] description];
		ArcModAgentRow *row = [self row:key task:identifier page:tab[@"page"]];
		[row showIcon:tab[@"icon"] open:NO title:Text(tab[@"title"]) note:@"" pose:faces ? Text(tab[@"pose"]) : @"" front:[tab[@"front"] boolValue]];
		[order addObject:key];
	}
	for (NSString *key in _rows.allKeys) if (![order containsObject:key]) [_rows[key] removeFromSuperview], [_rows removeObjectForKey:key];
	NSArray<NSString *> *before = _order;
	_order = order;
	self.needsLayout = YES;
	if ([order isEqual:before] || !self.window || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
	// Those that are new step in one after another.
	int late = 0;
	for (NSString *key in order) {
		if ([before containsObject:key]) continue;
		CALayer *layer = _rows[key].layer;
		CABasicAnimation *seen = [CABasicAnimation animationWithKeyPath:@"opacity"], *from = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
		seen.fromValue = @0, from.fromValue = @-8;
		CAAnimationGroup *in = [CAAnimationGroup animation];
		in.animations = @[seen, from], in.duration = 0.22, in.beginTime = [layer convertTime:CACurrentMediaTime() fromLayer:nil] + 0.03 * late++;
		in.fillMode = kCAFillModeBackwards, in.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
		[layer addAnimation:in forKey:@"in"];
	}
}
- (ArcModAgentRow *)row:(NSString *)key task:(NSString *)task page:(NSNumber *)page {
	ArcModAgentRow *row = _rows[key];
	if (row) return row;
	_rows[key] = row = [ArcModAgentRow new];
	row.task = task, row.page = page;
	__weak typeof(self) weakSelf = self;
	row.act = ^(ArcModAgentRow *from, NSString *action) { [weakSelf row:from did:action]; };
	row.menuFor = ^NSMenu *(ArcModAgentRow *from) { return [weakSelf menuFor:from]; };
	[self addSubview:row];
	return row;
}
- (void)row:(ArcModAgentRow *)row did:(NSString *)action {
	if (![action isEqual:@"fold"]) return self.act(row.task, action, row.page);
	_shut = !_shut;
	[self show:_task];
	self.sized();
}
- (void)layout {
	[super layout];
	NSUInteger at = 0;
	for (NSString *key in _order) _rows[key].frame = NSMakeRect(0, at++ * gRow, NSWidth(self.bounds), gRow - gSpace);
}

- (NSMenu *)menuFor:(ArcModAgentRow *)row {
	NSDictionary *task = _task;
	NSMenu *menu = [NSMenu new];
	void (^add)(NSString *, NSString *, NSNumber *) = ^(NSString *title, NSString *action, NSNumber *page) {
		NSMenuItem *item = [menu addItemWithTitle:title action:@selector(chose:) keyEquivalent:@""];
		item.target = self, item.representedObject = @[row.task, action, page ?: NSNull.null];
	};
	if (row.page) add(@"Close Tab", @"close", row.page), [menu addItem:NSMenuItem.separatorItem];
	add(@"Show Chat", @"chat", nil);
	if ([task[@"pose"] isEqual:@"drive"]) add(@"Hand Back", @"back", nil);
	if ([task[@"works"] boolValue]) add(@"Stop", @"stop", nil);
	else add(@"Close Its Tabs", @"done", nil);
	[menu addItem:NSMenuItem.separatorItem];
	add(@"Move Its Tabs out of the Folder", @"loose", nil);
	return menu;
}
- (void)chose:(NSMenuItem *)item {
	NSArray *about = item.representedObject;
	self.act(about[0], about[1], about[2] == NSNull.null ? nil : about[2]);
}
@end

#pragma mark - A face on a tab of Arc's

// At the end of a tab, as in Zen Agents: the tab's title fades before it, and it makes room for the tab's own cross under the mouse. On a
// favorite, which is an icon alone, it's at the corner.
@interface ArcModAgentBadge : NSView
- (instancetype)initAtCorner:(BOOL)corner;
- (void)show:(NSString *)pose on:(NSView *)tab;
- (void)takeOff;
@end
static NSTextField *TitleOf(NSView *cell);
@implementation ArcModAgentBadge {
	ArcModAgentFace *_face;
	NSTrackingArea *_area;
	__weak NSView *_tab, *_title;
	CAGradientLayer *_fade;
	BOOL _corner, _over;
}
- (instancetype)initAtCorner:(BOOL)corner {
	CGFloat size = corner ? 17 : kFace;
	if (!(self = [super initWithFrame:NSMakeRect(0, 0, size, size)])) return nil;
	_corner = corner;
	self.wantsLayer = YES;
	_face = [[ArcModAgentFace alloc] initWithPlate:corner];
	_face.frame = self.bounds, _face.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[self addSubview:_face];
	return self;
}
- (NSString *)pose { return _face.pose; }
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }
- (void)show:(NSString *)pose on:(NSView *)tab {
	_face.pose = pose;
	if (!_corner && gInk) _face.ink = gInk;
	if (self.superview != tab) {
		[self takeOff];
		_tab = tab;
		[tab addSubview:self positioned:NSWindowAbove relativeTo:nil];
		if (!_corner) {
			NSPoint mouse = [tab convertPoint:tab.window.mouseLocationOutsideOfEventStream fromView:nil];
			_over = tab.window.visible && NSPointInRect(mouse, tab.bounds);
			[tab addTrackingArea:_area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil]];
		}
		if (tab.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
			CABasicAnimation *seen = [CABasicAnimation animationWithKeyPath:@"opacity"];
			seen.fromValue = @0, seen.duration = 0.25;
			[self.layer addAnimation:seen forKey:@"in"];
		}
	}
	NSRect all = tab.bounds;
	CGFloat size = NSWidth(self.frame);
	NSRect place = _corner ? NSMakeRect(NSMaxX(all) - size - 3, tab.flipped ? NSMaxY(all) - size - 3 : 3, size, size) : NSMakeRect(NSMaxX(all) - kEnd - size, round(NSMidY(all) - size / 2), size, size);
	if (!NSEqualRects(self.frame, place)) self.frame = place;
	[self settle];
}
- (void)settle {
	self.alphaValue = _over ? 0 : 1;
	if (_corner) return;
	NSTextField *title = _over ? nil : TitleOf(_tab);
	if (_title != title) [self clearTitle];
	if (!title.layer || (title.layer.mask && title.layer.mask != _fade)) return;
	CGFloat ends = NSMinX([title convertRect:self.bounds fromView:self]) - 4, wide = NSWidth(title.bounds);
	if (ends >= wide || ends < 20) return [self clearTitle];
	if (!_fade) {
		_fade = [CAGradientLayer layer];
		_fade.colors = @[(id)NSColor.blackColor.CGColor, (id)NSColor.blackColor.CGColor, (id)NSColor.clearColor.CGColor];
		_fade.startPoint = CGPointMake(0, 0.5), _fade.endPoint = CGPointMake(1, 0.5);
	}
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_fade.frame = CGRectMake(0, 0, ends, NSHeight(title.bounds));
	_fade.locations = @[@0, @(MAX(0, 1 - 14 / ends)), @1];
	title.layer.mask = _fade, _title = title;
	[CATransaction commit];
}
- (void)clearTitle {
	if (_fade && _title.layer.mask == _fade) _title.layer.mask = nil;
	_title = nil;
}
- (void)takeOff {
	[self clearTitle];
	if (_area) [_tab removeTrackingArea:_area];
	_area = nil, _tab = nil, _over = NO;
	[self removeFromSuperview];
}
- (void)mouseEntered:(__unused NSEvent *)event { _over = YES, [self settle]; }
- (void)mouseExited:(__unused NSEvent *)event { _over = NO, [self settle]; }
@end

#pragma mark - In Arc's sidebar

static NSMutableDictionary<NSString *, ArcModAgentFolder *> *gFolders;    // by task
static NSMapTable<NSView *, ArcModAgentBadge *> *gFaces;                 // Arc's cell or tile → the face on it
static NSMapTable<NSOutlineView *, NSMutableDictionary *> *gFound;       // list → { id: row }, and how many rows it had when one wasn't found
static NSHashTable<NSOutlineView *> *gHiding;                            // the lists with rows that we hid
static BOOL gFixed;                                                      // rows can't be made taller here, so there are no folders

static NSViewController *Child(NSViewController *from, NSString *name, int deep) {
	if ([NSStringFromClass(from.class) hasSuffix:name]) return from;
	if (deep) for (NSViewController *child in from.childViewControllers) {
		NSViewController *found = Child(child, name, deep - 1);
		if (found) return found;
	}
	return nil;
}
// The favorites are a tray inside a page of another collection view, one page for each profile.
static void Collect(NSView *view, NSMutableArray<NSOutlineView *> *lists, NSMutableArray<NSCollectionView *> *trays) {
	if (view.hidden) return;
	if ([view isKindOfClass:NSOutlineView.class]) return [lists addObject:(NSOutlineView *)view];
	if ([view isKindOfClass:NSCollectionView.class]) [trays addObject:(NSCollectionView *)view];
	for (NSView *each in view.subviews) Collect(each, lists, trays);
}

// The row of a sidebar item, known by its id, which is in the description of the Swift value that the list has for it.
static NSInteger RowOf(NSOutlineView *list, NSString *item) {
	NSMutableDictionary *found = [gFound objectForKey:list];
	if (!found) [gFound setObject:found = [NSMutableDictionary new] forKey:list];
	// What wasn't found is looked for again after a while too: one tab can come as another goes.
	if (CACurrentMediaTime() - [found[@"since"] doubleValue] > 3) {
		for (NSString *key in found.allKeys) if ([found[key] doubleValue] < 0) [found removeObjectForKey:key];
		found[@"since"] = @(CACurrentMediaTime());
	}
	NSInteger rows = list.numberOfRows, last = [found[item] integerValue];
	BOOL (^is)(NSInteger) = ^BOOL(NSInteger row) { return [[[list itemAtRow:row] description] containsString:item]; };
	if (found[item] && last >= 0 && last < rows && is(last)) return last;
	if (found[item] && last < 0 && -last - 1 == rows) return -1; // looked for already, among as many
	for (NSInteger row = 0; row < rows; row++) if (is(row)) {
		found[item] = @(row);
		return row;
	}
	found[item] = @(-rows - 1);
	return -1;
}

// A favorite's id: its data source knows it, or its own view has it as a Swift string.
static NSString *SwiftText(id object, NSString *name) {
	Ivar ivar = class_getInstanceVariable([object class], name.UTF8String);
	if (!ivar) return nil;
	uint64_t words[2];
	memcpy(words, (const char *)(__bridge const void *)object + ivar_getOffset(ivar), sizeof words);
	uint64_t count = words[0] & 0xffffffffffff;
	// A native string of its own on the heap: the letters come after 32 bytes. Ids are 36 long; anything else is left alone.
	if (count != 36 || (words[1] >> 60 & 7)) return nil;
	const char *start = (const char *)(words[1] & 0x0fffffffffffffff);
	if (!start || malloc_size(start) < 32 + count) return nil;
	return [[NSString alloc] initWithBytes:start + 32 length:count encoding:NSUTF8StringEncoding];
}
static BOOL IsTile(NSCollectionView *tray, NSCollectionViewItem *tile, NSString *item) {
	// One favorite, and not the page that holds them all, which has every id in it.
	if (![NSStringFromClass(tile.class) hasSuffix:@"AppTrayItemViewCollectionViewItem"]) return NO;
	NSIndexPath *path = [tray indexPathForItem:tile];
	SEL asks = NSSelectorFromString(@"itemIdentifierForIndexPath:");
	for (id source in @[(id)tray.dataSource ?: NSNull.null, Held(tray.dataSource, @"_impl") ?: NSNull.null])
		if (path && [source respondsToSelector:asks] && [[((id (*)(id, SEL, id))objc_msgSend)(source, asks, path) description] containsString:item]) return YES;
	NSMutableArray<NSView *> *left = [NSMutableArray arrayWithObject:tile.view];
	for (int i = 0; left.count && i < 12; i++) {
		NSView *view = left.firstObject;
		[left removeObjectAtIndex:0];
		if ([NSStringFromClass(view.class) hasSuffix:@"AppTrayItemWrapperView"]) return [SwiftText(view, @"sidebarItemId") isEqual:item];
		[left addObjectsFromArray:view.subviews];
	}
	return NO;
}

static NSView *Descendant(NSView *view, NSString *name, int deep) {
	for (NSView *each in view.subviews) {
		if ([NSStringFromClass(each.class) hasSuffix:name]) return each;
		NSView *found = deep ? Descendant(each, name, deep - 1) : nil;
		if (found) return found;
	}
	return nil;
}
static NSTextField *TitleOf(NSView *cell) {
	for (NSView *each in cell.subviews) {
		if (each.hidden || [each isKindOfClass:ArcModAgentBadge.class]) continue;
		if ([each isKindOfClass:NSTextField.class] && [(NSTextField *)each stringValue].length) return (NSTextField *)each;
		NSTextField *found = TitleOf(each);
		if (found) return found;
	}
	return nil;
}
static NSView *IconOf(NSView *cell) {
	NSView *icon = Held(cell, @"$__lazy_storage_$_iconContainerView");
	return [icon isKindOfClass:NSView.class] && icon.superview ? icon : Descendant(cell, @"ImageContainerView", 4);
}
static ArcModAgentBadge *Badge(NSView *on, BOOL corner, NSString *pose, NSMutableSet<NSView *> *worn) {
	ArcModAgentBadge *badge = [gFaces objectForKey:on];
	if (!badge) [gFaces setObject:badge = [[ArcModAgentBadge alloc] initAtCorner:corner] forKey:on];
	[badge show:pose on:on];
	[worn addObject:on];
	return badge;
}

// Every row that we hid comes back unless it's still in a folder. Arc itself hides none.
static void Hide(NSArray<NSOutlineView *> *lists, NSSet<NSString *> *items) {
	NSMutableSet<NSOutlineView *> *all = [NSMutableSet setWithArray:lists];
	for (NSOutlineView *list in gHiding) [all addObject:list];
	for (NSOutlineView *list in all) {
		NSMutableIndexSet *wanted = [NSMutableIndexSet new];
		if ([lists containsObject:list]) for (NSString *item in items) {
			NSInteger row = RowOf(list, item);
			if (row >= 0) [wanted addIndex:(NSUInteger)row];
		}
		NSMutableIndexSet *back = [list.hiddenRowIndexes mutableCopy], *away = [wanted mutableCopy];
		[back removeIndexes:wanted], [away removeIndexes:list.hiddenRowIndexes];
		if (away.count) [gHiding addObject:list], [list hideRowsAtIndexes:away withAnimation:NSTableViewAnimationEffectFade];
		if (back.count && [gHiding containsObject:list]) [list unhideRowsAtIndexes:back withAnimation:NSTableViewAnimationEffectFade];
		if (!wanted.count) [gHiding removeObject:list];
	}
}

#pragma mark A folder in the list

static ArcModAgentFolder *FolderAt(NSOutlineView *list, id item) {
	if (!gFolders.count || !item) return nil;
	NSString *about = nil;
	for (ArcModAgentFolder *folder in gFolders.objectEnumerator)
		if (folder.list == list && folder.anchor && [about = about ?: [item description] containsString:folder.anchor]) return folder;
	return nil;
}
// The tabs whose rows are away for a folder. When Arc loads its list anew they are all back in it.
static NSSet<NSString *> *gHidden;
static void HideAgain(NSOutlineView *list, id item) {
	static BOOL soon;
	if (soon || !gHidden.count || !item) return;
	NSString *about = [item description];
	for (NSString *each in gHidden) if ([about containsString:each]) {
		soon = YES;
		dispatch_async(dispatch_get_main_queue(), ^{
			soon = NO;
			[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
				context.duration = 0;
				Hide([gHiding.allObjects ?: @[] arrayByAddingObject:list], gHidden);
			}];
			for (ArcModAgentFolder *folder in gFolders.allValues) if (folder.list == list && folder.sized) folder.sized();
		});
		return;
	}
}
static void Cover(ArcModAgentFolder *folder, NSView *view) {
	if (view == folder || view.hidden) return;
	view.hidden = YES;
	[folder.covered addObject:view];
}
static void Undress(ArcModAgentFolder *folder) {
	for (NSView *view in folder.covered) view.hidden = NO;
	[folder.covered removeAllObjects];
	[folder removeFromSuperview];
}
static void Dress(ArcModAgentFolder *folder, NSTableRowView *row) {
	if (!row) return;
	if (folder.superview != row) Undress(folder), [row addSubview:folder];
	for (NSView *each in row.subviews) Cover(folder, each);
	NSRect place = NSMakeRect(0, row.flipped ? gTop : NSHeight(row.bounds) - gTop - folder.tall, NSWidth(row.bounds), folder.tall);
	if (!NSEqualRects(folder.frame, place)) folder.frame = place;
}

typedef double (*Height)(id, SEL, id, id);
typedef id (*RowView)(id, SEL, id, id);
typedef id (*CellView)(id, SEL, id, id, id);
typedef void (*Removed)(id, SEL, id, id, NSInteger);
static Height gHeight;
static RowView gRowView;
static CellView gCellView;
static Removed gRemoved;
static double HeightOf(id self, SEL command, NSOutlineView *list, id item) {
	ArcModAgentFolder *folder = FolderAt(list, item);
	return folder ? folder.tall + gSpace - list.intercellSpacing.height : gHeight(self, command, list, item);
}
// Arc uses its row views for another row, or makes them anew, at any time; the folder goes along at once.
static id RowViewOf(id self, SEL command, NSOutlineView *list, id item) {
	NSTableRowView *row = gRowView(self, command, list, item);
	for (ArcModAgentFolder *folder in gFolders.allValues) if (row && folder.superview == row) Undress(folder);
	ArcModAgentFolder *folder = FolderAt(list, item);
	if (folder) Dress(folder, row);
	else HideAgain(list, item);
	return row;
}
static id CellViewOf(id self, SEL command, NSOutlineView *list, NSTableColumn *column, id item) {
	NSView *cell = gCellView(self, command, list, column, item);
	ArcModAgentFolder *folder = cell ? FolderAt(list, item) : nil;
	if (folder) Cover(folder, cell);
	return cell;
}
static void RowRemoved(id self, SEL command, NSOutlineView *list, NSTableRowView *row, NSInteger at) {
	for (ArcModAgentFolder *folder in gFolders.allValues) if (folder.superview == row) Undress(folder);
	gRemoved(self, command, list, row, at);
}
static BOOL Hook(NSOutlineView *list) {
	static Class hooked;
	Class class = [(id)list.delegate class];
	if (hooked) return class == hooked;
	SEL height = @selector(outlineView:heightOfRowByItem:), row = @selector(outlineView:rowViewForItem:), cell = @selector(outlineView:viewForTableColumn:item:), removed = @selector(outlineView:didRemoveRowView:forRow:);
	Method methods[] = {class_getInstanceMethod(class, height), class_getInstanceMethod(class, row), class_getInstanceMethod(class, cell), class_getInstanceMethod(class, removed)};
	for (int i = 0; i < 4; i++) if (!methods[i]) return NO;
	hooked = class;
	gHeight = (Height)method_setImplementation(methods[0], (IMP)HeightOf), gRowView = (RowView)method_setImplementation(methods[1], (IMP)RowViewOf);
	gCellView = (CellView)method_setImplementation(methods[2], (IMP)CellViewOf), gRemoved = (Removed)method_setImplementation(methods[3], (IMP)RowRemoved);
	return YES;
}

static void Resize(NSOutlineView *list, NSInteger row) {
	if (row < 0 || row >= list.numberOfRows) return;
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
		context.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || !list.window.visible ? 0 : 0.2;
		[list noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndex:(NSUInteger)row]];
	}];
}
// Its anchor's row as it should be now. NO: this list doesn't take another height.
static BOOL Settle(ArcModAgentFolder *folder) {
	NSOutlineView *list = folder.list;
	NSInteger row = folder.anchor && list ? RowOf(list, folder.anchor) : -1;
	if (row < 0) return YES;
	CGFloat wanted = folder.tall + gSpace;
	if (fabs(NSHeight([list rectOfRow:row]) - wanted) > 0.5) {
		Resize(list, row);
		if (fabs(NSHeight([list rectOfRow:row]) - wanted) > 0.5) return NO;
	}
	Dress(folder, [list rowViewAtRow:row makeIfNecessary:NO]);
	return YES;
}
static void Remove(NSString *task) {
	ArcModAgentFolder *folder = gFolders[task];
	NSOutlineView *list = folder.list;
	NSInteger row = folder.anchor && list ? RowOf(list, folder.anchor) : -1;
	Undress(folder);
	[gFolders removeObjectForKey:task];
	Resize(list, row);
}

// In the list that has its tabs, in the row of the first of them; it stays in that row for as long as the tab is there. The ids of the tabs
// whose own rows go away for it, or nil where there can't be one.
static NSArray<NSString *> *PutFolder(NSDictionary *task, NSArray<NSOutlineView *> *lists, ArcModAgentAct act) {
	NSMutableArray<NSString *> *items = [NSMutableArray new];
	for (NSDictionary *tab in task[@"tabs"]) if ([tab[@"own"] boolValue] && Text(tab[@"item"]).length) [items addObject:tab[@"item"]];
	ArcModAgentFolder *folder = gFolders[task[@"id"]];
	NSOutlineView *in = nil;
	NSString *anchor = nil;
	NSInteger first = NSIntegerMax;
	for (NSOutlineView *list in lists) {
		for (NSString *item in items) {
			NSInteger row = RowOf(list, item);
			if (row < 0) continue;
			if (folder.list == list && [item isEqual:folder.anchor]) row = -1; // stays
			if (row < first) first = row, anchor = item, in = list;
		}
		if (in) break;
	}
	if (!in || !Hook(in)) return nil;
	if (folder && (folder.list != in || ![folder.anchor isEqual:anchor])) Remove(task[@"id"]), folder.anchor = nil;
	if (!folder) folder = [ArcModAgentFolder new];
	folder.act = act, folder.list = in, folder.anchor = anchor;
	gFolders[task[@"id"]] = folder;
	[folder show:task];
	__weak ArcModAgentFolder *weakFolder = folder;
	folder.sized = ^{ if (weakFolder.superview) Settle(weakFolder); };
	return items;
}

static void Clear(void) {
	for (NSString *task in gFolders.allKeys) Remove(task);
	gHidden = nil;
	Hide(@[], [NSSet set]);
	for (ArcModAgentBadge *badge in gFaces.objectEnumerator) [badge takeOff];
	[gFaces removeAllObjects], [gFound removeAllObjects];
}

// As Arc's own tabs look now, in this theme and at this width.
static void Measure(NSArray<NSOutlineView *> *lists) {
	for (NSOutlineView *list in lists) {
		NSRange seen = [list rowsInRect:list.visibleRect];
		for (NSUInteger at = seen.location; at < NSMaxRange(seen); at++) {
			NSView *cell = [list viewAtColumn:0 row:(NSInteger)at makeIfNecessary:NO];
			NSTableRowView *row = [list rowViewAtRow:(NSInteger)at makeIfNecessary:NO];
			if (cell.hidden || ![NSStringFromClass(cell.class) hasSuffix:@"TabCellView"] || [NSStringFromClass(cell.class) hasSuffix:@"NewTabCellView"]) continue;
			NSTextField *title = TitleOf(cell);
			NSView *icon = IconOf(cell);
			if (!title || !icon || !row) continue;
			CGFloat space = list.intercellSpacing.height, tall = NSHeight([list rectOfRow:(NSInteger)at]);
			NSRect plate = [row convertRect:cell.bounds fromView:cell], picture = [row convertRect:icon.bounds fromView:icon], words = [row convertRect:title.bounds fromView:title];
			if (tall >= 24 && tall <= 56 && space >= 0 && space < 12) {
				// The rows' rects have the list's spacing in them already.
				gRow = tall;
				CGFloat rest = tall - NSHeight(plate), above = row.flipped ? NSMinY(plate) : NSHeight(row.bounds) - NSMaxY(plate);
				gSpace = rest >= 0 && rest < 12 ? rest : space, gTop = above >= 0 && above <= gSpace ? above : gSpace / 2;
			}
			if (NSMinX(plate) >= 0 && NSMinX(plate) < 24) gLeft = NSMinX(plate), gRight = MAX(0, MIN(24, NSWidth(row.bounds) - NSMaxX(plate)));
			if (NSWidth(picture) >= 12 && NSWidth(picture) <= 24 && NSMinX(picture) < 60) gIconAt = NSMinX(picture), gIcon = NSWidth(picture);
			// A tab that plays sound has its speaker between the two, which pushes its name over; that isn't the usual place.
			CGFloat gap = NSMinX(words) - NSMaxX(picture);
			if (gap > 0) gTitleAt = gap < 18 ? NSMinX(words) : NSMaxX(picture) + 10;
			gInk = title.textColor ?: gInk;
			if (title.font.pointSize >= 10 && title.font.pointSize <= 18) gFont = title.font;
			break;
		}
		for (NSUInteger at = seen.location; at < NSMaxRange(seen); at++) {
			NSView *icon = Held([list viewAtColumn:0 row:(NSInteger)at makeIfNecessary:NO], @"_iconView");
			if (![NSStringFromClass(icon.class) hasSuffix:@"FolderIconView"] || !Held(icon, @"strokeColor")) continue;
			gLine = Held(icon, @"strokeColor"), gBack = Held(icon, @"backFillColor"), gFront = Held(icon, @"frontFillColor");
			break;
		}
	}
}

void ArcModShowAgentTasks(NSArray<NSDictionary *> *tasks, NSWindow *window, ArcModAgentAct act) {
	if (!gFaces) {
		if (!tasks.count) return;
		gFaces = [NSMapTable weakToStrongObjectsMapTable], gFound = [NSMapTable weakToStrongObjectsMapTable], gHiding = [NSHashTable weakObjectsHashTable];
		gFolders = [NSMutableDictionary new];
	}
	NSViewController *sidebar = tasks.count && window.contentViewController ? Child(window.contentViewController, @"SidebarViewController", 5) : nil;
	static BOOL said;
	if (tasks.count && !sidebar && !said) said = YES, Log(@"Arc's sidebar wasn't found; no folders or faces in it");
	if (!sidebar.viewLoaded) return Clear();

	NSMutableArray<NSOutlineView *> *lists = [NSMutableArray new];
	NSMutableArray<NSCollectionView *> *trays = [NSMutableArray new];
	Collect(sidebar.view, lists, trays);
	Measure(lists);

	NSMutableSet<NSString *> *away = [NSMutableSet new], *kept = [NSMutableSet new];
	for (NSDictionary *task in tasks) {
		NSArray<NSString *> *items = [task[@"folder"] boolValue] && !gFixed ? PutFolder(task, lists, act) : nil;
		if (!items) continue;
		[kept addObject:task[@"id"]], [away addObjectsFromArray:items];
	}
	for (NSString *task in gFolders.allKeys) if (![kept containsObject:task]) Remove(task);
	NSMutableSet<NSString *> *hidden = [away mutableCopy];
	for (ArcModAgentFolder *folder in gFolders.objectEnumerator) [hidden removeObject:folder.anchor];
	gHidden = hidden;
	Hide(lists, hidden);
	for (ArcModAgentFolder *folder in gFolders.allValues) if (!Settle(folder)) {
		gFixed = YES, Log(@"Arc's list keeps its rows' height; an agent's tabs stay in it as they are");
		for (NSString *task in gFolders.allKeys) Remove(task);
		gHidden = nil;
		Hide(lists, [NSSet set]);
		[away removeAllObjects];
		break;
	}

	NSMutableSet<NSView *> *worn = [NSMutableSet new];
	for (NSDictionary *task in tasks) for (NSDictionary *tab in task[@"tabs"]) {
		NSString *item = Text(tab[@"item"]), *pose = Text(tab[@"pose"]);
		if (![task[@"faces"] boolValue] || !pose.length || !item.length || [away containsObject:item]) continue;
		for (NSOutlineView *list in lists) {
			NSInteger row = RowOf(list, item);
			NSView *cell = row < 0 ? nil : [list viewAtColumn:0 row:row makeIfNecessary:NO];
			if (cell && !cell.hidden) Badge(cell, NO, pose, worn);
		}
		for (NSCollectionView *tray in trays) for (NSCollectionViewItem *tile in tray.visibleItems) if (IsTile(tray, tile, item)) Badge(tile.view, YES, pose, worn);
	}
	for (NSView *on in gFaces.keyEnumerator.allObjects) if (![worn containsObject:on]) [[gFaces objectForKey:on] takeOff], [gFaces removeObjectForKey:on];
}
