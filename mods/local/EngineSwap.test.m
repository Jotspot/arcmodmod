// Swapping a site between Chromium and WebKit, with stand-ins for the engine's classes. No window is shown and nothing is loaded
// from the web. Needs a bundle, for its Info.plist: tools/test-views.ts makes one and runs it.
#import "SafariStreaming.h"
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

@class ArcWebContents;
@interface WebContentsHostView : NSView { @public ArcWebContents *_hostedPage; }
- (void)hostPageView:(NSView *)page;
@end
@implementation WebContentsHostView
- (void)hostPageView:(__unused NSView *)page {}
@end
@interface ArcWebContentsNavigationController : NSObject
@property (nonatomic, weak) ArcWebContents *owner;
@end
@interface ArcWebContents : NSObject
@property (nonatomic, copy) NSURL *url;
@property (nonatomic, strong) WebContentsHostView *nativeView;
@property (nonatomic, strong) ArcWebContentsNavigationController *navigationController;
@property (nonatomic) BOOL muted;
@property (nonatomic, copy) NSString *script;
@end
static BOOL gEnginePlays; // the engine's own FairPlay, for the test site
@implementation ArcWebContents
+ (NSArray *)arcmodFairPlayServices { return gEnginePlays ? @[@"127.0.0.1"] : @[]; }
+ (BOOL)arcmodPlaysFairPlay:(NSURL *)url { return gEnginePlays && [url.host isEqual:@"127.0.0.1"]; }
- (void)focusPage {}
- (void)close {}
- (void)executeJavascript:(NSString *)script completion:(void (^)(NSString *, BOOL))completion { self.script = script; completion(@"", NO); }
@end
@implementation ArcWebContentsNavigationController
- (id)load:(NSURL *)url initiatorOrigin:(__unused id)origin { self.owner.url = url; return nil; }
- (id)goBack { return nil; }
- (id)goForward { return nil; }
- (id)reload { return nil; }
@end

static int gFailed;
static void Check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); gFailed += !ok; }
static void Turn(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]]; }
static BOOL HasWebKit(ArcWebContents *tab) {
	for (NSView *view in tab.nativeView.subviews) if ([NSStringFromClass(view.class) isEqualToString:@"ArcModStreamView"]) return YES;
	return NO;
}
static ArcWebContents *Tab(NSWindow *window, NSRect frame, NSString *address) {
	ArcWebContents *tab = [ArcWebContents new];
	tab.nativeView = [[WebContentsHostView alloc] initWithFrame:frame];
	tab.nativeView->_hostedPage = tab;
	tab.navigationController = [ArcWebContentsNavigationController new];
	tab.navigationController.owner = tab;
	[window.contentView addSubview:tab.nativeView];
	tab.url = [NSURL URLWithString:address];
	return tab;
}

int main(void) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
		ArcModServiceState *(^state)(NSString *) = ^(NSString *site) { return [ArcModLayers() stateOf:site fairPlay:gEnginePlays safari:YES]; };
		ArcModInstallSafariStreaming();
		Check(ArcModSafariStreamingOn(), @"available with the engine's classes");
		NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 600) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
		window.releasedWhenClosed = NO;
		Check(ArcModEngineInFront(window) == ArcModEngineNone, @"no page: nothing to swap");
		ArcWebContents *large = Tab(window, NSMakeRect(300, 0, 600, 600), @"http://127.0.0.1:9/a");
		ArcWebContents *small = Tab(window, NSMakeRect(0, 0, 300, 600), @"http://127.0.0.1:9/b");
		Turn();
		Check(ArcModEngineInFront(window) == ArcModEngineChromium && !HasWebKit(large), @"starts in Chromium");
		ArcModSwapEngine(window);
		Turn();
		Check(HasWebKit(large) && large.muted == NO, @"the larger side of a split view moves to WebKit");
		Check([large.script containsString:@"pause"], @"what Chromium was playing is paused");
		Check(state(@"127.0.0.1").layer == ArcModLayerSafari && state(@"127.0.0.1").why == ArcModLayerPicked, @"the site is remembered");
		Check(ArcModEngineInFront(window) == ArcModEngineWebKit, @"the page in front is WebKit's now");
		small.url = [NSURL URLWithString:@"http://127.0.0.1:9/c"];
		Turn();
		Check(HasWebKit(small), @"the site's other tab follows");
		ArcModSwapEngine(window);
		Turn();
		Check(!HasWebKit(large) && !HasWebKit(small), @"back to Chromium, in both tabs");
		Check(![ArcModLayers() recordFor:@"127.0.0.1"], @"nothing is kept about it");
		Check(ArcModEngineInFront(window) == ArcModEngineChromium, @"it can be swapped again");
		// A site the engine plays itself, such as Netflix with v0.3.0.
		gEnginePlays = YES;
		ArcModPickLayer(ArcModLayerFairPlay, @"127.0.0.1");
		large.url = small.url = [NSURL URLWithString:@"http://127.0.0.1:9/d"];
		Turn();
		Check(!HasWebKit(large) && !HasWebKit(small), @"with FairPlay in the tab, a service stays in Chromium");
		ArcModSwapEngine(window);
		Turn();
		large.url = [NSURL URLWithString:@"http://127.0.0.1:9/e"];
		small.url = [NSURL URLWithString:@"http://127.0.0.1:9/f"];
		Turn();
		Check(HasWebKit(large) && HasWebKit(small), @"swapping it by hand wins, also for the next page and other tabs");
		ArcModSwapEngine(window);
		Turn();
		Check(!HasWebKit(large) && !HasWebKit(small) && state(@"127.0.0.1").layer == ArcModLayerFairPlay, @"swapping back returns to FairPlay in the tab");
		gEnginePlays = NO;
		ArcModPickLayer(ArcModLayerNone, @"127.0.0.1");
		large.url = small.url = [NSURL URLWithString:@"http://127.0.0.1:9/a"];
		Turn();
		large.nativeView.hidden = small.nativeView.hidden = YES;
		Check(ArcModEngineInFront(window) == ArcModEngineNone, @"hidden pages don't count");
		large.nativeView.hidden = NO;
		large.url = [NSURL URLWithString:@"arc://settings"];
		Turn();
		Check(ArcModEngineInFront(window) == ArcModEngineNone, @"Arc's own pages can't be swapped");
		large.url = [NSURL URLWithString:@"http://127.0.0.1:9/a"];
		ArcModSetSafariStreamingOn(NO);
		Check(ArcModEngineInFront(window) == ArcModEngineNone, @"nor anything with the setting off");
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
	}
	return gFailed > 0;
}
