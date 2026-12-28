// The browser window behind the welcome, in windows that are never shown.
//   clang -fobjc-arc -Wall -Wextra -Werror -framework AppKit -iquote mods/local mods/local/Curtain.m mods/local/Curtain.test.m -o /tmp/curtain && /tmp/curtain
#import "Curtain.h"
#import <objc/runtime.h>

void ArcModLogLine(__unused NSString *area, __unused NSString *format, ...) {}
static int failed;
static void Check(const char *name, BOOL right) { failed += !right; printf("%s %s\n", right ? "ok  " : "FAIL", name); }
static NSMutableSet *gShown; // stands in for the screen
static BOOL Visible(NSWindow *self, __unused SEL command) { return [gShown containsObject:self]; }
static NSWindow *Make(Class type) {
	NSWindow *window = [[type alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	[gShown addObject:window];
	return window;
}
static void Wait(NSTimeInterval seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

int main(void) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
		gShown = [NSMutableSet new];
		Class browser = objc_allocateClassPair(NSWindow.class, "Arc.BrowserWindow", 0);
		class_addMethod(browser, @selector(isVisible), (IMP)Visible, "c@:");
		objc_registerClassPair(browser);

		NSWindow *before = Make(browser);
		Check("a window is left alone without the curtain", before.alphaValue == 1 && !ArcModCurtainKeep());
		ArcModCurtainClose();
		NSWindow *window = Make(browser), *other = Make(NSWindow.class);
		Check("a browser window begins invisible", window.alphaValue == 0);
		Check("other windows don't, so dialogs and the welcome are seen", other.alphaValue == 1);
		window.alphaValue = 1;
		Check("it's kept that way, also when Arc shows it", ArcModCurtainKeep() && window.alphaValue == 0 && before.alphaValue == 0);

		ArcModCurtainOpen(YES);
		Check("the welcome's opening doesn't show it", window.alphaValue == 0);
		[gShown removeObject:window];
		Wait(0.3);
		Check("put away by the welcome, it's ready to come back", window.alphaValue == 1);
		Check("one that's still on screen waits", before.alphaValue == 0);
		Wait(2.2);
		Check("but never for good", before.alphaValue == 1);
		Check("later windows are as usual", Make(browser).alphaValue == 1 && !ArcModCurtainKeep());

		ArcModCurtainClose();
		window = Make(browser);
		ArcModCurtainOpen(NO);
		Check("without a welcome it's shown at once", window.alphaValue == 1);
	}
	return failed != 0;
}
