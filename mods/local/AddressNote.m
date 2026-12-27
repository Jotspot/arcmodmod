#import "AddressNote.h"
#import <QuartzCore/QuartzCore.h>

static NSView *Find(NSView *view, NSString *name) {
	if ([NSStringFromClass(view.class) isEqualToString:name]) return view;
	for (NSView *child in view.subviews) {
		NSView *found = Find(child, name);
		if (found) return found;
	}
	return nil;
}

#pragma mark - The theme

static NSDictionary *Dictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static NSArray *Array(id value) { return [value isKindOfClass:NSArray.class] ? value : nil; }
// {"single": {"_0": x}}, or {"appearanceBased": {"light": x, "dark": x}}
static NSDictionary *ForAppearance(id value, BOOL dark) {
	NSDictionary *both = Dictionary(Dictionary(value)[@"appearanceBased"]);
	return Dictionary(both ? both[dark ? @"dark" : @"light"] : Dictionary(Dictionary(value)[@"single"])[@"_0"]);
}
static double Light(NSColor *color) {
	NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	double (^part)(double) = ^(double c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); };
	return 0.2126 * part(rgb.redComponent) + 0.7152 * part(rgb.greenComponent) + 0.0722 * part(rgb.blueComponent);
}
static double Contrast(NSColor *one, NSColor *other) {
	double a = Light(one), b = Light(other);
	return (MAX(a, b) + 0.05) / (MIN(a, b) + 0.05);
}

NSColor *ArcModYellowOn(NSColor *behind) {
	NSColor *bright = [NSColor colorWithSRGBRed:1 green:0.86 blue:0.2 alpha:1], *amber = [NSColor colorWithSRGBRed:0.5 green:0.35 blue:0 alpha:1], *deep = [NSColor colorWithSRGBRed:0.24 green:0.16 blue:0 alpha:1];
	NSColor *rgb = [behind colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	if (!rgb) return bright;
	// Next to blue or purple, yellow stands out by its hue as well, so it needs less contrast there than on a warm theme.
	BOOL warm = rgb.saturationComponent > 0.15 && rgb.hueComponent > 0.04 && rgb.hueComponent < 0.3;
	if (Contrast(bright, rgb) >= (warm ? 3 : 1.9)) return bright;
	return Contrast(amber, rgb) >= 4 ? amber : deep;
}

NSColor *ArcModThemeColor(NSData *windows, NSData *sidebar, BOOL dark, BOOL *lightWords) {
	id space = windows ? Dictionary([NSJSONSerialization JSONObjectWithData:windows options:0 error:NULL])[@"lastFocusedSpaceID"] : nil;
	NSDictionary *saved = sidebar ? Dictionary([NSJSONSerialization JSONObjectWithData:sidebar options:0 error:NULL]) : nil;
	NSDictionary *background = nil;
	for (id container in Array(Dictionary(saved[@"sidebar"])[@"containers"])) for (id each in Array(Dictionary(container)[@"spaces"]))
		if (space && [Dictionary(each)[@"id"] isEqual:space]) background = ForAppearance(Dictionary(Dictionary(Dictionary(each)[@"customInfo"])[@"windowTheme"])[@"background"], dark);
	NSDictionary *style = Dictionary(Dictionary(Dictionary(background[@"style"])[@"color"])[@"_0"]), *kind = Dictionary(Dictionary(style.allValues.firstObject)[@"_0"]);
	NSArray *colors = Dictionary(kind[@"color"]) ? @[kind[@"color"]] : Array(kind[@"baseColors"]);
	double sum[3] = {0, 0, 0};
	NSUInteger count = 0;
	for (id color in colors) {
		NSUInteger at = 0;
		for (NSString *part in @[@"red", @"green", @"blue"]) { id value = Dictionary(color)[part]; if ([value isKindOfClass:NSNumber.class]) sum[at] += MIN(1, MAX(0, [value doubleValue])); at++; }
		count++;
	}
	if (!count) return nil;
	if (lightWords) *lightWords = [background[@"contentOverBackgroundAppearance"] isEqual:@"dark"];
	// The address lies in a darker field. Measured in December 2026: a saved 0.57 0.71 0.89 was 0.49 0.55 0.64 there.
	double field = 0.82 / (double)count;
	return [NSColor colorWithSRGBRed:sum[0] * field green:sum[1] * field blue:sum[2] * field alpha:1];
}
// Read again only when Arc has written them.
static NSColor *Behind(BOOL dark, BOOL *lightWords) {
	static NSDate *read[2];
	static NSColor *known;
	static BOOL light, knownDark;
	static NSTimeInterval looked;
	if (NSProcessInfo.processInfo.systemUptime - looked > 2 || knownDark != dark) {
		looked = NSProcessInfo.processInfo.systemUptime;
		NSString *folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"];
		NSString *paths[2] = {[folder stringByAppendingPathComponent:@"StorableWindows.json"], [folder stringByAppendingPathComponent:@"StorableSidebar.json"]};
		BOOL changed = knownDark != dark;
		for (int i = 0; i < 2; i++) {
			NSDate *written = [NSFileManager.defaultManager attributesOfItemAtPath:paths[i] error:NULL].fileModificationDate;
			if (written && ![written isEqual:read[i]]) { changed = YES; read[i] = written; }
		}
		knownDark = dark;
		if (changed) known = ArcModThemeColor([NSData dataWithContentsOfFile:paths[0]], [NSData dataWithContentsOfFile:paths[1]], dark, &light) ?: known;
	}
	*lightWords = light;
	return known;
}

#pragma mark - The button

// Arc's own buttons there (ARCUI.SidebarCellButton): 28 points square, a background that fades in over 0.1 seconds, and a press that shrinks them to 0.95 on a spring.
static const CGFloat kSize = 28, kRadius = 9, kPad = 7, kGap = 3;

@interface ArcModAddressNote ()
@property (nonatomic, weak) NSView *address, *row; // Arc's address, and its buttons in it
@property (nonatomic, strong) NSTrackingArea *over;
@property (nonatomic, readonly) CGFloat width;
@end

static NSMapTable<NSWindow *, NSMutableArray<ArcModAddressNote *> *> *gNotes; // each window's, from the right
static CAMediaTimingFunction *EaseOut(void) { return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]; }
static BOOL Still(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
static NSStackView *Stack(NSView *row) {
	for (NSView *child in row.subviews) if ([child isKindOfClass:NSStackView.class]) return (NSStackView *)child;
	return nil;
}
// Arc's own color behind a button that the pointer is over.
static CGColorRef Highlight(NSView *row, NSColor *icon) {
	for (NSView *button in Stack(row).arrangedSubviews) for (CALayer *layer in button.layer.sublayers)
		if (layer.backgroundColor && CGColorGetAlpha(layer.backgroundColor) > 0.01 && layer.cornerRadius > 0) return layer.backgroundColor;
	return [icon colorWithAlphaComponent:0.12].CGColor;
}

@implementation ArcModAddressNote {
	NSImageView *_icon;
	NSTextField *_words;
	CALayer *_behind;
	NSTrackingArea *_own;
	BOOL _held;
}
- (instancetype)initWithFrame:(NSRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	self.wantsLayer = YES;
	self.layer.masksToBounds = NO;
	_behind = [CALayer layer];
	_behind.cornerRadius = kRadius;
	_behind.cornerCurve = kCACornerCurveContinuous;
	_behind.opacity = 0;
	[self.layer addSublayer:_behind];
	_icon = [NSImageView new];
	_icon.imageScaling = NSImageScaleNone;
	_words = [NSTextField labelWithString:@""];
	for (NSView *part in @[_icon, _words]) { part.accessibilityElement = NO; [self addSubview:part]; }
	self.accessibilityElement = YES;
	self.accessibilityRole = NSAccessibilityMenuButtonRole;
	return self;
}
- (void)setText:(NSString *)text { _text = [text copy]; _words.stringValue = text ?: @""; }
- (void)setSymbol:(NSString *)symbol {
	if ([symbol isEqual:_symbol]) return;
	_symbol = [symbol copy];
	_icon.image = nil;
}
- (void)setFont:(NSFont *)font color:(NSColor *)color {
	_words.font = font;
	if (!_icon.image && _symbol) _icon.image = [[NSImage imageWithSystemSymbolName:_symbol accessibilityDescription:nil] imageWithSymbolConfiguration:
		[NSImageSymbolConfiguration configurationWithPointSize:_text.length ? 11 : 14 weight:_text.length ? NSFontWeightSemibold : NSFontWeightMedium]];
	if ([color isEqual:_color]) return;
	_color = color;
	_words.textColor = _icon.contentTintColor = color;
}
// The label's own room, which is 2 points more than its words on either side.
- (NSSize)words { return _words.cell.cellSize; }
- (CGFloat)width {
	if (!_text.length) return kSize;
	return ceil(2 * kPad + self.words.width - 4 + (_icon.image ? _icon.image.size.width + kGap : 0));
}
- (void)layout {
	[super layout];
	NSSize icon = _icon.image.size, words = self.words;
	CGFloat height = NSHeight(self.bounds);
	_icon.frame = NSMakeRect(_text.length ? kPad : round((NSWidth(self.bounds) - icon.width) / 2), round((height - icon.height) / 2), icon.width, icon.height);
	_words.frame = NSMakeRect((_icon.image ? NSMaxX(_icon.frame) + kGap : kPad) - 2, round((height - words.height) / 2), ceil(words.width), words.height);
	_words.hidden = !_text.length;
	[CATransaction begin];
	CATransaction.disableActions = YES;
	_behind.frame = self.bounds;
	[CATransaction commit];
}
- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_own) return;
	_own = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect | NSTrackingEnabledDuringMouseDrag owner:self userInfo:nil];
	[self addTrackingArea:_own];
}
- (void)light {
	BOOL lit = _hovered || _held;
	[CATransaction begin];
	CATransaction.animationDuration = Still() ? 0 : 0.1;
	CATransaction.animationTimingFunction = EaseOut();
	if (lit) _behind.backgroundColor = Highlight(self.row, _color ?: NSColor.labelColor);
	_behind.opacity = lit ? 1 : 0;
	[CATransaction commit];
}
- (void)squeeze:(BOOL)down {
	if (Still()) return;
	CGFloat scale = down ? 0.95 : 1, x = NSWidth(self.bounds) / 2, y = NSHeight(self.bounds) / 2;
	// About the middle: a view's layer turns about its corner.
	CATransform3D to = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0);
	CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
	spring.stiffness = 438, spring.damping = 25; // a response of 0.3 seconds, damped to 0.6
	spring.fromValue = [NSValue valueWithCATransform3D:(self.layer.presentationLayer ?: self.layer).sublayerTransform];
	spring.toValue = [NSValue valueWithCATransform3D:to];
	spring.duration = spring.settlingDuration;
	[CATransaction begin];
	CATransaction.disableActions = YES;
	self.layer.sublayerTransform = to;
	[CATransaction commit];
	[self.layer addAnimation:spring forKey:@"squeeze"];
}
- (void)hover:(BOOL)hovered { if (_hovered == hovered) return; _hovered = hovered; [self light]; }
- (BOOL)under { return self.window && !self.hidden && NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], self.bounds); }

- (void)leave {
	[NSNotificationCenter.defaultCenter removeObserver:self];
	if (self.over) [self.address removeTrackingArea:self.over];
	[self removeFromSuperview];
}
// Arc shows and hides its buttons at once and gives their row its new width in the same pass, and so the notes move in it too.
- (void)moved:(__unused NSNotification *)change { ArcModFitAddressNotes(self.window); }
- (void)mouseEntered:(NSEvent *)event {
	if (event.trackingArea == _own) return [self hover:YES];
	__weak NSWindow *window = self.window;
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModFitAddressNotes(window); });
}
- (void)mouseExited:(NSEvent *)event {
	if (event.trackingArea == _own) return [self hover:NO];
	__weak NSWindow *window = self.window;
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModFitAddressNotes(window); });
}
- (void)press {
	_held = YES;
	[self light];
	if (self.pressed) self.pressed(self); // a menu is over when this returns
	_held = NO;
	_hovered = [self under];
	[self light];
}
- (void)mouseDown:(__unused NSEvent *)event {
	BOOL inside = YES;
	[self squeeze:YES];
	for (NSEvent *next; (next = [self.window nextEventMatchingMask:NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged]);) {
		BOOL now = NSPointInRect([self convertPoint:next.locationInWindow fromView:nil], self.bounds);
		if (now != inside) [self squeeze:inside = now];
		if (next.type == NSEventTypeLeftMouseUp) break;
	}
	if (!inside) return;
	[self squeeze:NO];
	[self press];
}
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (BOOL)accessibilityPerformPress { [self press]; return YES; }
- (BOOL)acceptsFirstMouse:(__unused NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

// Its new place: it slides there, and fades in when there's room for it again.
- (void)place:(NSRect)frame hidden:(BOOL)hidden {
	BOOL shown = !self.hidden && NSWidth(self.frame) > 0, moves = shown && !hidden && fabs(NSMaxX(frame) - NSMaxX(self.frame)) > 0.5 && !Still();
	CALayer *now = self.layer.presentationLayer ?: self.layer;
	// From where its right edge is now: its width can change as well.
	CGFloat edge = now.position.x - self.layer.position.x + NSMaxX(self.frame), before = NSMinX(self.frame);
	if (!NSEqualRects(frame, self.frame)) { self.frame = frame; self.needsLayout = YES; }
	if (hidden != self.hidden) { self.hidden = hidden; if (hidden) [self hover:NO]; }
	if (moves) {
		CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position.x"];
		slide.fromValue = @(self.layer.position.x + edge - NSMaxX(frame));
		slide.duration = 0.15;
		slide.timingFunction = EaseOut();
		[self.layer addAnimation:slide forKey:@"slide"];
	} else if (!shown && !hidden && !Still() && before > 0) {
		CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.fromValue = @0;
		fade.duration = 0.1;
		fade.timingFunction = EaseOut();
		[self.layer addAnimation:fade forKey:@"fade"];
	}
}
@end

NSView *ArcModAddressIn(NSWindow *window) {
	NSView *sidebar = Find(window.contentView, @"Arc.SidebarView");
	return sidebar ? Find(sidebar, @"Arc.CommandBarPlaceholderView") : nil;
}

ArcModAddressNote *ArcModAddressNoteIn(NSWindow *window, NSString *name) {
	NSMutableArray<ArcModAddressNote *> *notes = [gNotes objectForKey:window];
	for (ArcModAddressNote *note in notes.copy) {
		if (![note.identifier isEqual:name]) continue;
		if (note.window == window && note.address.window == window) return note;
		[note leave]; // Arc can build its sidebar again
		[notes removeObject:note];
	}
	NSView *address = ArcModAddressIn(window), *sidebar = Find(window.contentView, @"Arc.SidebarView");
	if (!address) return nil;
	ArcModAddressNote *note = [ArcModAddressNote new];
	note.identifier = name;
	note.address = address;
	note.row = Find(address, @"Arc.CommandBarPlaceholderButtonsView");
	note.over = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:note userInfo:nil];
	[address addTrackingArea:note.over];
	for (NSView *view in note.row ? @[address, note.row] : @[address]) {
		view.postsFrameChangedNotifications = YES;
		[NSNotificationCenter.defaultCenter addObserver:note selector:@selector(moved:) name:NSViewFrameDidChangeNotification object:view];
	}
	[sidebar addSubview:note positioned:NSWindowAbove relativeTo:nil];
	if (!gNotes) gNotes = [NSMapTable weakToStrongObjectsMapTable];
	if (!notes) [gNotes setObject:notes = [NSMutableArray new] forKey:window];
	[notes addObject:note];
	return note;
}

void ArcModRemoveAddressNote(NSWindow *window, NSString *name) {
	NSMutableArray<ArcModAddressNote *> *notes = [gNotes objectForKey:window];
	BOOL left = NO;
	for (ArcModAddressNote *note in notes.copy) if ([note.identifier isEqual:name]) { [note leave]; [notes removeObject:note]; left = YES; }
	if (left) ArcModFitAddressNotes(window);
}

// The color of what's drawn in one of Arc's icons, or nil.
static NSColor *Ink(NSView *button) {
	NSBitmapImageRep *drawn = [button bitmapImageRepForCachingDisplayInRect:button.bounds];
	if (!drawn) return nil;
	[button cacheDisplayInRect:button.bounds toBitmapImageRep:drawn];
	NSColor *most = nil;
	for (NSInteger x = 0; x < drawn.pixelsWide; x++) for (NSInteger y = 0; y < drawn.pixelsHigh; y++) {
		NSColor *color = [drawn colorAtX:x y:y];
		if (color.alphaComponent > (most ? most.alphaComponent : 0.35)) most = color;
	}
	return most;
}
// Drawing one of Arc's buttons takes a while, so it's done once for each theme, after they have come and not on the way.
static NSColor *IconColor(NSWindow *window, NSView *row, BOOL shown, NSColor *behind, BOOL lightWords) {
	static NSMapTable<NSWindow *, NSArray *> *known; // the theme and the color
	if (!known) known = [NSMapTable weakToStrongObjectsMapTable];
	NSArray *last = [known objectForKey:window], *theme = @[behind ?: NSNull.null, @(lightWords)];
	if ([last.firstObject isEqual:theme]) return last.lastObject;
	if (shown) {
		__weak NSWindow *weak = window;
		__weak NSView *buttons = row;
		[known setObject:@[theme, last.lastObject ?: [lightWords ? NSColor.whiteColor : NSColor.blackColor colorWithAlphaComponent:0.6]] forKey:window];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
			NSColor *found = nil;
			for (NSView *button in Stack(buttons).arrangedSubviews) if (!button.hidden && NSWidth(button.bounds) > 1) {
				NSColor *ink = Ink(button);
				// An extension's icon has colors of its own.
				if (ink && [ink colorUsingColorSpace:NSColorSpace.sRGBColorSpace].saturationComponent < 0.35) found = ink;
			}
			if (!weak) return;
			if (found) [known setObject:@[theme, found] forKey:weak]; else [known removeObjectForKey:weak];
			if (found) ArcModFitAddressNotes(weak);
		});
	}
	return [lightWords ? NSColor.whiteColor : NSColor.blackColor colorWithAlphaComponent:0.6];
}

void ArcModFitAddressNotes(NSWindow *window) {
	NSArray<ArcModAddressNote *> *notes = [gNotes objectForKey:window];
	NSView *address = notes.firstObject.address, *row = notes.firstObject.row, *sidebar = notes.firstObject.superview;
	if (!address || !sidebar) return;
	NSTextField *site = (NSTextField *)Find(address, @"CommandBar.CommandBarTextField");
	if (![site isKindOfClass:NSTextField.class]) site = nil;
	NSFont *font = site.font ?: [NSFont systemFontOfSize:13];
	// The same face, with figures of one width, so that nothing shifts as they change.
	font = [NSFont fontWithDescriptor:[font.fontDescriptor fontDescriptorByAddingAttributes:@{NSFontFeatureSettingsAttribute: @[@{NSFontFeatureTypeIdentifierKey: @6, NSFontFeatureSelectorIdentifierKey: @0}]}] size:font.pointSize] ?: font;
	CGFloat end = NSMaxX(address.bounds) - 4, start = NSMinX(address.bounds) + 10;
	if (site) start = NSMinX([address convertRect:site.bounds fromView:site]) + site.attributedStringValue.size.width;
	BOOL shown = NO;
	if (row && !row.hidden && row.alphaValue > 0.05) for (NSView *button in Stack(row).arrangedSubviews) shown |= !button.hidden && button.alphaValue > 0.05;
	if (row && NSMaxX(row.frame) > NSMidX(address.bounds)) end = shown ? NSMinX(row.frame) : NSMaxX(row.frame);
	BOOL dark = [[window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua], lightWords = NO;
	NSColor *behind = Behind(dark, &lightWords);
	if (!behind) lightWords = dark;
	NSColor *icons = IconColor(window, row, shown, behind, lightWords);
	// The reader's first, at the edge: it stays put as the count grows, and has the room when there is only enough for one.
	for (ArcModAddressNote *note in [notes sortedArrayUsingComparator:^(ArcModAddressNote *a, ArcModAddressNote *b) { return [b.identifier compare:a.identifier]; }]) {
		[note setFont:font color:note.yellow ? ArcModYellowOn(behind ?: (dark ? NSColor.blackColor : NSColor.whiteColor)) : icons];
		CGFloat width = note.width;
		BOOL hidden = address.hiddenOrHasHiddenAncestor || end - start < width + 4;
		NSRect frame = [sidebar convertRect:NSMakeRect(end - width, NSMidY(address.bounds) - kSize / 2, width, kSize) fromView:address];
		[note place:NSIntegralRect(frame) hidden:hidden];
		if (!hidden) end -= width;
	}
}
