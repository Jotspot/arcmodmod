#import "ThemeRoom.h"
#import "Log.h"
#import <objc/runtime.h>

// WindowBackgroundViewExperimental draws the theme with Metal. In its `layout` it takes the edges in its translucency view's `layoutMode`
// (ARCUI.WindowFrameBackgroundLayoutMode: four distances, then 0 for a frame or 1 for the whole window) off its bounds, 4 points more on
// every side, and draws nothing in what's left. The two frames of blurred views in the translucency view keep a copy of their own.
typedef struct { NSEdgeInsets edges; uint8_t whole; } Mode;
static NSString *const kTheme = @"WindowBackgroundViewExperimental";
static char kRoom, kArcs, kOurs;
static void (*gLayout)(NSView *, SEL);

static Ivar Field(id of, const char *name) { return of ? class_getInstanceVariable(object_getClass(of), name) : NULL; }
static id Held(id of, const char *name) {
	Ivar field = Field(of, name);
	return field ? object_getIvar(of, field) : nil;
}
static Mode *ModeOf(id of, const char *name) {
	Ivar field = Field(of, name);
	return field ? (Mode *)((uint8_t *)(__bridge void *)of + ivar_getOffset(field)) : NULL;
}

static void Fit(NSView *theme) {
	NSView *blur = Held(theme, "$__lazy_storage_$_translucencyView");
	Mode *mode = ModeOf(blur, "layoutMode");
	CGFloat room = [objc_getAssociatedObject(theme.window, &kRoom) doubleValue];
	NSNumber *ours = objc_getAssociatedObject(theme, &kOurs);
	if (!mode || mode->whole || (!room && !ours)) return;
	// A theme that isn't behind the whole window is a panel's own.
	if (NSWidth(theme.bounds) < NSWidth(theme.window.contentView.bounds) - 40) return;
	// Arc sets its distances anew whenever its sidebar or frame changes.
	if (!ours || mode->edges.right != ours.doubleValue) objc_setAssociatedObject(theme, &kArcs, @(mode->edges.right), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	CGFloat right = [objc_getAssociatedObject(theme, &kArcs) doubleValue] + room;
	objc_setAssociatedObject(theme, &kOurs, room ? @(right) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	mode->edges.right = right;
	for (NSView *frame in @[Held(blur, "$__lazy_storage_$_backgroundFrame") ?: NSNull.null, Held(blur, "foregroundFrame") ?: NSNull.null]) {
		Mode *copy = (id)frame == NSNull.null ? NULL : ModeOf(frame, "mode");
		if (!copy || copy->whole || copy->edges.right == right) continue;
		copy->edges.right = right;
		frame.needsLayout = YES;
	}
}
static void Layout(NSView *self, SEL command) {
	Fit(self);
	gLayout(self, command);
}

static BOOL Install(void) {
	static BOOL done, works;
	if (done) return works;
	done = YES;
	Class theme = NSClassFromString([@"WindowBackground." stringByAppendingString:kTheme]), blur = NSClassFromString(@"WindowBackground.WindowBackgroundTranslucencyViewAppKit");
	Ivar mode = class_getInstanceVariable(blur, "layoutMode");
	Method layout = class_getInstanceMethod(theme, @selector(layout));
	works = layout && mode && class_getInstanceVariable(theme, "$__lazy_storage_$_translucencyView") && class_getInstanceSize(blur) >= (size_t)ivar_getOffset(mode) + offsetof(Mode, whole) + 1;
	if (!works) return ArcModLogLine(@"theme room", @"Arc's theme isn't drawn as expected; the gap beside the chat stays dark"), NO;
	gLayout = (void (*)(NSView *, SEL))method_getImplementation(layout);
	class_replaceMethod(theme, @selector(layout), (IMP)Layout, method_getTypeEncoding(layout));
	return works;
}
static NSInteger Again(NSView *in) {
	if ([NSStringFromClass(in.class) hasSuffix:kTheme]) return in.needsLayout = YES, 1;
	NSInteger found = 0;
	for (NSView *view in in.subviews) found += Again(view);
	return found;
}

void ArcModSetThemeRoom(NSWindow *window, CGFloat room) {
	if (!window || [objc_getAssociatedObject(window, &kRoom) doubleValue] == room || !Install()) return;
	objc_setAssociatedObject(window, &kRoom, room ? @(room) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	static BOOL said;
	if (!Again(window.contentView.superview ?: window.contentView) && !said) said = YES, ArcModLogLine(@"theme room", @"no theme was found in the window");
}
