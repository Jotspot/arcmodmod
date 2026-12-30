#import "NamePage.h"

static NSBundle *AuthBundle(void) { return [NSBundle bundleWithURL:[NSBundle.mainBundle URLForResource:@"ARC_AuthFeature" withExtension:@"bundle"]]; }
static NSColor *Tint(NSString *name, NSColor *otherwise) { return [NSColor colorNamed:name bundle:AuthBundle()] ?: otherwise; }

// The box around the field, and the button: both the size of Arc's own on that screen.
@interface ArcModNameBox : NSView
@end
@implementation ArcModNameBox
- (void)drawRect:(__unused NSRect)dirty {
	NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:9 yRadius:9];
	[Tint(@"TextFieldBackground", [NSColor colorWithWhite:1 alpha:0.05]) setFill];
	[shape fill];
	[Tint(@"TextFieldFocusedBorder", NSColor.controlAccentColor) setStroke];
	shape.lineWidth = 2;
	[shape stroke];
}
@end
@interface ArcModNameButton : NSButton
@end
@implementation ArcModNameButton
- (NSSize)intrinsicContentSize { return NSMakeSize(232, 40); }
- (void)drawRect:(__unused NSRect)dirty {
	CGFloat strength = !self.enabled ? 0.45 : self.highlighted ? 0.75 : 1;
	[[Tint(@"ButtonBackground", NSColor.controlAccentColor) colorWithAlphaComponent:strength] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] fill];
	NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:self.enabled ? 1 : 0.5]};
	NSSize words = [self.title sizeWithAttributes:style];
	[self.title drawAtPoint:NSMakePoint((NSWidth(self.bounds) - words.width) / 2, (NSHeight(self.bounds) - words.height) / 2) withAttributes:style];
}
- (void)drawFocusRingMask { [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] fill]; }
- (NSRect)focusRingMaskBounds { return self.bounds; }
@end

@interface ArcModNamePage () <NSTextFieldDelegate>
@property (nonatomic, copy) void (^done)(NSString *);
@property (nonatomic, strong) NSTextField *field;
@property (nonatomic, strong) NSButton *next;
@end
@implementation ArcModNamePage
- (instancetype)initWithName:(NSString *)name done:(void (^)(NSString *))done {
	self = [super initWithFrame:NSZeroRect];
	self.done = done;
	self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]; // like the rest of the welcome
	self.translatesAutoresizingMaskIntoConstraints = NO;

	NSImage *picture = [[AuthBundle() imageForResource:@"WelcomeLogo"] copy];
	picture.template = YES;
	NSImageView *logo = [NSImageView imageViewWithImage:picture ?: [NSImage new]];
	logo.contentTintColor = Tint(@"Logo", NSColor.controlAccentColor);
	logo.imageScaling = NSImageScaleProportionallyUpOrDown;
	[logo.widthAnchor constraintEqualToConstant:38].active = YES;
	[logo.heightAnchor constraintEqualToConstant:32].active = YES;

	NSTextField *title = [NSTextField labelWithString:@"What\u2019s your name?"];
	title.font = [NSFont fontWithName:@"MarlinSoftSQ-Bold" size:26] ?: [NSFont systemFontOfSize:26 weight:NSFontWeightBold];
	title.textColor = NSColor.whiteColor;
	NSTextField *words = [NSTextField wrappingLabelWithString:@"It goes on your Arc Card. There\u2019s no account, and it stays on this Mac."];
	words.font = [NSFont systemFontOfSize:14];
	words.textColor = NSColor.whiteColor;
	words.alignment = NSTextAlignmentCenter;
	words.selectable = NO;
	[words.widthAnchor constraintEqualToConstant:340].active = YES;

	NSTextField *field = [NSTextField textFieldWithString:name ?: @""];
	field.placeholderAttributedString = [[NSAttributedString alloc] initWithString:@"Name" attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:16], NSForegroundColorAttributeName: [NSColor colorWithWhite:1 alpha:0.5]}];
	field.font = [NSFont systemFontOfSize:16];
	field.textColor = NSColor.whiteColor;
	field.bordered = field.bezeled = field.drawsBackground = NO;
	field.focusRingType = NSFocusRingTypeNone;
	field.usesSingleLineMode = YES;
	field.cell.scrollable = YES;
	field.accessibilityLabel = @"Name";
	field.delegate = self;
	field.target = self;
	field.action = @selector(next:);
	field.translatesAutoresizingMaskIntoConstraints = NO;
	self.field = field;
	ArcModNameBox *box = [ArcModNameBox new];
	[box addSubview:field];
	[NSLayoutConstraint activateConstraints:@[[box.widthAnchor constraintEqualToConstant:368], [box.heightAnchor constraintEqualToConstant:60], [field.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:14],
		[field.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-14], [field.centerYAnchor constraintEqualToAnchor:box.centerYAnchor]]];

	ArcModNameButton *next = [ArcModNameButton new];
	next.title = @"Next";
	next.bordered = NO;
	next.target = self;
	next.action = @selector(next:);
	self.next = next;
	// Tab stays here, and never gets to the form underneath.
	field.nextKeyView = next;
	next.nextKeyView = field;

	NSStackView *all = [NSStackView stackViewWithViews:@[logo, title, words, box, next]];
	all.orientation = NSUserInterfaceLayoutOrientationVertical;
	all.spacing = 14;
	[all setCustomSpacing:22 afterView:logo];
	[all setCustomSpacing:28 afterView:words];
	[all setCustomSpacing:20 afterView:box];
	all.translatesAutoresizingMaskIntoConstraints = NO;
	[self addSubview:all];
	[NSLayoutConstraint activateConstraints:@[[all.centerXAnchor constraintEqualToAnchor:self.centerXAnchor], [all.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]]];
	[self check];
	return self;
}
- (NSString *)typedName { return [self.field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
- (void)check { self.next.enabled = self.typedName.length > 0; }
- (void)controlTextDidChange:(__unused NSNotification *)note { [self check]; }
- (void)keepFocus {
	id first = self.window.firstResponder;
	if ([first isKindOfClass:NSView.class] && [first isDescendantOf:self]) return;
	[self.window makeFirstResponder:self.field];
}
- (void)mouseDown:(__unused NSEvent *)event {} // not for the form underneath
- (void)next:(__unused id)sender {
	NSString *name = self.typedName;
	void (^done)(NSString *) = self.done;
	if (!name.length || !done) return;
	self.done = nil;
	done(name);
}
- (void)drawRect:(__unused NSRect)dirty {
	[Tint(@"SplitViewLeftBackground", [NSColor colorWithSRGBRed:30 / 255.0 green:30 / 255.0 blue:30 / 255.0 alpha:1]) setFill];
	NSRectFill(self.bounds);
}
@end
