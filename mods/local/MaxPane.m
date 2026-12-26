#import "MaxPane.h"
#import "AgentsPage.h"
#import "AgentTools.h"
#import "Agents.h"
#import "CommandBarAI.h"
#import "TidyTabs.h"
#import "BrowseForMe.h"
#import "InstantOpenRow.h"
#import "Log.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// Settings → Max is Arc's own SwiftUI view: its banner, "Turn On Max", and its features with their pictures. The build picks
// which features it lists (tools/patch-local-mode.ts). ArcMod's options go below them, in the same scroll view, in place of
// Arc's footer, which says that data goes to its AI partners. Sizes and spacing are measured from Arc's rows.

static const CGFloat kCardInset = 64, kCardWidth = 556, kCardGap = 24, kRowInset = 10, kGear = 16, kGearGap = 5;

// The outline Arc draws around a group of settings.
@interface ArcModMaxCard : NSView
@end
@implementation ArcModMaxCard
- (void)drawRect:(__unused NSRect)dirty {
	[NSColor.separatorColor setStroke];
	[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:5 yRadius:5] stroke];
}
@end

@interface ArcModMaxOptions : NSView
@property (nonatomic, weak) NSScrollView *scroll;
@property (nonatomic) CGFloat arcHeight, neededHeight; // of the scrolled document: what Arc gives it, and what ArcMod's options need
- (void)place;
@end

static __weak ArcModMaxOptions *gOptions;
static BOOL Showing(void) { return gOptions.window.visible && !gOptions.hiddenOrHasHiddenAncestor; }

static NSTextField *Label(NSString *text, CGFloat size, NSColor *color) {
	NSTextField *label = [NSTextField wrappingLabelWithString:text];
	label.font = [NSFont systemFontOfSize:size];
	label.textColor = color;
	label.selectable = NO;
	[label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	return label;
}

static NSStackView *Stack(NSArray<NSView *> *views, NSUserInterfaceLayoutOrientation orientation, CGFloat spacing) {
	NSStackView *stack = [NSStackView stackViewWithViews:views];
	stack.orientation = orientation;
	stack.alignment = orientation == NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
	stack.spacing = spacing;
	return stack;
}

// A small gear, left of a row's switch: all that fits there beside Arc's own text.
static NSButton *OptionsButton(id target, SEL action) {
	NSImage *gear = [[NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"Options"] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightRegular]];
	NSButton *button = [NSButton buttonWithImage:gear target:target action:action];
	button.bordered = NO, button.imagePosition = NSImageOnly, button.contentTintColor = NSColor.secondaryLabelColor;
	button.toolTip = @"Options…", button.accessibilityLabel = @"Options";
	[button setFrameSize:NSMakeSize(kGear, kGear)];
	[button.widthAnchor constraintEqualToConstant:kGear].active = YES;
	return button;
}

// Where Instant Links' options button goes: left of its switch, where Arc's text leaves some 23 points. SwiftUI draws the titles itself, so the row
// is known by its place: Arc's pane (0x101ffb600) always adds Tidy Tabs first and Instant Links second, and the build lists both. The card above has one switch.
static NSRect InstantLinksButtonRect(NSView *document) {
	NSMutableArray<NSValue *> *switches = [NSMutableArray new];
	NSMutableArray<NSView *> *left = [NSMutableArray arrayWithObject:document];
	while (left.count) {
		NSView *view = left.lastObject;
		[left removeLastObject];
		if ([view isKindOfClass:NSSwitch.class]) [switches addObject:[NSValue valueWithRect:[document convertRect:view.bounds fromView:view]]];
		else [left addObjectsFromArray:view.subviews];
	}
	[switches sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) { return [@(NSMinY(a.rectValue)) compare:@(NSMinY(b.rectValue))]; }];
	for (NSView *group in document.subviews) for (NSView *view in group.subviews) {
		if (NSWidth(view.frame) != kCardWidth) continue;
		NSRect card = [document convertRect:view.bounds fromView:view];
		NSArray<NSValue *> *rows = [switches filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSValue *control, __unused NSDictionary *bindings) { return NSContainsRect(card, control.rectValue); }]];
		if (rows.count < 6) continue;
		NSRect toggle = rows[1].rectValue;
		return NSMakeRect(NSMinX(toggle) - kGearGap - kGear, round(NSMidY(toggle) - kGear / 2), kGear, kGear);
	}
	return NSZeroRect;
}

// A picture in the style of Arc's for ChatGPT: the Command Bar, running off the side, with the assistant's name in it.
static NSImage *AssistantPicture(NSString *name) {
	NSColor *color = ArcModAssistantColor(name);
	return [NSImage imageWithSize:NSMakeSize(94, 62) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
		[NSColor.whiteColor setFill];
		[[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:5 yRadius:5] fill];
		NSBezierPath *inside = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 3, 3) xRadius:2.5 yRadius:2.5];
		[color setFill];
		[inside fill];
		[inside addClip];
		NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(11.5, 20.5, 110, 21) xRadius:4 yRadius:4];
		[NSGraphicsContext saveGraphicsState];
		NSShadow *shadow = [NSShadow new];
		shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.25];
		shadow.shadowBlurRadius = 6;
		shadow.shadowOffset = NSMakeSize(0, -2);
		[shadow set];
		[[NSColor colorWithWhite:0.92 alpha:1] setFill];
		[bar fill];
		[NSGraphicsContext restoreGraphicsState];
		NSBezierPath *glass = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(18, 28.5, 4, 4)];
		[glass moveToPoint:NSMakePoint(21.5, 32)];
		[glass lineToPoint:NSMakePoint(23, 33.5)];
		glass.lineWidth = 0.8;
		[[NSColor colorWithWhite:0.15 alpha:1] setStroke];
		[glass stroke];
		NSDictionary *nameStyle = @{NSFontAttributeName: [NSFont systemFontOfSize:5.2 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.whiteColor};
		NSSize size = [name sizeWithAttributes:nameStyle];
		NSRect pill = NSMakeRect(28, 26.2, size.width + 8, 9.6);
		[color setFill];
		[[NSBezierPath bezierPathWithRoundedRect:pill xRadius:4.8 yRadius:4.8] fill];
		[name drawAtPoint:NSMakePoint(NSMinX(pill) + 4, NSMidY(pill) - size.height / 2) withAttributes:nameStyle];
		NSDictionary *hintStyle = @{NSFontAttributeName: [NSFont systemFontOfSize:6.5], NSForegroundColorAttributeName: [NSColor colorWithWhite:0.6 alpha:1]};
		NSString *hint = @"Ask\u2026";
		[hint drawAtPoint:NSMakePoint(NSMaxX(pill) + 4.5, NSMidY(pill) - [hint sizeWithAttributes:hintStyle].height / 2) withAttributes:hintStyle];
		return YES;
	}];
}

@implementation ArcModMaxOptions {
	NSStackView *_content;
	NSButton *_instantOpenButton;
	BOOL _changingTools, _missingInstantLinksLogged;
}
- (BOOL)isFlipped { return YES; }

- (NSSwitch *)switchFor:(NSString *)name on:(BOOL)on action:(SEL)action {
	NSSwitch *control = [NSSwitch new];
	control.controlSize = NSControlSizeMini;
	control.state = on ? NSControlStateValueOn : NSControlStateValueOff;
	control.identifier = name;
	control.target = self;
	control.action = action;
	control.accessibilityLabel = name;
	return control;
}

- (NSView *)rowWithLeading:(NSView *)leading title:(NSString *)title detail:(NSString *)detail controls:(NSArray<NSView *> *)controls gap:(CGFloat)gap {
	NSStackView *text = Stack(@[Label(title, 13, NSColor.labelColor), Label(detail, 11.5, NSColor.secondaryLabelColor)], NSUserInterfaceLayoutOrientationVertical, 3);
	NSStackView *trailing = Stack(controls, NSUserInterfaceLayoutOrientationHorizontal, 8);
	if (controls.count == 2) [trailing setCustomSpacing:kGearGap afterView:controls[0]];
	NSView *row = [NSView new];
	for (NSView *view in @[leading, text, trailing]) {
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[row addSubview:view];
		[view.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:9.5].active = YES;
		[view.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor constant:-9.5].active = YES;
		[view.centerYAnchor constraintEqualToAnchor:row.centerYAnchor].active = YES;
	}
	[trailing setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
	[NSLayoutConstraint activateConstraints:@[
		[leading.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:kRowInset],
		[text.leadingAnchor constraintEqualToAnchor:leading.trailingAnchor constant:gap],
		[trailing.leadingAnchor constraintGreaterThanOrEqualToAnchor:text.trailingAnchor constant:16],
		[trailing.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-kRowInset],
	]];
	return row;
}

- (NSView *)card:(NSArray<NSView *> *)rows {
	NSStackView *stack = Stack(@[], NSUserInterfaceLayoutOrientationVertical, 0);
	stack.alignment = NSLayoutAttributeCenterX;
	for (NSView *row in rows) {
		if (stack.arrangedSubviews.count) {
			NSBox *line = [NSBox new];
			line.boxType = NSBoxSeparator;
			[stack addArrangedSubview:line];
			[line.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-2 * kRowInset].active = YES;
		}
		[stack addArrangedSubview:row];
		[row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
	}
	ArcModMaxCard *box = [ArcModMaxCard new];
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[box addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[box.widthAnchor constraintEqualToConstant:kCardWidth],
		[stack.topAnchor constraintEqualToAnchor:box.topAnchor], [stack.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
		[stack.leadingAnchor constraintEqualToAnchor:box.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
	]];
	return box;
}

- (NSView *)assistantRow:(NSString *)name {
	NSImageView *picture = [NSImageView imageViewWithImage:AssistantPicture(name)];
	NSString *detail = [NSString stringWithFormat:@"Start typing \u201c%@\u201d, hit Tab, and ask. Your question is filled in on its page; press Return there to send it.", name];
	return [self rowWithLeading:picture title:[name stringByAppendingString:@" in the Command Bar"] detail:detail
		controls:@[[self switchFor:name on:ArcModAssistantOn(name) action:@selector(setAssistant:)]] gap:16];
}

- (NSView *)agentRow:(NSString *)agent rank:(NSUInteger)rank of:(NSUInteger)count {
	BOOL installed = ArcModAgentInstalled(agent), on = ArcModAgentOn(agent);
	NSDictionary *models = @{ArcModAgentClaude: @"Haiku", ArcModAgentCodex: @"GPT-6 Luna", ArcModAgentAntigravity: @"Gemini Helium"};
	NSTextField *number = [NSTextField labelWithString:[NSString stringWithFormat:@"%lu", (unsigned long)rank + 1]];
	number.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightSemibold];
	number.textColor = installed && on ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor;
	NSMutableArray<NSView *> *controls = [NSMutableArray new];
	for (NSNumber *by in @[@-1, @1]) {
		BOOL up = by.integerValue < 0;
		NSString *label = [NSString stringWithFormat:@"Move %@ %@", ArcModAgentName(agent), up ? @"up" : @"down"];
		NSButton *move = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:up ? @"chevron.up" : @"chevron.down" accessibilityDescription:label] target:self action:@selector(moveAgent:)];
		move.bordered = NO;
		move.identifier = agent;
		move.tag = by.integerValue;
		move.toolTip = label;
		move.enabled = up ? rank > 0 : rank + 1 < count;
		[move.widthAnchor constraintEqualToConstant:18].active = YES;
		[controls addObject:move];
	}
	NSSwitch *control = [self switchFor:agent on:on && installed action:@selector(setAgent:)];
	control.accessibilityLabel = ArcModAgentName(agent);
	control.enabled = installed;
	[controls addObject:control];
	return [self rowWithLeading:number title:ArcModAgentName(agent) detail:installed ? models[agent] : @"Not installed on this Mac" controls:controls gap:12];
}

// The same frame as the assistants' pictures: a browser window with a prompt in it.
static NSImage *AgentToolsPicture(void) {
	return [NSImage imageWithSize:NSMakeSize(94, 62) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
		[NSColor.whiteColor setFill];
		[[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:5 yRadius:5] fill];
		NSBezierPath *inside = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 3, 3) xRadius:2.5 yRadius:2.5];
		[[NSColor colorWithSRGBRed:0.36 green:0.33 blue:0.86 alpha:1] setFill];
		[inside fill];
		[inside addClip];
		NSRect window = NSMakeRect(16, 13, 62, 60);
		[NSGraphicsContext saveGraphicsState];
		NSShadow *shadow = [NSShadow new];
		shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
		shadow.shadowBlurRadius = 6;
		shadow.shadowOffset = NSMakeSize(0, -2);
		[shadow set];
		[[NSColor colorWithWhite:0.96 alpha:1] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:window xRadius:4 yRadius:4] fill];
		[NSGraphicsContext restoreGraphicsState];
		for (int i = 0; i < 3; i++) {
			[[NSColor colorWithWhite:0.75 alpha:1] setFill];
			[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(20 + i * 5, 17, 3, 3)] fill];
		}
		NSRect page = NSMakeRect(20, 24, 54, 60);
		[[NSColor colorWithWhite:0.16 alpha:1] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:page xRadius:2.5 yRadius:2.5] fill];
		[@">_" drawAtPoint:NSMakePoint(25, 28) withAttributes:@{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.whiteColor}];
		return YES;
	}];
}

// An agent at work: its face, as it is on a page, has come across a real website to its picture.
static NSImage *AgentsPicture(void) {
	NSImage *site = [[NSImage alloc] initWithData:[NSData dataWithBytesNoCopy:(void *)kAgentsPage length:sizeof kAgentsPage freeWhenDone:NO]];
	return [NSImage imageWithSize:NSMakeSize(94, 62) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
		void (^box)(NSRect, CGFloat, NSColor *) = ^(NSRect rect, CGFloat round, NSColor *color) {
			[color setFill];
			[[NSBezierPath bezierPathWithRoundedRect:rect xRadius:round yRadius:round] fill];
		};
		NSColor *ground = [NSColor colorWithSRGBRed:0.98 green:0.47 blue:0.35 alpha:1], *ink = [NSColor colorWithWhite:0.12 alpha:1];
		box(bounds, 5, NSColor.whiteColor);
		[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 3, 3) xRadius:2.5 yRadius:2.5] addClip];
		[ground setFill];
		NSRectFill(bounds);
		NSShadow *shadow = [NSShadow new];
		shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.28], shadow.shadowBlurRadius = 6, shadow.shadowOffset = NSMakeSize(0, -2);
		[NSGraphicsContext saveGraphicsState];
		[shadow set];
		NSRect page = NSMakeRect(8, 9, 78, 51);
		box(NSInsetRect(page, -0.5, -0.5), 4.5, NSColor.whiteColor);
		[NSGraphicsContext restoreGraphicsState];
		[NSGraphicsContext saveGraphicsState];
		[[NSBezierPath bezierPathWithRoundedRect:page xRadius:4 yRadius:4] addClip];
		[site drawInRect:page fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
		[NSGraphicsContext restoreGraphicsState];
		// What it's looking at.
		NSBezierPath *picked = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(45.8, 27.2, 39.6, 27.2) xRadius:1.6 yRadius:1.6];
		picked.lineWidth = 1.6;
		[[NSColor colorWithSRGBRed:0.23 green:0.4 blue:0.98 alpha:1] setStroke];
		[picked stroke];
		[NSGraphicsContext saveGraphicsState];
		[shadow set];
		box(NSMakeRect(35.5, 37.5, 19, 19), 9.5, ink);
		[NSGraphicsContext restoreGraphicsState];
		[NSColor.whiteColor setStroke];
		NSBezierPath *edge = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(35.5, 37.5, 19, 19)];
		edge.lineWidth = 1.4;
		[edge stroke];
		for (int i = 0; i < 2; i++) {
			NSBezierPath *eye = [NSBezierPath bezierPath];
			[eye moveToPoint:NSMakePoint(41.9 + i * 4.6, 44.6)], [eye lineToPoint:NSMakePoint(41.9 + i * 4.6, 47.4)];
			eye.lineWidth = 1.9, eye.lineCapStyle = NSLineCapStyleRound;
			[eye stroke];
		}
		return YES;
	}];
}

- (NSView *)agentsRow {
	NSSwitch *control = [self switchFor:@"Agents" on:ArcModAgentsOn() action:@selector(setAgents:)];
	control.enabled = ArcModAgentsAvailable();
	NSMutableArray *controls = [NSMutableArray arrayWithObject:control];
	if (ArcModAgentsOn()) {
		NSButton *options = OptionsButton(self, @selector(showAgentOptions:));
		options.accessibilityLabel = @"Agents options";
		[controls insertObject:options atIndex:0];
	}
	return [self rowWithLeading:[NSImageView imageViewWithImage:AgentsPicture()] title:@"Agents (beta)"
		detail:ArcModAgentsAvailable() ? @"⌘J asks Claude about the page, or has it do something in tabs of its own. Replaces Arc’s own ⌘J. Still a work in progress, so expect rough edges." : @"Needs macOS 14.5 or later" controls:controls gap:16];
}

- (NSView *)agentToolsRow {
	NSSwitch *control = [self switchFor:@"Agent browser tools" on:ArcModAgentToolsOn() action:@selector(setAgentTools:)];
	control.enabled = ArcModAgentToolsAvailable() && !_changingTools;
	return [self rowWithLeading:[NSImageView imageViewWithImage:AgentToolsPicture()] title:@"Agent browser tools" detail:ArcModAgentToolsDetail() controls:@[control] gap:16];
}

// Browse for Me at work: Arc's blue glow on its dark page, and a cursor carrying a result in.
static NSImage *BrowseForMePicture(void) {
	return [NSImage imageWithSize:NSMakeSize(94, 62) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
		[NSColor.whiteColor setFill];
		[[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:5 yRadius:5] fill];
		[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 3, 3) xRadius:2.5 yRadius:2.5] addClip];
		[[NSColor colorWithSRGBRed:0.09 green:0.09 blue:0.17 alpha:1] setFill];
		NSRectFill(bounds);
		void (^glow)(CGFloat, CGFloat, CGFloat, CGFloat, NSColor *) = ^(CGFloat x, CGFloat y, CGFloat width, CGFloat height, NSColor *color) {
			[NSGraphicsContext saveGraphicsState];
			NSAffineTransform *place = [NSAffineTransform transform];
			[place translateXBy:x yBy:y];
			[place scaleXBy:width / 2 yBy:height / 2];
			[place concat];
			[[[NSGradient alloc] initWithColorsAndLocations:color, 0.0, color, 0.35, [color colorWithAlphaComponent:0], 1.0, nil]
				drawFromCenter:NSZeroPoint radius:0 toCenter:NSZeroPoint radius:1 options:0];
			[NSGraphicsContext restoreGraphicsState];
		};
		glow(47, 33, 104, 66, [NSColor colorWithSRGBRed:0.19 green:0.22 blue:0.98 alpha:1]);
		glow(30, 21, 54, 40, [NSColor colorWithSRGBRed:0.2 green:0.5 blue:1 alpha:0.75]);
		glow(70, 44, 44, 30, [NSColor colorWithSRGBRed:0.42 green:0.3 blue:1 alpha:0.6]);
		NSShadow *shadow = [NSShadow new];
		shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.35];
		shadow.shadowBlurRadius = 5;
		shadow.shadowOffset = NSMakeSize(0, -1.5);
		void (^bar)(NSRect, NSColor *) = ^(NSRect rect, NSColor *color) {
			[color setFill];
			[[NSBezierPath bezierPathWithRoundedRect:rect xRadius:MIN(NSHeight(rect) / 2, 2.5) yRadius:MIN(NSHeight(rect) / 2, 2.5)] fill];
		};
		[NSGraphicsContext saveGraphicsState];
		[shadow set];
		[NSColor.whiteColor setFill];
		[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(18, 18, 54, 20) xRadius:4.5 yRadius:4.5] fill];
		[NSGraphicsContext restoreGraphicsState];
		[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:1 green:0.47 blue:0.45 alpha:1] endingColor:[NSColor colorWithSRGBRed:0.3 green:0.3 blue:1 alpha:1]]
			drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(22.5, 22.5, 11, 11) xRadius:3 yRadius:3] angle:45];
		bar(NSMakeRect(38, 23.5, 28, 3.4), [NSColor colorWithWhite:0.2 alpha:1]);
		bar(NSMakeRect(38, 29.6, 18, 2.8), [NSColor colorWithWhite:0.75 alpha:1]);
		// Arc's cursor, as it's drawn in the page.
		NSBezierPath *cursor = [NSBezierPath bezierPath];
		const CGFloat points[7][2] = {{14, 14}, {38, 120}, {62, 89}, {82, 115}, {99, 101}, {80, 77}, {119, 70}};
		for (int i = 0; i < 7; i++) {
			NSPoint point = NSMakePoint(54 + points[i][0] * 0.17, 32 + points[i][1] * 0.17);
			if (i) [cursor lineToPoint:point]; else [cursor moveToPoint:point];
		}
		[cursor closePath];
		cursor.lineWidth = 2.6;
		cursor.lineJoinStyle = NSLineJoinStyleRound;
		[NSGraphicsContext saveGraphicsState];
		[shadow set];
		[NSColor.whiteColor setStroke];
		[cursor stroke];
		[NSGraphicsContext restoreGraphicsState];
		[[NSColor colorWithSRGBRed:0.18 green:0.2 blue:0.22 alpha:1] setFill];
		[cursor fill];
		return YES;
	}];
}

- (NSView *)browseForMeRow {
	return [self rowWithLeading:[NSImageView imageViewWithImage:BrowseForMePicture()] title:@"Browse for Me (beta)"
		detail:@"Dug up from the depths of the Arc archives: an internal prototype left in the app, brought back to life. It reads the top results of a search and writes you a page. Pick it in the Command Bar. Switching it takes effect the next time ArcMod opens."
		controls:@[[self switchFor:@"Browse for Me" on:ArcModBrowseForMeOn() action:@selector(setBrowseForMe:)]] gap:16];
}

// A line of text between the rows of a card.
- (NSView *)textRow:(NSString *)text {
	NSTextField *label = Label(text, 11.5, NSColor.secondaryLabelColor);
	NSView *row = [NSView new];
	label.translatesAutoresizingMaskIntoConstraints = NO;
	[row addSubview:label];
	[NSLayoutConstraint activateConstraints:@[
		[label.topAnchor constraintEqualToAnchor:row.topAnchor constant:10], [label.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-10],
		[label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:kRowInset], [label.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-kRowInset],
	]];
	return row;
}

- (void)build {
	[_content removeFromSuperview];
	NSMutableArray<NSView *> *rows = [@[[self assistantRow:ArcModAssistantClaude], [self assistantRow:ArcModAssistantGemini], [self browseForMeRow], [self agentsRow], [self agentToolsRow],
		[self textRow:@"Arc\u2019s own features, at the top of this page, run on coding agents you already use. The first one is asked; if it can\u2019t answer, the next one is. Claude Code is the quickest."]] mutableCopy];
	NSArray<NSString *> *order = ArcModAgentOrder();
	[order enumerateObjectsUsingBlock:^(NSString *agent, NSUInteger rank, __unused BOOL *stop) { [rows addObject:[self agentRow:agent rank:rank of:order.count]]; }];
	NSTextField *footer = Label(@"Each feature sends what it needs to the agent that\u2019s asked, with your own sign-in: tab titles and sites, a download\u2019s name, or, for 5-Second Previews, Ask on Page, Browse for Me and Agents, "
		@"the page\u2019s text. Instant Links searches with Google, and Browse for Me with DuckDuckGo. Nothing goes to The Browser Company.", 11.5, NSColor.secondaryLabelColor);
	footer.alignment = NSTextAlignmentCenter;
	[footer.widthAnchor constraintEqualToConstant:kCardWidth - 2 * kRowInset].active = YES;
	_content = Stack(@[[self card:rows], footer], NSUserInterfaceLayoutOrientationVertical, kCardGap);
	_content.alignment = NSLayoutAttributeCenterX;
	_content.translatesAutoresizingMaskIntoConstraints = NO;
	[self addSubview:_content];
	[NSLayoutConstraint activateConstraints:@[
		[_content.topAnchor constraintEqualToAnchor:self.topAnchor],
		[_content.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kCardInset],
		[_content.widthAnchor constraintEqualToConstant:kCardWidth],
	]];
	[self place];
	dispatch_async(dispatch_get_main_queue(), ^{ [self placeInstantOpenButton]; });
}

- (void)placeInstantOpenButton {
	NSView *document = self.scroll.documentView;
	if (!_instantOpenButton) {
		_instantOpenButton = OptionsButton(self, @selector(instantOpenMenu:));
		_instantOpenButton.accessibilityLabel = @"Instant Links options";
	}
	NSRect rect = document && self.window ? InstantLinksButtonRect(document) : NSZeroRect;
	if (NSIsEmptyRect(rect)) {
		[_instantOpenButton removeFromSuperview];
		if (!_missingInstantLinksLogged) {
			ArcModLogLine(@"max pane", @"Instant Links' row wasn't found; it has no options button");
			_missingInstantLinksLogged = YES;
		}
		return;
	}
	NSClipView *clip = self.scroll.contentView;
	_instantOpenButton.frame = [clip convertRect:rect fromView:document];
	if (_instantOpenButton.superview != clip) [clip addSubview:_instantOpenButton positioned:NSWindowAbove relativeTo:nil];
}
- (void)instantOpenMenu:(NSButton *)sender {
	NSMenu *menu = [NSMenu new];
	menu.autoenablesItems = NO;
	NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Show Instant Open in Command Bar" action:@selector(setInstantOpenRow:) keyEquivalent:@""];
	item.target = self;
	item.state = ArcModInstantOpenRowOn() ? NSControlStateValueOn : NSControlStateValueOff;
	item.enabled = ArcModInstantOpenRowAvailable();
	if (!item.enabled) item.toolTip = @"Unavailable in this build";
	[menu addItem:item];
	[menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(sender.bounds)) inView:sender];
}
- (void)setInstantOpenRow:(NSMenuItem *)sender { ArcModSetInstantOpenRowOn(sender.state != NSControlStateValueOn); }
- (void)removeFromSuperview { [_instantOpenButton removeFromSuperview]; [super removeFromSuperview]; }

// Below the last of Arc's cards. Arc's own scroll view ignores insets when it's scrolled by hand, so its document is made taller
// instead, by what doesn't fit in Arc's own height.
- (void)place {
	[self placeInstantOpenButton];
	NSView *document = self.scroll.documentView;
	CGFloat cards = 0;
	for (NSView *group in document.subviews)
		for (NSView *view in group.subviews)
			if (NSWidth(view.frame) == kCardWidth) cards = MAX(cards, NSMaxY(view.frame));
	if (!cards) { self.hidden = YES; document.layer.mask = nil; return; }
	self.hidden = NO;
	[self layoutSubtreeIfNeeded];
	CGFloat top = cards + kCardGap, height = _content.fittingSize.height + kCardGap;
	NSRect frame = NSMakeRect(0, top, NSWidth(document.frame), MAX(height, self.arcHeight - top));
	if (!NSEqualRects(self.frame, frame)) self.frame = frame;
	// Only Arc's cards are shown, not the footer below them. This view is over the footer, so its link can't be clicked either.
	CALayer *mask = [CALayer layer];
	mask.backgroundColor = NSColor.blackColor.CGColor;
	mask.frame = NSMakeRect(0, 0, NSWidth(document.frame), cards + 1);
	document.wantsLayer = YES;
	document.layer.mask = mask;
	self.neededHeight = NSMaxY(frame);
	if (NSHeight(document.frame) != MAX(self.arcHeight, self.neededHeight)) [document setFrameSize:NSMakeSize(NSWidth(document.frame), self.arcHeight)];
}

- (void)setBrowseForMe:(NSSwitch *)sender { ArcModSetBrowseForMeOn(sender.state == NSControlStateValueOn); }
- (void)setAssistant:(NSSwitch *)sender { ArcModSetAssistantOn(sender.identifier, sender.state == NSControlStateValueOn); }
- (void)setAgents:(NSSwitch *)sender {
	ArcModSetAgentsOn(sender.state == NSControlStateValueOn);
	dispatch_async(dispatch_get_main_queue(), ^{ [self build]; });
}
- (void)showAgentOptions:(__unused NSButton *)sender { ArcModOpenAgentSettings(); }
- (void)setAgentTools:(NSSwitch *)sender {
	_changingTools = YES;
	sender.enabled = NO;
	ArcModSetAgentToolsOn(sender.state == NSControlStateValueOn, ^{
		self->_changingTools = NO;
		[self build];
	});
}
- (void)setAgent:(NSSwitch *)sender {
	ArcModSetAgentOn(sender.identifier, sender.state == NSControlStateValueOn);
	dispatch_async(dispatch_get_main_queue(), ^{ [self build]; });
}
- (void)moveAgent:(NSButton *)sender {
	ArcModMoveAgent(sender.identifier, sender.tag);
	dispatch_async(dispatch_get_main_queue(), ^{ [self build]; });
}
- (void)dealloc { [_instantOpenButton removeFromSuperview]; [NSNotificationCenter.defaultCenter removeObserver:self]; }
@end

static NSView *Find(NSView *view, BOOL (^matches)(NSView *)) {
	if (matches(view)) return view;
	for (NSView *child in view.subviews) {
		NSView *found = Find(child, matches);
		if (found) return found;
	}
	return nil;
}

static void (*gOriginalSetSize)(NSView *, SEL, NSSize);
static void SetSize(NSView *self, SEL command, NSSize size) {
	ArcModMaxOptions *options = gOptions;
	if (options && options.scroll.documentView == self) {
		options.arcHeight = size.height;
		size.height = MAX(size.height, options.neededHeight);
	}
	gOriginalSetSize(self, command, size);
}

void ArcModExtendMaxPane(NSWindow *settings) {
	NSView *pane = settings.contentView ? Find(settings.contentView, ^BOOL(NSView *view) { return [NSStringFromClass(view.class) containsString:@"MaxPreferencePane"]; }) : nil;
	NSScrollView *scroll = pane ? (NSScrollView *)Find(pane, ^BOOL(NSView *view) { return [view isKindOfClass:NSScrollView.class]; }) : nil;
	if (!scroll.documentView) return;
	ArcModMaxPaneShowing = Showing;
	ArcModMaxOptions *options = gOptions;
	if (options.scroll != scroll || options.superview != scroll.contentView) {
		[options removeFromSuperview];
		options = [ArcModMaxOptions new];
		options.scroll = scroll;
		options.arcHeight = NSHeight(scroll.documentView.frame);
		static dispatch_once_t once;
		dispatch_once(&once, ^{
			Class document = object_getClass(scroll.documentView);
			Method method = class_getInstanceMethod(document, @selector(setFrameSize:));
			if (![document isSubclassOfClass:NSView.class] || !method) {
				ArcModLogLine(@"max pane", @"the document's size method isn't available; the size hook is off");
				return;
			}
			gOriginalSetSize = (void (*)(NSView *, SEL, NSSize))method_getImplementation(method);
			if (!class_addMethod(document, @selector(setFrameSize:), (IMP)SetSize, method_getTypeEncoding(method))) method_setImplementation(method, (IMP)SetSize);
		});
		gOptions = options;
		[scroll.contentView addSubview:options];
		NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
		scroll.documentView.postsFrameChangedNotifications = scroll.postsFrameChangedNotifications = YES;
		[center addObserver:options selector:@selector(place) name:NSViewFrameDidChangeNotification object:scroll.documentView];
		[center addObserver:options selector:@selector(place) name:NSViewFrameDidChangeNotification object:scroll];
		scroll.contentView.postsBoundsChangedNotifications = YES;
		[center addObserver:options selector:@selector(placeInstantOpenButton) name:NSViewBoundsDidChangeNotification object:scroll.contentView];
	}
	[options build];
}
