#import "HoverShift.h"
#import "Log.h"
#import <objc/runtime.h>

// Arc's HoverCardsController (beginTracking 0x102092ccc) starts to listen when the engine says which link is under the pointer, and stops when it says there's none.
// Its listener (0x1020943fc) looks at one event at a time, and then the page is asked which link is there (0x100568b88). A preview is lost when
//  - Shift goes down before the engine has named the link: no event comes after that until the mouse moves;
//  - a scroll that is still running out, or a finger resting on the mouse, sends an event: any scroll event closes the card;
//  - a text box on the page has the focus, as after a search, or something without a link lies over the link: the page's answer is then "no link".
// So while Shift is held, Arc's own listener is asked again a few times, and the page looks a little harder. Arc still decides what opens.

static const NSEventMask kArcMask = NSEventMaskLeftMouseDown | NSEventMaskMouseMoved | NSEventMaskFlagsChanged | NSEventMaskScrollWheel; // 0x401022, only used there
typedef NSEvent *(^Listener)(NSEvent *);
static id (*gOriginalAdd)(id, SEL, NSEventMask, Listener);
static void (*gOriginalRemove)(id, SEL, id);
static void (*gOriginalExecute)(id, SEL, NSString *, NSString *, id);

static Listener gListener;
static __weak id gMonitor;
static __weak NSWindow *gWindow;
static NSUInteger gRound; // a newer event makes the older one's repeats stop
static BOOL gFound;

static void Log(NSString *text) { ArcModLogLine(@"previews", text); }

static BOOL OnlyShift(NSEventModifierFlags flags) {
	return (flags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand)) == NSEventModifierFlagShift;
}

static void AskAgain(NSArray<NSNumber *> *delays) {
	NSUInteger round = ++gRound;
	gFound = NO;
	for (NSNumber *delay in delays) {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			NSWindow *window = gWindow ?: NSApp.keyWindow;
			if (round != gRound || gFound || !gListener || !window.keyWindow || !OnlyShift(NSEvent.modifierFlags)) return;
			// Only given to Arc's listener. It isn't sent to the app, so no page sees a second Shift.
			NSEvent *event = [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:window.mouseLocationOutsideOfEventStream modifierFlags:NSEventModifierFlagShift
				timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:56];
			if (event) gListener(event);
		});
	}
}

static id Add(id self, SEL command, NSEventMask mask, Listener listener) {
	if (mask != kArcMask || !listener) return gOriginalAdd(self, command, mask, listener);
	id monitor = gOriginalAdd(self, command, mask, ^NSEvent *(NSEvent *event) {
		if (event.window) gWindow = event.window;
		if (event.type == NSEventTypeScrollWheel) {
			if (event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0) return event; // nothing moved
			NSEvent *result = listener(event);
			if (OnlyShift(event.modifierFlags)) AskAgain(@[@0.2, @0.5]);
			return result;
		}
		NSEvent *result = listener(event);
		if (event.type == NSEventTypeLeftMouseDown || !OnlyShift(event.modifierFlags)) gRound++;
		else AskAgain(event.type == NSEventTypeFlagsChanged ? @[@0.12, @0.35, @0.8] : @[@0.2, @0.5]);
		return result;
	});
	gListener = [listener copy];
	gMonitor = monitor;
	// The link was only named now. If Shift is already down, the listener missed it.
	if (OnlyShift(NSEvent.modifierFlags)) AskAgain(@[@0.03, @0.25, @0.6]);
	return monitor;
}
static void Remove(id self, SEL command, id monitor) {
	if (monitor && monitor == gMonitor) { gListener = nil; gMonitor = nil; gRound++; }
	gOriginalRemove(self, command, monitor);
}

#pragma mark - The page's answer

static NSString *const kFocus = @"if (activeElement && isTextElement(activeElement)) {";
static NSString *const kLookup = @"const element = document.elementFromPoint(point.x, point.y);";
static NSString *const kByShift = @"const selectors = [];"; // an automatic preview has a list here
// What's drawn on top first, as Arc does. If that's in no link, the link that the browser itself has under the pointer, also inside web components.
static NSString *const kBetterLookup =
	@"const element = (() => {"
	@"const top = document.elementFromPoint(point.x, point.y);"
	@"if (top && top.closest('a[href]')) return top;"
	@"const hovered = root => {"
	@"for (const e of root.querySelectorAll(':hover')) if (e.shadowRoot) { const inside = hovered(e.shadowRoot); if (inside) return inside; }"
	@"return [...root.querySelectorAll('a[href]:hover')].pop();"
	@"};"
	@"try { return hovered(document) ?? top; } catch (e) { return top; }"
	@"})();";

// Someone typing a capital letter with the pointer over a link doesn't want a preview. Someone who moved the pointer since the last key does.
static BOOL PointingNotTyping(void) {
	return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGEventMouseMoved)
		< CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGEventKeyDown);
}

static NSString *Better(NSString *script) {
	script = [script stringByReplacingOccurrencesOfString:kLookup withString:kBetterLookup];
	return PointingNotTyping() ? [script stringByReplacingOccurrencesOfString:kFocus withString:@"if (false) {"] : script;
}

#pragma mark - Google's own links

// To someone who isn't signed in, Google gives its results as www.google.com/goto?url=CAES…, which it answers with a redirect to the page. Arc takes
// the "url" of any Google address for the page's own (0x1007778e4, 0x1020717a0), which was right for google.com/url. Here it's no address at all,
// so every preview on a results page said "No preview available". So Google is asked where the link goes, and Arc gets that instead.

BOOL ArcModIsGoogleGoto(NSURL *url) {
	return [@[@"https", @"http"] containsObject:url.scheme.lowercaseString ?: @""] && [url.path isEqual:@"/goto"] && [url.query containsString:@"url="]
		&& [url.host.lowercaseString rangeOfString:@"^(www\\.)?google\\.(com|[a-z]{2}|com?\\.[a-z]{2})$" options:NSRegularExpressionSearch].location != NSNotFound;
}

static const NSTimeInterval kGotoSeconds = 3;
@interface ArcModGotoAnswer : NSObject <NSURLSessionTaskDelegate>
@end
@implementation ArcModGotoAnswer
// Only the address is wanted. The preview downloads the page itself, or doesn't.
- (void)URLSession:(__unused NSURLSession *)session task:(__unused NSURLSessionTask *)task willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)response newRequest:(__unused NSURLRequest *)request
	completionHandler:(void (^)(NSURLRequest *))handler { handler(nil); }
@end

void ArcModFollowGoto(NSURL *url, NSURLSessionConfiguration *configuration, void (^found)(NSURL *page)) {
	static NSCache<NSURL *, NSURL *> *known;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ known = [NSCache new]; known.countLimit = 200; });
	NSURL *before = [known objectForKey:url];
	if (before) { found(before); return; }
	// Google made the link, so it learns nothing from this but that it was looked at. No cookies go along.
	configuration.HTTPShouldSetCookies = NO;
	configuration.timeoutIntervalForResource = kGotoSeconds;
	NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:[ArcModGotoAnswer new] delegateQueue:nil];
	[[session dataTaskWithURL:url completionHandler:^(__unused NSData *data, NSURLResponse *response, __unused NSError *error) {
		NSHTTPURLResponse *answer = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
		NSString *place = answer.statusCode >= 300 && answer.statusCode < 400 ? [answer valueForHTTPHeaderField:@"Location"] : nil;
		NSURL *page = place ? [NSURL URLWithString:place relativeToURL:url].absoluteURL : nil;
		if (![@[@"https", @"http"] containsObject:page.scheme.lowercaseString ?: @""] || !page.host.length || ArcModIsGoogleGoto(page)) page = nil;
		if (page) [known setObject:page forKey:url];
		dispatch_async(dispatch_get_main_queue(), ^{ found(page); });
	}] resume];
	[session finishTasksAndInvalidate];
}

/// The page's answer with the link's own address in it, once that's known. `pass` is called once, on the main thread; at once when there's nothing to do.
static void WithRealAddress(NSString *json, void (^pass)(NSString *json)) {
	NSData *data = [json containsString:@"/goto?"] ? [json dataUsingEncoding:NSUTF8StringEncoding] : nil;
	NSDictionary *answer = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
	NSString *address = [answer isKindOfClass:NSDictionary.class] && [answer[@"url"] isKindOfClass:NSString.class] ? answer[@"url"] : nil;
	NSURL *url = address ? [NSURL URLWithString:address] : nil;
	if (!url || !ArcModIsGoogleGoto(url)) { pass(json); return; }
	NSPoint before = NSEvent.mouseLocation;
	CGFloat wide = MAX(40, [answer[@"width"] isKindOfClass:NSNumber.class] ? [answer[@"width"] doubleValue] : 0), high = MAX(24, [answer[@"height"] isKindOfClass:NSNumber.class] ? [answer[@"height"] doubleValue] : 0);
	ArcModFollowGoto(url, NSURLSessionConfiguration.ephemeralSessionConfiguration, ^(NSURL *page) {
		// The pointer went elsewhere meanwhile: that link's preview would come up over another one.
		NSPoint now = NSEvent.mouseLocation;
		if (fabs(now.x - before.x) > wide || fabs(now.y - before.y) > high) { gFound = NO; pass(@"{}"); return; }
		NSMutableDictionary *changed = [answer mutableCopy];
		changed[@"url"] = page.absoluteString ?: address;
		NSData *written = [NSJSONSerialization dataWithJSONObject:changed options:0 error:NULL];
		Log(page ? @"a Google link was followed to its page" : @"Google didn't say where a link goes");
		pass(written ? [[NSString alloc] initWithData:written encoding:NSUTF8StringEncoding] : json);
	});
}

static void Execute(id self, SEL command, NSString *script, NSString *reason, void (^completion)(NSString *, BOOL)) {
	if (!completion || ![script isKindOfClass:NSString.class] || script.length > 20000 || ![script containsString:kLookup]) {
		gOriginalExecute(self, command, script, reason, completion);
		return;
	}
	BOOL byShift = [script containsString:kByShift];
	gOriginalExecute(self, command, byShift ? Better(script) : script, reason, ^(NSString *json, BOOL ran) {
		if (!ran || ![json isKindOfClass:NSString.class]) { completion(json, ran); return; }
		// Also while Google is still being asked, so that the repeats don't ask again.
		if (byShift && [json rangeOfString:@"\"url\"\\s*:\\s*\"" options:NSRegularExpressionSearch].location != NSNotFound) gFound = YES;
		WithRealAddress(json, ^(NSString *better) { completion(better, YES); });
	});
}

void ArcModInstallHoverShift(void) {
	Method execute = class_getInstanceMethod(NSClassFromString(@"ArcWebContents"), NSSelectorFromString(@"executeJavascript:reason:completion:"));
	Method add = class_getClassMethod(NSEvent.class, @selector(addLocalMonitorForEventsMatchingMask:handler:)), remove = class_getClassMethod(NSEvent.class, @selector(removeMonitor:));
	if (!NSClassFromString(@"HoverCards.HoverCardsController") || !execute || method_getNumberOfArguments(execute) != 5 || !add || !remove) {
		Log(@"not the expected build; Shift works as in Arc");
		return;
	}
	gOriginalExecute = (void (*)(id, SEL, NSString *, NSString *, id))method_setImplementation(execute, (IMP)Execute);
	gOriginalAdd = (id (*)(id, SEL, NSEventMask, Listener))method_setImplementation(add, (IMP)Add);
	gOriginalRemove = (void (*)(id, SEL, id))method_setImplementation(remove, (IMP)Remove);
}
