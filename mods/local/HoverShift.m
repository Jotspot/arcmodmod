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

static void Execute(id self, SEL command, NSString *script, NSString *reason, void (^completion)(NSString *, BOOL)) {
	if (!completion || ![script isKindOfClass:NSString.class] || script.length > 20000 || ![script containsString:kLookup] || ![script containsString:kByShift]) {
		gOriginalExecute(self, command, script, reason, completion);
		return;
	}
	gOriginalExecute(self, command, Better(script), reason, ^(NSString *json, BOOL ran) {
		if (ran && [json isKindOfClass:NSString.class] && [json rangeOfString:@"\"url\"\\s*:\\s*\"" options:NSRegularExpressionSearch].location != NSNotFound) gFound = YES;
		completion(json, ran);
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
