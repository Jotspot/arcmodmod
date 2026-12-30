// clang -fobjc-arc -framework AppKit mods/local/UpdateWarning.m mods/local/UpdateWarning.test.m -o /tmp/warn && /tmp/warn [folder for pictures]
#import "UpdateWarning.h"

static int gFailed;
static void Check(BOOL right, NSString *what) { printf("%s  %s\n", right ? "ok" : "FAIL", what.UTF8String); gFailed += !right; }

int main(int count, char **arguments) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		NSString *folder = count > 1 ? @(arguments[1]) : nil;
		__block NSMutableSet *seen = [NSMutableSet new];
		__block int shown = 0;
		BOOL went = ArcModGoesWithoutTweaks(@"v9.9.9", ^NSModalResponse(NSAlert *alert) {
			shown++;
			[seen addObject:alert.messageText];
			NSButton *stay = alert.buttons[0], *on = alert.buttons[1];
			Check([stay.keyEquivalent isEqual:@"\r"] && ![on.keyEquivalent isEqual:@"\r"], [NSString stringWithFormat:@"stage %d: Return keeps Arc Mod Mod", shown]);
			Check((alert.alertStyle == NSAlertStyleCritical) == (shown > 2), @"and it gets more urgent");
			if (shown == 5) {
				NSTextField *field = (NSTextField *)alert.accessoryView;
				Check(!on.enabled, @"the last can't go ahead at once");
				field.stringValue = @"remove";
				[(id<NSTextFieldDelegate>)field controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
				Check(!on.enabled, @"nor with other words");
				field.stringValue = [ArcModGoodbye.uppercaseString stringByAppendingString:@" "];
				[(id<NSTextFieldDelegate>)field controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
				Check(on.enabled, @"but with the right ones");
			}
			if (folder) {
				alert.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; // or the text is as white as the picture
				[alert layout];
				NSView *view = alert.window.contentView;
				NSBitmapImageRep *picture = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
				[view cacheDisplayInRect:view.bounds toBitmapImageRep:picture];
				[[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"warning-%d.png", shown]] atomically:YES];
			}
			return NSAlertSecondButtonReturn;
		});
		Check(went && shown == 5 && seen.count == 5, @"after five different ones it goes ahead");
		for (int stop = 1; stop <= 5; stop++) {
			__block int now = 0;
			BOOL gone = ArcModGoesWithoutTweaks(@"v9.9.9", ^NSModalResponse(__unused NSAlert *alert) { return ++now == stop ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn; });
			Check(!gone && now == stop, [NSString stringWithFormat:@"staying at %d ends it", stop]);
		}
	}
	return gFailed ? 1 : 0;
}
