#import "AutoPicture.h"
#import "Log.h"
#import "SafariStreaming.h"
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

static NSString *const kOffKey = @"ArcModAutoPictureOff";

// ArcWebContentsMediaSession, in Arc's engine and in Arc Engine. The picture's window is Arc's own.
@protocol ArcModMediaPosition
- (double)playbackRate;
- (BOOL)endOfMedia;
@end
@protocol ArcModMediaSession
- (id<ArcModMediaPosition>)position;
- (BOOL)requestPictureInPicture:(NSError **)error; // NO without a video that can do it, or with one that's out already
- (BOOL)exitPictureInPicture:(BOOL)pause error:(NSError **)error;
@end
@protocol ArcModMediaPage
- (id<ArcModMediaSession>)mediaSession;
- (void)executeJavascript:(NSString *)script completion:(void (^)(NSString *json, BOOL ran))completion; // as in the engine's arc_web_contents_services.mm
@end

static __weak NSWindow *gWatched; // the browser window the user is in, or was in last
static __weak id gPicturePage;    // the page whose video this took out
static BOOL gAway, gScheduled;
static NSUInteger gVisit;         // goes up with every move, so that a late answer about an earlier one is dropped

BOOL ArcModAutoPictureOn(void) { return ![NSUserDefaults.standardUserDefaults boolForKey:kOffKey]; }
void ArcModSetAutoPictureOn(BOOL on) { [NSUserDefaults.standardUserDefaults setBool:!on forKey:kOffKey]; }

static id<ArcModMediaSession> Session(id page) {
	id session = [page respondsToSelector:@selector(mediaSession)] ? [(id<ArcModMediaPage>)page mediaSession] : nil;
	for (NSString *name in @[@"position", @"requestPictureInPicture:", @"exitPictureInPicture:error:"])
		if (![session respondsToSelector:NSSelectorFromString(name)]) return nil;
	return session;
}
static BOOL Playing(id page) {
	id<ArcModMediaPosition> position = [Session(page) position];
	return position && position.playbackRate > 0 && !position.endOfMedia;
}

// WebKit's own way, for a site shown there. A script from the app counts as the user's click.
static NSString *const kWebKitOut = @"(()=>{const v=[...document.querySelectorAll('video')].filter(v=>!v.paused&&!v.ended&&!v.muted&&v.videoWidth).sort((a,b)=>b.clientWidth*b.clientHeight-a.clientWidth*a.clientHeight)[0];"
	@"if(!v||document.webkitFullscreenElement||!v.webkitSupportsPresentationMode?.('picture-in-picture')||v.webkitPresentationMode!=='inline')return false;v.webkitSetPresentationMode('picture-in-picture');return true})()";
static NSString *const kWebKitBack = @"document.querySelectorAll('video').forEach(v=>{if(v.webkitPresentationMode==='picture-in-picture')v.webkitSetPresentationMode('inline')})";

static void Leave(NSWindow *window) {
	NSUInteger visit = ++gVisit;
	id page = ArcModAutoPictureOn() && !gPicturePage ? ArcModPageInFront(window) : nil;
	if (!page) return;
	__weak id weakPage = page;
	WKWebView *web = ArcModWebKitPage(page);
	if (web) {
		[web evaluateJavaScript:kWebKitOut completionHandler:^(id out, __unused NSError *error) {
			if (![out isEqual:@YES]) return;
			if (visit != gVisit) { [web evaluateJavaScript:kWebKitBack completionHandler:nil]; return; } // back already
			gPicturePage = weakPage;
			ArcModLogLine(@"picture", @"took a video out of WebKit");
		}];
		return;
	}
	if (!Playing(page)) return;
	// A video in full screen has a Space of its own, and taking it out would end that.
	[(id<ArcModMediaPage>)page executeJavascript:@"!!document.fullscreenElement" completion:^(NSString *json, BOOL ran) {
		BOOL fills = !ran || ![json isEqual:@"false"];
		dispatch_async(dispatch_get_main_queue(), ^{
			id still = weakPage;
			if (fills || visit != gVisit || !still || !Playing(still)) return;
			NSError *problem = nil;
			if (![Session(still) requestPictureInPicture:&problem]) return; // music, or a video that's out already
			gPicturePage = still;
			ArcModLogLine(@"picture", @"took a video out");
		});
	}];
}

static void Return(NSWindow *window) {
	gVisit++;
	id page = gPicturePage;
	// Another window's video stays out until the user is back at its page.
	if (!page || ArcModPageInFront(window) != page) return;
	gPicturePage = nil;
	WKWebView *web = ArcModWebKitPage(page);
	if (web) [web evaluateJavaScript:kWebKitBack completionHandler:nil];
	else [Session(page) exitPictureInPicture:NO error:NULL]; // NO: it goes on playing in the page. Fails if the user closed it, which is fine
}

static BOOL IsBrowser(NSWindow *window) { return [NSStringFromClass(window.class) hasSuffix:@"BrowserWindow"]; }

static BOOL gHandling;     // ArcMod is in front only because the user is using the picture
static id gTouch;
static void Look(void);
static void LookSoon(void) {
	if (gScheduled) return;
	gScheduled = YES;
	// Changing windows is a few of these in a row. Wait until it has settled.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ gScheduled = NO; Look(); });
}

// A click on the picture from another app puts ArcMod in front, with the browser window as its main one, as if the user were back.
// They are once they press or type in a browser window.
static void UsePicture(BOOL handling) {
	if (gHandling == handling) return;
	gHandling = handling;
	if (gTouch) [NSEvent removeMonitor:gTouch], gTouch = nil;
	if (handling) gTouch = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
		if (IsBrowser(event.window)) UsePicture(NO), LookSoon();
		return event;
	}];
}
// Whether the click that has just put ArcMod in front was on a window of ours that isn't a browser window: the picture's.
static BOOL ClickedPicture(void) {
	if (!gPicturePage || CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGEventLeftMouseDown) > 1) return NO;
	NSWindow *under = [NSApp windowWithWindowNumber:[NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0]];
	return under && !IsBrowser(under);
}

static void See(BOOL active, NSWindow *main) {
	NSWindow *old = gWatched;
	if (!active) {
		UsePicture(NO);
		if (!gAway && old) Leave(old);
		gAway = YES;
		return;
	}
	// Settings, a panel or a sheet in front is still the same window.
	if (!IsBrowser(main)) main = old;
	if (gHandling && main == old) return;
	UsePicture(NO);
	if (main == old && !gAway) return;
	if (!gAway && old && main != old) Leave(old);
	gAway = NO;
	gWatched = main;
	if (main && gPicturePage) Return(main);
}
static void Look(void) { See(NSApp.active, NSApp.mainWindow); }

void ArcModInstallAutoPicture(void) {
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	for (NSNotificationName name in @[NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification, NSApplicationDidResignActiveNotification, NSApplicationDidBecomeActiveNotification])
		[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
			if ([note.name isEqual:NSApplicationDidBecomeActiveNotification] && gAway && ClickedPicture()) UsePicture(YES);
			LookSoon();
		}];
}
