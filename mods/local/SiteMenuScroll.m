#import "SiteMenuScroll.h"
#import <objc/runtime.h>

// Arc's SiteControlCenterViewController puts its SwiftUI menu straight into a plain view, pinned to all four edges, and the
// popover takes the menu's full height. With many extensions that's taller than the screen, and the top is cut off. This puts a
// scroll view between the two and keeps the popover within the screen. A menu that fits looks and behaves as before.

typedef void (*VoidIMP)(id, SEL);
static VoidIMP gOriginalLoadView, gOriginalWillAppear;
static const char kScrollKey, kLimitKey;
static const CGFloat kMargin = 40; // the popover's own frame and shadow, and a little air

// Between the scroll view and the menu: with a SwiftUI view as its document, a scroll view ignores the wheel.
@interface ArcModSiteMenuDocument : NSView
@end
@implementation ArcModSiteMenuDocument
- (BOOL)isFlipped { return YES; }
@end

// With "Show scroll bars: Always" in System Settings, AppKit gives a scroll view the old wide scroller in Arc whatever style it was
// given, with a track beside the menu that cuts off its right edge. This one can only have the thin one that lies over the menu.
@interface ArcModSiteMenuScrollView : NSScrollView
@end
@implementation ArcModSiteMenuScrollView
- (NSScrollerStyle)scrollerStyle { return NSScrollerStyleOverlay; }
- (void)setScrollerStyle:(__unused NSScrollerStyle)style { [super setScrollerStyle:NSScrollerStyleOverlay]; }
- (void)tile {
	if (self.verticalScroller.scrollerStyle != NSScrollerStyleOverlay) self.verticalScroller.scrollerStyle = NSScrollerStyleOverlay;
	[super tile];
	if (!NSEqualRects(self.contentView.frame, self.bounds)) self.contentView.frame = self.bounds;
}
@end

static CGFloat Tallest(NSView *view) {
	NSScreen *screen = view.window.screen ?: NSApp.keyWindow.screen ?: NSScreen.mainScreen;
	return screen ? MAX(200, NSHeight(screen.visibleFrame) - kMargin) : 600;
}

static void LoadView(NSViewController *self, SEL command) {
	gOriginalLoadView(self, command);
	NSView *root = self.view, *menu = root.subviews.firstObject;
	if (root.subviews.count != 1 || [menu isKindOfClass:NSScrollView.class]) return; // not the menu this knows

	NSScrollView *scroll = [ArcModSiteMenuScrollView new];
	scroll.drawsBackground = NO;
	scroll.automaticallyAdjustsContentInsets = NO;
	scroll.hasVerticalScroller = YES;
	scroll.scrollerStyle = NSScrollerStyleOverlay;
	scroll.verticalScrollElasticity = NSScrollElasticityAutomatic;
	scroll.horizontalScrollElasticity = NSScrollElasticityNone;
	scroll.translatesAutoresizingMaskIntoConstraints = NO;
	[menu removeFromSuperview]; // and with it the constraints to the four edges
	menu.translatesAutoresizingMaskIntoConstraints = NO;
	ArcModSiteMenuDocument *document = [ArcModSiteMenuDocument new];
	document.translatesAutoresizingMaskIntoConstraints = NO;
	[document addSubview:menu];
	scroll.documentView = document;
	[root addSubview:scroll];

	// As tall as the menu if it fits. The menu's own height is stronger, so past the limit it scrolls instead of shrinking.
	NSLayoutConstraint *fit = [scroll.heightAnchor constraintEqualToAnchor:document.heightAnchor];
	fit.priority = NSLayoutPriorityDefaultHigh - 1;
	NSLayoutConstraint *limit = [root.heightAnchor constraintLessThanOrEqualToConstant:Tallest(root)];
	[NSLayoutConstraint activateConstraints:@[
		[scroll.topAnchor constraintEqualToAnchor:root.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
		[scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
		[menu.topAnchor constraintEqualToAnchor:document.topAnchor], [menu.bottomAnchor constraintEqualToAnchor:document.bottomAnchor],
		[menu.leadingAnchor constraintEqualToAnchor:document.leadingAnchor], [menu.trailingAnchor constraintEqualToAnchor:document.trailingAnchor],
		[document.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor], [document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
		[document.widthAnchor constraintEqualToAnchor:scroll.widthAnchor], fit, limit,
	]];
	objc_setAssociatedObject(self, &kScrollKey, scroll, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(self, &kLimitKey, limit, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void WillAppear(NSViewController *self, SEL command) {
	gOriginalWillAppear(self, command);
	NSScrollView *scroll = objc_getAssociatedObject(self, &kScrollKey);
	if (!scroll) return;
	((NSLayoutConstraint *)objc_getAssociatedObject(self, &kLimitKey)).constant = Tallest(self.view); // it may be another screen now
	[self.view layoutSubtreeIfNeeded];
	[scroll.contentView scrollToPoint:NSZeroPoint];
	[scroll reflectScrolledClipView:scroll.contentView];
}

void ArcModInstallSiteMenuScroll(void) {
	Class owner = NSClassFromString(@"SiteControlCenter.SiteControlCenterViewController");
	Method load = class_getInstanceMethod(owner, @selector(loadView)), appear = class_getInstanceMethod(owner, @selector(viewWillAppear));
	// Both must be Arc's own, or this would change every view controller.
	if (!owner || !load || !appear || load == class_getInstanceMethod(NSViewController.class, @selector(loadView)) ||
		appear == class_getInstanceMethod(NSViewController.class, @selector(viewWillAppear))) {
		NSLog(@"[ArcMod] site menu: not the expected build; it won't scroll");
		return;
	}
	gOriginalLoadView = (VoidIMP)method_setImplementation(load, (IMP)LoadView);
	gOriginalWillAppear = (VoidIMP)method_setImplementation(appear, (IMP)WillAppear);
}
