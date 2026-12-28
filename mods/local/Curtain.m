#import "Curtain.h"
#import "Log.h"
#import <objc/runtime.h>

static const NSTimeInterval kLongest = 20, kForWelcome = 2;
static BOOL gClosed;
static CFAbsoluteTime gSince; // when the first window came
static NSHashTable<NSWindow *> *gBehind;

static BOOL IsBrowser(NSWindow *window) { return [NSStringFromClass(window.class) isEqualToString:@"Arc.BrowserWindow"]; }
static void PutBehind(NSWindow *window) {
	if (!gClosed || !IsBrowser(window)) return;
	if (!gSince) gSince = CFAbsoluteTimeGetCurrent();
	[gBehind addObject:window];
	if (window.alphaValue > 0) window.alphaValue = 0;
}

// From its very beginning, so there's no first frame to see.
typedef id (*InitWindow)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
static InitWindow gInit;
static id Init(id self, SEL command, NSRect frame, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer) {
	NSWindow *window = gInit(self, command, frame, style, backing, defer);
	PutBehind(window);
	return window;
}

void ArcModCurtainClose(void) {
	if (gClosed) return;
	gClosed = YES, gSince = 0, gBehind = [NSHashTable weakObjectsHashTable];
	if (gInit) return;
	Method method = class_getInstanceMethod(NSWindow.class, @selector(initWithContentRect:styleMask:backing:defer:));
	gInit = (InitWindow)method_getImplementation(method);
	method_setImplementation(method, (IMP)Init);
}

BOOL ArcModCurtainKeep(void) {
	if (!gClosed) return NO;
	for (NSWindow *window in NSApp.windows) PutBehind(window);
	if (!gSince || CFAbsoluteTimeGetCurrent() - gSince < kLongest) return YES;
	ArcModLogLine(@"welcome", @"it takes long, so the browser window is shown");
	ArcModCurtainOpen(NO);
	return NO;
}

static void Reveal(CFAbsoluteTime until) {
	BOOL all = CFAbsoluteTimeGetCurrent() >= until;
	if (all) gClosed = NO;
	else for (NSWindow *window in NSApp.windows) PutBehind(window);
	for (NSWindow *window in gBehind.allObjects) if (all || !window.visible) {
		window.alphaValue = 1;
		[gBehind removeObject:window];
	}
	if (!all) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{ Reveal(until); });
}
void ArcModCurtainOpen(BOOL afterWelcome) {
	if (gClosed) Reveal(afterWelcome ? CFAbsoluteTimeGetCurrent() + kForWelcome : 0);
}
