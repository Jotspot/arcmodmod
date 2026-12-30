#import "UpdateWarning.h"

NSString *const ArcModGoodbye = @"remove Arc Mod Mod";

@interface ArcModGoodbyeField : NSTextField <NSTextFieldDelegate>
@property(nonatomic, weak) NSButton *button;
@end
@implementation ArcModGoodbyeField
- (void)controlTextDidChange:(__unused NSNotification *)note { [self check]; }
- (void)check {
	NSString *typed = [self.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	self.button.enabled = [typed caseInsensitiveCompare:ArcModGoodbye] == NSOrderedSame;
}
@end

BOOL ArcModGoesWithoutTweaks(NSString *version, NSModalResponse (^show)(NSAlert *)) {
	NSArray<NSArray<NSString *> *> *stages = @[
		@[[NSString stringWithFormat:@"Wait for Arc Mod Mod before you get ArcMod %@?", version],
			@"You have Arc Mod Mod, which is built on ArcMod. Its next release brings the new ArcMod with it, once the two have been tested together.", @"Wait", @"Continue\u2026"],
		@[@"This removes Arc Mod Mod", @"ArcMod by itself replaces the whole app. Agents, Max on your own AI, Browse for Me, Reader, low data mode and your member card all go.", @"Keep Arc Mod Mod", @"Continue\u2026"],
		@[@"Your notes, Easels and Boosts won\u2019t open", @"Their files stay on this Mac, but ArcMod by itself can\u2019t show them. You\u2019d have to install Arc Mod Mod again to get to them.", @"Keep Arc Mod Mod", @"Continue Anyway\u2026"],
		@[@"Getting it back may not work right away", [NSString stringWithFormat:@"Arc Mod Mod hasn\u2019t been tested with ArcMod %@. If you install it again before its next release, you go back to the older ArcMod, and it may not read what the newer one saved.", version], @"Keep Arc Mod Mod", @"I Understand, Continue\u2026"],
		@[@"Last chance: remove Arc Mod Mod?", [NSString stringWithFormat:@"To go ahead, type \u201C%@\u201D.", ArcModGoodbye], @"Keep Arc Mod Mod", @"Remove and Update"],
	];
	for (NSArray<NSString *> *stage in stages) {
		NSUInteger number = [stages indexOfObjectIdenticalTo:stage];
		NSAlert *alert = [NSAlert new];
		alert.window.preventsApplicationTerminationWhenModal = NO; // as ArcModNewAlert
		alert.alertStyle = number < 2 ? NSAlertStyleWarning : NSAlertStyleCritical;
		alert.messageText = stage[0], alert.informativeText = stage[1];
		// AppKit gives the first button Return.
		[alert addButtonWithTitle:stage[2]];
		NSButton *on = [alert addButtonWithTitle:stage[3]];
		on.hasDestructiveAction = number >= 2;
		on.keyEquivalent = @"";
		ArcModGoodbyeField *field = nil;
		if (number == stages.count - 1) {
			field = [[ArcModGoodbyeField alloc] initWithFrame:NSMakeRect(0, 0, 230, 24)];
			field.placeholderString = ArcModGoodbye;
			field.accessibilityLabel = [NSString stringWithFormat:@"Type %@", ArcModGoodbye];
			field.delegate = field;
			field.button = on;
			[field check];
			alert.accessoryView = field;
			alert.window.initialFirstResponder = field;
		}
		if (show(alert) != NSAlertSecondButtonReturn) return NO;
	}
	return YES;
}
