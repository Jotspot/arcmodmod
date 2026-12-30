#import <AppKit/AppKit.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>

static const struct mach_header *ArcModMemberCardImage(void) { return NULL; }
#define ARCMOD_MEMBER_CARD_TEST 1
#import "MemberCard.m"
#import "ReleaseSource.m"

@interface TestGeneralPreferencePaneView : NSView
@property (nonatomic) NSUInteger layoutCount;
@property (nonatomic, strong) NSScrollView *inner;
@end
@implementation TestGeneralPreferencePaneView
- (BOOL)isFlipped { return YES; }
- (void)layout {
	[super layout];
	self.layoutCount++;
	// Simulate Arc's PreferencesPaneContainer(.frame(height: 562)): inner scroll view stays 562pt centered in self.
	CGFloat h = 562;
	self.inner.frame = NSMakeRect(0, floor((NSHeight(self.bounds) - h) / 2), NSWidth(self.bounds), h);
}
@end

int main(void) {
	@autoreleasepool {
		NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 684, 562)];
		NSView *tabs = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 684, 562)];
		[root addSubview:tabs];

		TestGeneralPreferencePaneView *general = [[TestGeneralPreferencePaneView alloc] initWithFrame:NSMakeRect(0, 0, 684, 562)];
		general.translatesAutoresizingMaskIntoConstraints = NO;
		NSScrollView *inner = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 684, 562)];
		inner.hasVerticalScroller = YES;
		ArcModCardFlipped *innerDoc = [[ArcModCardFlipped alloc] initWithFrame:NSMakeRect(0, 0, 684, 740)];
		NSButton *bottomButton = [NSButton buttonWithTitle:@"Bottom General Action" target:nil action:nil];
		bottomButton.frame = NSMakeRect(40, 690, 180, 28);
		[innerDoc addSubview:bottomButton];
		inner.documentView = innerDoc;
		general.inner = inner;
		[general addSubview:inner];
		[tabs addSubview:general];
		[NSLayoutConstraint activateConstraints:@[
			[general.topAnchor constraintEqualToAnchor:tabs.topAnchor],
			[general.bottomAnchor constraintEqualToAnchor:tabs.bottomAnchor],
			[general.leadingAnchor constraintEqualToAnchor:tabs.leadingAnchor],
			[general.trailingAnchor constraintEqualToAnchor:tabs.trailingAnchor],
		]];
		[tabs layoutSubtreeIfNeeded];

		NSArray<ArcModReleaseSource *> *sources = [ArcModReleaseSource sourcesWithInfo:@{@"ArcModVersion": @"v0.2.4"}]; // rows doesn't keep it
		ArcModMemberRows rows = { .updatesOn = YES, .updatesAllowed = YES, .importAllowed = YES, .sources = sources };
		NSView *pane = ArcModBuildMemberPane(rows, nil);
		assert(ArcModOpenMemberPage(tabs, pane));
		[tabs layoutSubtreeIfNeeded];

		// Pumping the run loop while General's content exceeds 562pt must not trigger an infinite layout loop.
		general.layoutCount = 0;
		[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
		assert(general.layoutCount == 0);
		assert(fabs(NSHeight(general.frame) - 562) < 1);
		assert(fabs(NSHeight(gPage.documentView.frame) - (ArcModMemberPaneHeight + 740)) < 2);

		// Scrolling the outer page past the card moves General and its inner clip view in lockstep so controls at the bottom remain clickable.
		CGFloat maxPageY = NSHeight(gPage.documentView.frame) - NSHeight(gPage.contentView.bounds);
		[gPage.contentView scrollToPoint:NSMakePoint(0, maxPageY)];
		[gPage reflectScrolledClipView:gPage.contentView];
		[NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:gPage.contentView];
		assert(fabs(NSMinY(general.frame) - maxPageY) < 1);
		assert(fabs(NSMinY(inner.contentView.bounds) - (740 - 562)) < 1);

		NSPoint ptInContent = [tabs convertPoint:NSMakePoint(80, 704) fromView:innerDoc];
		NSView *hit = [tabs hitTest:[tabs.superview convertPoint:ptInContent fromView:tabs]];
		assert(hit == bottomButton || [hit isDescendantOf:bottomButton]);

		// Card action buttons underneath the card receive hits cleanly and toggle hover tint.
		[gPage.contentView scrollToPoint:NSZeroPoint];
		[NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:gPage.contentView];
		NSMutableArray<ArcModCardIconButton *> *iconButtons = [NSMutableArray new];
		for (NSView *sub in pane.subviews)
			if ([sub isKindOfClass:ArcModCardIconButton.class]) [iconButtons addObject:(ArcModCardIconButton *)sub];
		assert(iconButtons.count == 3);
		ArcModCardIconButton *firstIcon = iconButtons[0];
		NSPoint iconPt = [pane.superview convertPoint:NSMakePoint(NSMidX(firstIcon.frame), NSMidY(firstIcon.frame)) fromView:pane];
		assert([pane hitTest:iconPt] == firstIcon);
		assert([firstIcon.contentTintColor isEqual:NSColor.secondaryLabelColor]);
		NSEvent *dummy = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
		[firstIcon mouseEntered:dummy];
		assert([firstIcon.contentTintColor isEqual:NSColor.labelColor]);
		[firstIcon mouseExited:dummy];
		assert([firstIcon.contentTintColor isEqual:NSColor.secondaryLabelColor]);

		// Share lifts the card off the page, once, and leaves the live one hidden under it until it's back.
		NSWindow *window = [[NSWindow alloc] initWithContentRect:root.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; // never shown
		window.releasedWhenClosed = NO;
		window.contentView = root;
		NSImage *picture = [NSImage imageWithSize:NSMakeSize(412, 531) flipped:NO drawingHandler:^BOOL(NSRect rect) { [NSColor.blueColor setFill]; NSRectFill(rect); [NSColor.whiteColor setFill]; NSRectFill(NSInsetRect(rect, 86, 86)); return YES; }];
		ArcModCardArt *art = [ArcModCardArt artFromImage:[picture CGImageForProposedRect:NULL context:nil hints:nil]];
		NSView *live = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 360)];
		[pane addSubview:live];
		[pane setValue:live forKey:@"_card"];
		[pane setValue:art forKey:@"_art"];
		ArcModCardStage *(^stage)(void) = ^ArcModCardStage *{ for (NSView *view in tabs.subviews) if ([view isKindOfClass:ArcModCardStage.class]) return (ArcModCardStage *)view; return nil; };
		[(ArcModMemberPane *)pane share:nil];
		assert(stage() && NSEqualRects(stage().frame, tabs.bounds) && live.alphaValue == 0);
		[(ArcModMemberPane *)pane share:nil];
		assert(tabs.subviews.lastObject == stage());
		[stage() close];
		[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
		assert(!stage() && live.alphaValue == 1);
		// It can be shared again, and goes when the page does.
		[(ArcModMemberPane *)pane share:nil];
		assert(stage());

		// Closing restores General to its original container and scroll state.
		ArcModCloseMemberPage();
		assert(!stage());
		assert(general.superview == tabs);
		assert(NSMinY(inner.contentView.bounds) == 0);
		assert(inner.hasVerticalScroller == YES);
		printf("MemberCard tests passed!\n");
	}
	return 0;
}
