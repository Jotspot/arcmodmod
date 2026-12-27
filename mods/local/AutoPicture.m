#import "AutoPicture.h"
#import "Log.h"
#import "SafariStreaming.h"
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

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
static NSTimeInterval gTookOut;   // when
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

static NSTimeInterval Now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void Took(id page) { gPicturePage = page, gTookOut = Now(); }

static void TakeOut(NSWindow *window, NSUInteger visit) {
	id page = ArcModPageInFront(window);
	if (!page) return;
	__weak id weakPage = page;
	WKWebView *web = ArcModWebKitPage(page);
	if (web) {
		[web evaluateJavaScript:kWebKitOut completionHandler:^(id out, __unused NSError *error) {
			if (![out isEqual:@YES]) return;
			if (visit != gVisit) { [web evaluateJavaScript:kWebKitBack completionHandler:nil]; return; } // back already
			Took(weakPage);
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
			Took(still);
			ArcModLogLine(@"picture", @"took a video out");
		});
	}];
}

static BOOL IsPicture(NSWindow *window) { return [NSStringFromClass(window.class) hasSuffix:@"MovableWindow"]; }
static BOOL PictureShows(void) {
	if (NSApp.hidden || Now() - gTookOut < 2) return YES; // hidden with the rest, or still opening
	for (NSWindow *window in NSApp.windows) if (IsPicture(window) && window.visible) return YES;
	return NO;
}
static NSString *const kWebKitShows = @"[...document.querySelectorAll('video')].some(v=>v.webkitPresentationMode==='picture-in-picture')";

// One picture at a time. The user can close it, or its video can end, without coming back to its page; the next video may go out then.
static void Leave(NSWindow *window) {
	NSUInteger visit = ++gVisit;
	if (!ArcModAutoPictureOn()) return;
	id out = gPicturePage;
	void (^next)(void) = ^{
		gPicturePage = nil;
		ArcModLogLine(@"picture", @"the last one was closed");
		TakeOut(window, visit);
	};
	if (!out) return TakeOut(window, visit);
	WKWebView *web = ArcModWebKitPage(out);
	if (!web) { if (!PictureShows()) next(); return; }
	[web evaluateJavaScript:kWebKitShows completionHandler:^(id shows, __unused NSError *error) {
		if ([shows isEqual:@NO] && visit == gVisit) next();
	}];
}

static void Return(NSWindow *window) {
	gVisit++;
	id page = gPicturePage;
	// Another window's video stays out until the user is back at its page.
	if (!page || ArcModPageInFront(window) != page) return;
	gPicturePage = nil;
	ArcModLogLine(@"picture", @"put it back in its page");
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
// Arc no longer comes to the front for the picture (pictureStays in tools/patch-local-mode.ts). This is for what still does it:
// whether the picture was being used, or a window of ours that isn't a browser window was clicked, just before.
static NSTimeInterval gPictureUsed;
static void SawEvent(NSWindow *window) { if (IsPicture(window)) gPictureUsed = NSProcessInfo.processInfo.systemUptime; }
static BOOL UsedPicture(void) { return gPictureUsed && NSProcessInfo.processInfo.systemUptime - gPictureUsed < 1; }
static BOOL ClickedPicture(void) {
	if (!gPicturePage) return NO;
	if (UsedPicture()) return YES;
	if (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGEventLeftMouseDown) > 1) return NO;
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

// The picture's own way back to the tab brings its window forward, and that's all it may do now that the click hasn't put Arc in front.
static BOOL gBackToTab;
static BOOL GoesBack(NSWindow *window, BOOL active) { return !active && UsedPicture() && IsBrowser(window); }
static void WatchOrderFront(void) {
	Method method = class_getInstanceMethod(NSWindow.class, @selector(makeKeyAndOrderFront:));
	void (*original)(id, SEL, id) = (void (*)(id, SEL, id))method_getImplementation(method);
	method_setImplementation(method, imp_implementationWithBlock(^(NSWindow *window, id sender) {
		original(window, @selector(makeKeyAndOrderFront:), sender);
		if (!GoesBack(window, NSApp.active)) return;
		gBackToTab = YES;
		ArcModLogLine(@"picture", @"back to its tab");
		[NSApp activateIgnoringOtherApps:YES];
	}));
}

void ArcModInstallAutoPicture(void) {
	WatchOrderFront();
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskRightMouseDown | NSEventMaskScrollWheel | NSEventMaskMagnify handler:^NSEvent *(NSEvent *event) {
		SawEvent(event.window);
		return event;
	}];
	for (NSNotificationName name in @[NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification, NSApplicationDidResignActiveNotification, NSApplicationDidBecomeActiveNotification])
		[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
			if ([note.name isEqual:NSApplicationDidBecomeActiveNotification]) {
				if (gAway && !gBackToTab && ClickedPicture()) UsePicture(YES);
				gBackToTab = NO;
			}
			LookSoon();
		}];
}
