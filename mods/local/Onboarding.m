#import "Onboarding.h"
#import "BrowserImport.h"
#import "Log.h"
#import "MemberCard.h"
#import "NamePage.h"
#import "TidyTabs.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// Arc's own onboarding: the intro (AuthFeature.WelcomeScreen) and the setup steps (AuthFeature.Setup), in its own window. Arc never
// opens it by itself here (`localOnboarding` in tools/patch-local-mode.ts), because signing up comes between the two. This opens the
// window through Arc's manager and, when the intro is over, sends the action that starts the setup in place of the sign-up page. The
// last button does nothing without a session, so `localFinishOnboarding` lets it go on, and it calls ArcModOnboardingFinished. No
// session, user or token is made anywhere. Arc adds the chosen favorites and color while signing in, so here its windows' own actions do that.
//
// ArcMod adds three things on top: "Skip", which ends it all, a page for the user's name where Arc has its sign-up form (NamePage.m), and
// importing from Arc and the browsers Arc's list doesn't have.
// How it was found: notes/onboarding.md.

typedef const void *Metadata;
#define SWIFT __attribute__((swiftcall))
#define SELF __attribute__((swift_context))
#define RESULT __attribute__((swift_indirect_result))
typedef Metadata (*MetadataOf)(NSUInteger request);
typedef void (*VisibleChanged)(SELF void *manager) SWIFT;
typedef void *(*Send)(void *action, void *origin, SELF void *store) SWIFT;
typedef void (*ValueOf)(RESULT void *value, SELF const void *self) SWIFT;
typedef struct { uint64_t words[2]; } SwiftString; // also Arc's identifiers
typedef SwiftString (*StringOf)(void *string) SWIFT;
typedef void (*URLOf)(RESULT void *url, void *nsurl) SWIFT;
typedef struct { void *box; void *value; } Box;
typedef Box (*NewBox)(Metadata type) SWIFT;
typedef SwiftString DataValue; // also two words
typedef DataValue (*DataOf)(void *nsdata) SWIFT;
typedef void *(*NewDecoder)(SELF Metadata type) SWIFT;
typedef void (*Decode)(RESULT void *value, Metadata type, DataValue data, Metadata same, const void *decodable, SELF void *decoder, __attribute__((swift_error_result)) void **error) SWIFT;
typedef void *(*ObjectOfString)(SwiftString string) SWIFT;
typedef void *(*ObjectOfURL)(SELF const void *url) SWIFT;

// Arc 1.168.0 (88413). All are checked against their first instructions before any is called.
enum { kVisibleChanged, kSend, kAuthAction, kAuthState, kWizardAction, kStage, kSetupState, kAppAction, kPickedTheme, kImportState, kImportProfile, kBookmark, kCodeCount };
static const struct { uint64_t address; uint32_t start[4]; } kCode[kCodeCount] = {
	{0x10186b8a0, {0xa9bc5ff8, 0xa90157f6, 0xa9024ff4, 0xa9037bfd}}, // UnboxingManager.unboxingWindowVisible's didSet
	{0x100883e48, {0xa9ba6ffc, 0xa90167fa, 0xa9025ff8, 0xa90357f6}}, // Store.send(_:originatingFrom:)
	{0x1017b4d18, {0xb0016da1, 0x9121a021, 0xd0012862, 0x913f9042}}, // AuthFeature.Action
	{0x1017b4894, {0xb0016da1, 0x91242021, 0xf0012862, 0x91003042}}, // AuthFeature.State
	{0x1017cf5a8, {0xd0016cc1, 0x913c6021, 0x900127a2, 0x91059042}}, // AuthWizard.Action
	{0x1017d0268, {0xb0016cc1, 0x9139c021, 0xf0012782, 0x9104f042}}, // AuthWizard.State.Stage
	{0x1017ed618, {0xaa0003e8, 0xb0016be9, 0xf942e120, 0xb4000060}}, // Setup.State
	{0x102db6b6c, {0xf000c221, 0x910dc021, 0x90007a62, 0x9123d042}}, // SharedAppFeature.AppAction
	{0x1017ee574, {0xd107c3ff, 0xa91c6ffc, 0xa91d4ff4, 0xa91e7bfd}}, // Setup.State's window theme
	{0x10169cd4c, {0x90015e80, 0x910a4000, 0xd2800001, 0xd65f03c0}}, // ImportFeature.State
	{0x1016b8ab8, {0x90015da0, 0x913b6000, 0xd2800001, 0xd65f03c0}}, // ImportProfile.State
	{0x1016a7ba4, {0xaa0003e8, 0xf00175c9, 0xf9407520, 0xb4000060}}, // Bookmark
};
// Swift numbers an enum's cases with a payload first, then the ones without, both in the order they're declared.
enum { kActionWizard = 4, kActionReset = 14, kWizardStartSetup = 4, kWizardAppear = 10, kStageWelcome = 0, kStageSetup = 4, kSetupNewUser = 1 };
enum { kStepImportSource = 0, kStepArcMax = 8, kStepFinished = 10 };
// Fields of UnboxingManager and Store, and where a struct's metadata keeps the offsets of its fields.
enum { kManagerStore = 0x10, kManagerVisible = 0x40, kStoreState = 0x68, kFieldOffsets = 0x10 };

static void (*release)(void *);
static ValueOf valueOf;
static StringOf stringOf;
static URLOf urlOf;
static NewBox newBox;
static Metadata (*typeByName)(const char *name, size_t length, const void *context, const void *arguments);

static void *Code(int which) {
	static const uint8_t *app;
	if (!app) app = dlsym(RTLD_MAIN_ONLY, "_mh_execute_header");
	return (void *)(app + (kCode[which].address - 0x100000000));
}

static uint8_t *Field(id object, const char *name) {
	Ivar field = class_getInstanceVariable([object class], name);
	return field ? *(uint8_t **)((uint8_t *)(__bridge void *)object + ivar_getOffset(field)) : NULL;
}
static uint8_t *Manager(void) { return Field(NSApp.delegate, "unboxingManager"); }

BOOL ArcModOnboardingAvailable(void) {
	static BOOL available;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] isEqual:@"88413"]) return;
		for (int i = 0; i < kCodeCount; ++i) if (memcmp(Code(i), kCode[i].start, sizeof(kCode[i].start))) return;
		release = dlsym(RTLD_DEFAULT, "swift_release");
		valueOf = (ValueOf)dlsym(RTLD_DEFAULT, "$s7Combine19CurrentValueSubjectC5valuexvg");
		stringOf = (StringOf)dlsym(RTLD_DEFAULT, "$sSS10FoundationE36_unconditionallyBridgeFromObjectiveCySSSo8NSStringCSgFZ");
		urlOf = (URLOf)dlsym(RTLD_DEFAULT, "$s10Foundation3URLV36_unconditionallyBridgeFromObjectiveCyACSo5NSURLCSgFZ");
		typeByName = (Metadata (*)(const char *, size_t, const void *, const void *))dlsym(RTLD_DEFAULT, "swift_getTypeByMangledNameInContext");
		newBox = (NewBox)dlsym(RTLD_DEFAULT, "swift_allocBox");
		available = release && valueOf && stringOf && urlOf && typeByName && newBox;
		if (!available) ArcModLogLine(@"welcome", @"Arc's onboarding isn't the expected one; it stays closed");
	});
	return available;
}

#pragma mark - Arc's store

static Metadata Type(int which) { return ((MetadataOf)Code(which))(0); }
// A type's value witness table: how big a value is, and how to copy or destroy one.
static const void *const *Witnesses(Metadata type) { return ((const void *const *const *)type)[-1]; }
static size_t SizeOf(Metadata type) { return (size_t)Witnesses(type)[8]; }
// An enum's own functions for its case. Some keep it after the payload and some in its unused bits; only the type knows.
static int CaseOf(const void *value, Metadata type) { return (int)((unsigned (*)(const void *, Metadata))Witnesses(type)[11])(value, type); }
static void SetCase(void *value, int which, Metadata type) { ((void (*)(void *, unsigned, Metadata))Witnesses(type)[13])(value, (unsigned)which, type); }
static size_t Offset(Metadata type, int field) { return (size_t)((const int32_t *)((const uint8_t *)type + kFieldOffsets))[field]; }

// `types` go from the inside out, each with the case that holds the one before it. `payload` is only read.
static void SendAction(void *store, const void *payload, size_t length, const int (*types)[2], int count) {
	Metadata outer = Type(count ? types[count - 1][0] : kAppAction);
	void *action = calloc(1, SizeOf(outer) + 16), *origin = calloc(1, SizeOf(outer) + 16);
	if (length) memcpy(action, payload, length);
	for (int i = 0; i < count; ++i) SetCase(action, types[i][1], Type(types[i][0]));
	((void (*)(void *, unsigned, unsigned, Metadata))Witnesses(outer)[7])(origin, 1, 1, outer); // no action caused this one
	release(((Send)Code(kSend))(action, origin, store));
	free(origin);
	free(action);
}

// Arc's own names for its types' fields and cases give the types inside them, so what follows needs no more addresses.
// `boxed` says that the case holds a reference to its value.
static Metadata Find(Metadata type, const char *name, int *which, BOOL *boxed) {
	BOOL object = *(const uintptr_t *)type > 0x7ff; // a class starts with a pointer, where the others have a small number
	const uint8_t *about = ((const uint8_t *const *)type)[object ? 8 : 1], *fields = about + 16 + *(const int32_t *)(about + 16);
	int count = *(const int32_t *)(fields + 12), withPayload = 0, without = 0;
	for (int pass = 0; pass < 2; ++pass) for (int i = 0; i < count; ++i) {
		const int32_t *field = (const int32_t *)(fields + 16 + i * 12);
		if (!pass) { withPayload += field[1] != 0; continue; }
		if (strcmp((const char *)(field + 2) + field[2], name)) { without += !field[1]; continue; }
		int before = 0;
		for (int j = 0; j < i; ++j) before += ((const int32_t *)(fields + 16 + j * 12))[1] != 0;
		if (which) *which = field[1] ? before : withPayload + without;
		if (boxed) *boxed = field[0] & 1;
		if (!field[1]) return NULL;
		const char *mangled = (const char *)(field + 1) + field[1];
		size_t length = 0;
		while (mangled[length]) length += mangled[length] < 0x18 ? 5 : mangled[length] < 0x20 ? 9 : 1; // references to other types
		return typeByName(mangled, length, about, NULL);
	}
	return NULL;
}
static Metadata Inside(Metadata type, const char *name) { return Find(type, name, NULL, NULL); }
static BOOL IsTuple(Metadata type) { return *(const uintptr_t *)type == 0x301; }
static Metadata Element(Metadata tuple, int i) { return ((const Metadata *)tuple)[3 + 2 * i]; }
static size_t ElementOffset(Metadata tuple, int i) { return ((const size_t *)tuple)[4 + 2 * i]; }
static uint8_t *New(Metadata type) { return calloc(1, SizeOf(type) + 16); }
// Puts a value into a case of `type`. Takes over the value and its memory.
static uint8_t *Wrap(Metadata type, const char *name, uint8_t *value) {
	int which = -1;
	BOOL boxed = NO;
	Metadata inside = Find(type, name, &which, &boxed);
	uint8_t *whole = New(type);
	if (boxed) {
		Box box = newBox(inside);
		memcpy(box.value, value, SizeOf(inside));
		*(void **)(void *)whole = box.box;
	} else memcpy(whole, value, SizeOf(inside));
	SetCase(whole, which, type);
	free(value);
	return whole;
}
static void PutString(uint8_t *at, NSString *string) { *(SwiftString *)(void *)at = stringOf((__bridge void *)string); }

static void *AuthStore(void) { return *(void **)(Manager() + kManagerStore); }

// Arc's current page: the stage and, in the setup, its state. The state is only valid inside the block.
static void ReadState(void (^with)(int stage, const uint8_t *setup)) {
	Metadata type = Type(kAuthState);
	uint8_t *state = calloc(1, SizeOf(type) + 16);
	valueOf(state, *(void **)((uint8_t *)AuthStore() + kStoreState));
	const uint8_t *wizard = state + Offset(type, 2); // session, setupMode, wizard; the stage is the wizard's first field
	int stage = CaseOf(wizard, Type(kStage));
	with(stage, stage == kStageSetup ? wizard : NULL);
	((void (*)(void *, Metadata))Witnesses(type)[1])(state, type);
	free(state);
}

// What a Swift array of one-byte cases holds.
static NSData *Cases(const void *array) { return [NSData dataWithBytes:(const uint8_t *)array + 0x20 length:*(const uint64_t *)((const uint8_t *)array + 0x10)]; }
static int Step(const uint8_t *setup) { // allSteps[stepIndex]
	Metadata type = Type(kSetupState);
	NSData *steps = Cases(*(void *const *)(setup + Offset(type, 0)));
	int64_t index = *(const int64_t *)(setup + Offset(type, 12));
	return index >= 0 && index < (int64_t)steps.length ? ((const uint8_t *)steps.bytes)[index] : -1;
}
static void *const *Favorites(const uint8_t *setup) { return (void *const *)(setup + Offset(Type(kSetupState), 6)); } // an OrderedSet: its table, its array

#pragma mark - ArcMod's part of the window

// A pill, white for the main choice of a page and clear for the others.
@interface ArcModPill : NSButton
@property (nonatomic) BOOL strong;
@property (nonatomic, copy) NSString *detail; // a second line, which makes it as large as Arc's own buttons and more
@end
@implementation ArcModPill
+ (instancetype)pill:(NSString *)title strong:(BOOL)strong target:(id)target action:(SEL)action {
	ArcModPill *pill = [self new];
	pill.title = title;
	pill.strong = strong;
	pill.target = target;
	pill.action = action;
	pill.bordered = NO;
	pill.font = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
	pill.translatesAutoresizingMaskIntoConstraints = NO;
	return pill;
}
- (NSDictionary *)style {
	return @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: self.strong ? [NSColor colorWithSRGBRed:0.08 green:0.09 blue:0.45 alpha:1] : NSColor.whiteColor};
}
- (NSSize)intrinsicContentSize {
	if (self.detail) return NSMakeSize(257, 64);
	CGFloat picture = self.image ? 26 : 0;
	return NSMakeSize(ceil([self.title sizeWithAttributes:self.style].width) + picture + 36, 38);
}
- (void)drawRect:(__unused NSRect)dirty {
	CGFloat fade = (self.enabled ? 1 : 0.4) * (self.highlighted ? 0.7 : 1), radius = self.detail ? 12 : NSHeight(self.bounds) / 2;
	[NSGraphicsContext saveGraphicsState];
	CGContextSetAlpha(NSGraphicsContext.currentContext.CGContext, fade);
	CGContextBeginTransparencyLayer(NSGraphicsContext.currentContext.CGContext, NULL);
	[[NSColor colorWithWhite:1 alpha:self.strong ? 1 : 0.16] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:radius yRadius:radius] fill];
	if (self.detail) {
		CGFloat left = self.image ? 58 : 16;
		if (self.image) [self.image drawInRect:NSMakeRect(12, NSMidY(self.bounds) - 19, 38, 38) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
		NSMutableDictionary *small = [self.style mutableCopy];
		small[NSFontAttributeName] = [NSFont systemFontOfSize:11.5];
		[self.title drawAtPoint:NSMakePoint(left, NSMidY(self.bounds) - 18) withAttributes:self.style];
		[self.detail drawAtPoint:NSMakePoint(left, NSMidY(self.bounds) + 2) withAttributes:small];
		CGContextEndTransparencyLayer(NSGraphicsContext.currentContext.CGContext);
		return [NSGraphicsContext restoreGraphicsState];
	}
	NSSize words = [self.title sizeWithAttributes:self.style];
	CGFloat picture = self.image ? 26 : 0, x = (NSWidth(self.bounds) - words.width - picture) / 2;
	if (self.image) [self.image drawInRect:NSMakeRect(x, NSMidY(self.bounds) - 10, 20, 20) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
	[self.title drawAtPoint:NSMakePoint(x + picture, NSMidY(self.bounds) - words.height / 2) withAttributes:self.style];
	CGContextEndTransparencyLayer(NSGraphicsContext.currentContext.CGContext);
	[NSGraphicsContext restoreGraphicsState];
}
- (void)drawFocusRingMask { [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:self.detail ? 12 : 19 yRadius:self.detail ? 12 : 19] fill]; }
- (NSRect)focusRingMaskBounds { return self.bounds; }
@end

// Lies over Arc's pages; only its buttons take clicks.
static NSString *gImportLater; // the browser whose import window opens when the welcome is over
static void EndWelcome(void);
static void PassImportPage(void);
@interface ArcModOnboardingExtras : NSView
@property (nonatomic, strong) NSView *skip, *imports, *arc, *aboutMax;
@property (nonatomic, strong) NSTextField *note;
@property (nonatomic, copy) NSArray<ArcModPill *> *browsers;
@property (nonatomic, strong) NSLayoutConstraint *skipTop;
@end
@implementation ArcModOnboardingExtras
- (NSView *)hitTest:(NSPoint)point {
	NSView *view = [super hitTest:point];
	return [view isKindOfClass:NSButton.class] ? view : nil;
}
- (void)skip:(__unused id)sender {
	ArcModLogLine(@"welcome", @"skipped");
	EndWelcome();
}
// Arc's import brings everything the setup asks about, so it takes the setup's place. The welcome stays open behind the import window: "Not
// Now" there leads back to it, and the import itself quits ArcMod.
- (void)importArc:(__unused id)sender { ArcModOpenImportWindow(@"arc"); }
// The others bring tabs and bookmarks only, and ArcMod has to quit for them. So the setup goes on, and they come after it.
- (void)import:(ArcModPill *)sender {
	gImportLater = [gImportLater isEqual:sender.identifier] ? nil : sender.identifier;
	[self showChoice];
	if (gImportLater) PassImportPage();
}
- (void)showChoice {
	NSString *chosen = nil;
	for (ArcModPill *each in self.browsers) {
		each.strong = [each.identifier isEqual:gImportLater];
		each.needsDisplay = YES;
		if (each.strong) chosen = each.title;
	}
	self.note.stringValue = chosen ? [NSString stringWithFormat:@"%@\u2019s import opens when you\u2019re done here.", chosen] : @"Import from these at the end, after the rest of the setup.";
}
- (instancetype)initWithFrame:(NSRect)frame importsAllowed:(BOOL)allowed {
	self = [super initWithFrame:frame];
	self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	ArcModPill *skip = [ArcModPill pill:@"Skip" strong:NO target:self action:@selector(skip:)];
	skip.toolTip = @"Skip the whole welcome. It\u2019s in Settings \u2192 ArcMod if you want it later.";
	skip.hidden = YES;
	self.skip = skip;
	self.skipTop = [skip.topAnchor constraintEqualToAnchor:self.topAnchor constant:16];
	[self addSubview:skip];

	// Lies over Arc's own words about its AI partners, on the card, whose size and color don't change.
	NSTextField *words = [NSTextField wrappingLabelWithString:@"In ArcMod, the AI agents on this Mac answer. They get the page or tab titles you use it on. Pick them in Settings \u2192 Max."];
	words.font = [NSFont systemFontOfSize:11];
	words.textColor = [NSColor colorWithWhite:1 alpha:0.8];
	words.selectable = NO;
	words.translatesAutoresizingMaskIntoConstraints = NO;
	NSView *about = [NSView new];
	about.wantsLayer = YES;
	about.layer.backgroundColor = [NSColor colorWithSRGBRed:30 / 255.0 green:30 / 255.0 blue:30 / 255.0 alpha:1].CGColor;
	about.translatesAutoresizingMaskIntoConstraints = NO;
	about.hidden = YES;
	[about addSubview:words];
	[self addSubview:about];
	self.aboutMax = about;
	[NSLayoutConstraint activateConstraints:@[[about.leadingAnchor constraintEqualToAnchor:self.centerXAnchor constant:-436], [about.widthAnchor constraintEqualToConstant:268],
		[about.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:74], [about.heightAnchor constraintEqualToConstant:64],
		[words.leadingAnchor constraintEqualToAnchor:about.leadingAnchor constant:2], [words.trailingAnchor constraintEqualToAnchor:about.trailingAnchor constant:-4], [words.bottomAnchor constraintEqualToAnchor:about.bottomAnchor constant:-10]]];

	if (allowed && ArcModArcHasData()) {
		// On the card, above Arc's Next.
		ArcModPill *arc = [ArcModPill pill:@"Import from Arc" strong:YES target:self action:@selector(importArc:)];
		arc.font = [NSFont systemFontOfSize:16 weight:NSFontWeightBold];
		arc.detail = @"Brings everything. No setup.";
		NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"company.thebrowser.Browser"];
		if (app) arc.image = [NSWorkspace.sharedWorkspace iconForFile:app.path];
		arc.accessibilityLabel = @"Import from Arc. Brings everything, without the setup.";
		arc.hidden = YES;
		[self addSubview:arc];
		self.arc = arc;
		[NSLayoutConstraint activateConstraints:@[[arc.leadingAnchor constraintEqualToAnchor:self.centerXAnchor constant:-433.5], [arc.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:64]]];
	}
	NSMutableArray<ArcModPill *> *pills = [NSMutableArray new];
	for (ArcModImportSource *browser in ArcModOtherBrowsers()) {
		ArcModPill *pill = [ArcModPill pill:browser.name strong:NO target:self action:@selector(import:)];
		pill.identifier = browser.identifier;
		[pills addObject:pill];
	}
	NSTextField *note = [NSTextField labelWithString:@""];
	self.note = note;
	self.browsers = pills;
	[self showChoice];
	note.font = [NSFont systemFontOfSize:12];
	note.textColor = [NSColor colorWithWhite:1 alpha:0.75];
	NSStackView *row = [NSStackView stackViewWithViews:pills];
	row.spacing = 10;
	NSStackView *imports = [NSStackView stackViewWithViews:@[row, note]];
	imports.orientation = NSUserInterfaceLayoutOrientationVertical;
	imports.spacing = 6;
	imports.translatesAutoresizingMaskIntoConstraints = NO;
	imports.hidden = YES;
	self.imports = pills.count ? imports : nil;
	if (pills.count) [self addSubview:imports];
	[NSLayoutConstraint activateConstraints:@[self.skipTop, [skip.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-18]]];
	if (pills.count) [NSLayoutConstraint activateConstraints:@[[imports.centerXAnchor constraintEqualToAnchor:self.centerXAnchor], [imports.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12]]];
	return self;
}
@end

// The last page greets the account's user, and there is none.
static void AddName(NSView *view) {
	if ([view isKindOfClass:NSTextField.class] && [[((NSTextField *)view).stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqualToString:@"Welcome to Arc,"]) {
		NSTextField *field = (NSTextField *)view;
		NSMutableAttributedString *text = [field.attributedStringValue mutableCopy];
		[text.mutableString setString:[NSString stringWithFormat:@"Welcome to Arc, %@", [ArcModMemberName() componentsSeparatedByString:@" "].firstObject ?: @""]];
		field.attributedStringValue = text;
	}
	for (NSView *inside in view.subviews) AddName(inside);
}

#pragma mark - The window's size

// Arc's window is 1280 x 800, which goes under the Dock on a small screen. On a screen no larger than that, each of its views takes the
// screen's size less 72 instead. These are the calls that ask for the screen's size to work out a height (the width is worked out apart from
// it): told of a 1280 x 792 screen, all of them settle on 720. The full-screen part of the animation asks elsewhere, and gets the real size.
static const uint64_t kSizeCalls[] = {0x10181b060, 0x10181b070, 0x10181ea70, 0x10181ea80, 0x10181ebf0, 0x10181ec00, 0x101827304, 0x101827314, 0x10186742c, 0x10186743c, 0x10186a588, 0x10186a598};
enum { kSizeCallCount = sizeof(kSizeCalls) / sizeof(*kSizeCalls), kFrameStub = 0x35bc3a0 }; // Arc's stub for `frame`
static const NSSize kSmallScreen = {1280, 792};
static NSRect (*gScreenFrame)(NSScreen *, SEL);

static NSRect ScreenFrame(NSScreen *screen, SEL command) {
	NSRect frame = gScreenFrame(screen, command);
	static const uint8_t *app;
	if (!app) app = dlsym(RTLD_MAIN_ONLY, "_mh_execute_header");
	uint64_t from = (uint64_t)((const uint8_t *)__builtin_return_address(0) - app) + 0x100000000 - 4;
	if (from < kSizeCalls[0] || from > kSizeCalls[kSizeCallCount - 1] || NSWidth(frame) < kSmallScreen.width || NSHeight(frame) < kSmallScreen.height) return frame;
	for (int i = 0; i < kSizeCallCount; ++i) if (from == kSizeCalls[i]) frame.size = kSmallScreen;
	return frame;
}
static void MakeShorter(void) {
	if (gScreenFrame) return;
	const uint8_t *app = dlsym(RTLD_MAIN_ONLY, "_mh_execute_header");
	for (int i = 0; i < kSizeCallCount; ++i) {
		int64_t at = (int64_t)(kSizeCalls[i] - 0x100000000);
		uint32_t call = 0x94000000 | ((uint32_t)((kFrameStub - at) / 4) & 0x3ffffff);
		if (memcmp(app + at, &call, 4)) return ArcModLogLine(@"welcome", @"the window keeps Arc's height");
	}
	Method method = class_getInstanceMethod(NSScreen.class, @selector(frame));
	gScreenFrame = (NSRect (*)(NSScreen *, SEL))method_getImplementation(method);
	method_setImplementation(method, (IMP)ScreenFrame);
}

#pragma mark - Opening and closing

static BOOL gOpen, gSetupSent, gAsked, gImportsAllowed;
static NSMutableArray<NSWindow *> *gHidden;
static NSTimer *gWatch;
static NSData *gFirstFavorites;
static __weak NSWindow *gWindow;
static __weak ArcModOnboardingExtras *gExtras;
static __weak ArcModNamePage *gNamePage;

static void SetVisible(BOOL visible) {
	uint8_t *manager = Manager();
	if (!manager || manager[kManagerVisible] == visible) return;
	manager[kManagerVisible] = visible;
	((VisibleChanged)Code(kVisibleChanged))(manager);
}

// The welcome has the app to itself: every other window is put away while it's open, also one that opens meanwhile, and comes back in the
// same order. They're hidden, not closed, so nothing in them is lost. Panels stay: saving the card uses one. So does a full-screen window,
// which has a desktop of its own.
static void HideOthers(void) {
	for (NSWindow *window in NSApp.orderedWindows) {
		if (window == gWindow || !window.visible || window.sheetParent || [window isKindOfClass:NSPanel.class] || !(window.styleMask & NSWindowStyleMaskTitled) || window.styleMask & NSWindowStyleMaskFullScreen) continue;
		if (![gHidden containsObject:window]) [gHidden addObject:window];
		[window orderOut:nil];
	}
}
static void ShowOthers(void) {
	NSWindow *above = gWindow;
	for (NSWindow *window in gHidden) {
		if (above) [window orderWindow:NSWindowBelow relativeTo:above.windowNumber];
		else [window orderFront:nil];
		above = window;
	}
	[gHidden.firstObject makeKeyWindow];
	gHidden = nil;
}

void ArcModCloseOnboarding(void) {
	if (!gOpen) return;
	gOpen = NO;
	[gWatch invalidate];
	gWatch = nil;
	gFirstFavorites = nil;
	// Skipped with a name in the field: it's still the name that was meant.
	if (gNamePage.superview && gNamePage.typedName.length) ArcModSetMemberName(gNamePage.typedName);
	ShowOthers();
	SetVisible(NO);
	ArcModLogLine(@"welcome", @"closed");
}
static void EndWelcome(void) {
	NSString *browser = gImportLater;
	gImportLater = nil;
	ArcModCloseOnboarding();
	if (browser) ArcModOpenImportWindow(browser);
}
// Arc's Next needs one of its own choices on the import page; its "Skip for now", which that page doesn't show, does without.
static void PassImportPage(void) {
	__block BOOL there = NO;
	ReadState(^(__unused int stage, const uint8_t *setup) { there = setup && Step(setup) == kStepImportSource; });
	int inWizard = -1, skip = -1;
	BOOL boxed = NO;
	Metadata action = there ? Find(Type(kWizardAction), "setup", &inWizard, &boxed) : NULL;
	if (!action || boxed) return;
	Find(action, "skipTapped", &skip, NULL);
	if (skip < 0) return;
	uint8_t *value = New(action);
	SetCase(value, skip, action);
	SendAction(AuthStore(), value, SizeOf(action), (const int[][2]){{kWizardAction, inWizard}, {kAuthAction, kActionWizard}}, 2);
	free(value);
}

static void AddExtras(void) {
	for (NSWindow *window in NSApp.windows) {
		if (![NSStringFromClass(window.class) isEqualToString:@"AuthFeature.UnboxingWindow"] || !window.visible) continue;
		gWindow = window;
		ArcModOnboardingExtras *extras = [[ArcModOnboardingExtras alloc] initWithFrame:window.contentView.bounds importsAllowed:gImportsAllowed];
		[window.contentView addSubview:extras positioned:NSWindowAbove relativeTo:nil];
		gExtras = extras;
	}
}

// Arc asks for an account between the intro and the setup. Here that's the user's name for the card, and nothing else.
static void AskName(void) {
	if (!gExtras || gNamePage) return;
	ArcModNamePage *page = [[ArcModNamePage alloc] initWithName:ArcModChosenName() done:^(NSString *name) {
		ArcModSetMemberName(name);
		gSetupSent = YES;
		dispatch_async(dispatch_get_main_queue(), ^{
			uint8_t mode = kSetupNewUser;
			if (gOpen) SendAction(AuthStore(), &mode, 1, (const int[][2]){{kWizardAction, kWizardStartSetup}, {kAuthAction, kActionWizard}}, 2);
		});
	}];
	NSView *all = gExtras.superview;
	[all addSubview:page positioned:NSWindowBelow relativeTo:gExtras];
	[NSLayoutConstraint activateConstraints:@[[page.leadingAnchor constraintEqualToAnchor:all.leadingAnchor], [page.topAnchor constraintEqualToAnchor:all.topAnchor], [page.bottomAnchor constraintEqualToAnchor:all.bottomAnchor], [page.widthAnchor constraintEqualToConstant:632]]];
	gNamePage = page;
}

static void Watch(void) {
	if (!gExtras) AddExtras();
	if (gWindow) HideOthers();
	if (gWindow && !gWindow.visible && !gWindow.miniaturized && !NSApp.hidden) return ArcModCloseOnboarding(); // closed some other way
	// Arc quits when this window is closed, because nobody has signed in. Here it's the same as Skip; so is Command-W, which presses the
	// button. Arc makes new buttons after the intro.
	NSButton *close = [gWindow standardWindowButton:NSWindowCloseButton];
	if (gExtras && close.action != @selector(skip:)) {
		close.target = gExtras;
		close.action = @selector(skip:);
	}
	__block BOOL last = NO;
	ReadState(^(int stage, const uint8_t *setup) {
		int step = setup ? Step(setup) : -1;
		last = step == kStepFinished;
		// On the setup's first page, whichever that is: Arc leaves its import page out when it finds none of the browsers it knows.
		gExtras.imports.hidden = gExtras.arc.hidden = !setup || *(const int64_t *)(setup + Offset(Type(kSetupState), 12)) != 0;
		gExtras.skip.hidden = (step < 0 && !gNamePage) || step == kStepFinished; // the animation is left alone
		gExtras.aboutMax.hidden = step != kStepArcMax;
		if (setup && !gFirstFavorites) gFirstFavorites = Cases(Favorites(setup)[1]);
		if (stage == kStageSetup) {
			gSetupSent = NO;
			[gNamePage removeFromSuperview];
		} else if (stage != kStageWelcome && !gSetupSent) AskName();
	});
	[gNamePage keepFocus];
	gExtras.skipTop.constant = gNamePage ? 2 : 16; // clear of the picture beside the name
	if (last && gWindow) AddName(gWindow.contentView);
}

// The site of each of Arc's TopApp cases, in their order.
static NSString *const kApps[] = {@"https://web.whatsapp.com/", @"https://x.com/", @"https://mail.google.com/", @"https://calendar.google.com/", @"https://calendar.notion.so/",
	@"https://open.spotify.com/", @"https://www.youtube.com/", @"https://www.notion.so/", @"https://app.slack.com/client", @"https://www.figma.com/", @"https://outlook.live.com/"};

// The part of Arc's sidebar file with the spaces and tabs in it.
static NSDictionary *Sidebar(void) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *path = [[support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]] stringByAppendingPathComponent:@"StorableSidebar.json"];
	NSData *data = [NSData dataWithContentsOfFile:path];
	id file = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil, sidebar = [file isKindOfClass:NSDictionary.class] ? file[@"sidebar"] : nil;
	NSArray *containers = [sidebar isKindOfClass:NSDictionary.class] ? sidebar[@"containers"] : nil;
	for (NSDictionary *container in [containers isKindOfClass:NSArray.class] ? containers : @[])
		if ([container isKindOfClass:NSDictionary.class] && [container[@"topAppsContainerIDs"] isKindOfClass:NSArray.class] && [container[@"items"] isKindOfClass:NSArray.class] && [container[@"spaces"] isKindOfClass:NSArray.class]) return container;
	return nil;
}
// Swift writes a dictionary whose keys aren't text as a list: key, value, key, value.
static NSString *ValueFor(id key, NSArray *pairs) {
	if ([pairs isKindOfClass:NSArray.class])
		for (NSUInteger i = 0; i + 1 < pairs.count; i += 2) if ([pairs[i] isEqual:key] && [pairs[i + 1] isKindOfClass:NSString.class]) return pairs[i + 1];
	return nil;
}
// The sites directly in a container, and how many things are in it.
static NSSet<NSString *> *HostsIn(NSString *box, NSDictionary *sidebar, NSInteger *count) {
	NSMutableSet<NSString *> *hosts = [NSMutableSet new];
	for (NSDictionary *item in sidebar[@"items"]) {
		if (![item isKindOfClass:NSDictionary.class] || ![item[@"parentID"] isEqual:box]) continue;
		++*count;
		id url = [item valueForKeyPath:@"data.tab.savedURL"];
		NSString *host = [url isKindOfClass:NSString.class] ? [NSURL URLWithString:url].host : nil;
		if (host) [hosts addObject:host];
	}
	return hosts;
}

// Sends one of a browser window's own actions, as its views do. Takes over `value`.
static void SendToWindow(NSString *window, const char *name, uint8_t *value) {
	Metadata app = Type(kAppAction), windows = Inside(app, "windows"), one = Inside(windows, "window");
	uint8_t *both = New(one), *action = Wrap(Element(one, 1), name, value);
	PutString(both + ElementOffset(one, 0), window);
	memcpy(both + ElementOffset(one, 1), action, SizeOf(Element(one, 1)));
	free(action);
	action = Wrap(app, "windows", Wrap(windows, "window", both));
	SendAction(Field(NSApp.delegate, "store"), action, SizeOf(app), NULL, 0);
	((void (*)(void *, Metadata))Witnesses(app)[1])(action, app);
	free(action);
}
static Metadata WindowAction(void) { return Element(Inside(Inside(Type(kAppAction), "windows"), "window"), 1); }

static uint8_t *Place(Metadata strategy, NSString *parent, NSInteger index) { // .absolute(SidebarLocation(parent:index:))
	uint8_t *place = New(Inside(strategy, "absolute"));
	PutString(place, parent);
	*(NSInteger *)(void *)(place + sizeof(SwiftString)) = index;
	return Wrap(strategy, "absolute", place);
}

// createTab(options:), with an address and a place in the sidebar.
static void AddFavorite(NSString *window, NSString *address, NSString *box, NSInteger index) {
	Metadata options = Inside(WindowAction(), "createTab");
	if (IsTuple(options)) options = Element(options, 0);
	uint8_t *value = New(options);
	static const char *const fields[] = {"type", "webContentFrameIdentifier", "presentationDisposition", "referrerID", "insertionStrategy", "source", "customToastAction", "tabId"};
	for (int i = 0; i < 8; ++i) {
		Metadata optional = Inside(options, fields[i]), inside = ((const Metadata *)optional)[2];
		uint8_t *field = value + Offset(options, i), *made = NULL;
		if (i == 0) { // .url(URL, id: nil, title: nil)
			Metadata parts = Inside(inside, "url");
			uint8_t *all = New(parts);
			urlOf(all, (__bridge void *)[NSURL URLWithString:address]);
			for (int j = 1; j < 3; ++j) SetCase(all + ElementOffset(parts, j), 1, Element(parts, j));
			made = Wrap(inside, "url", all);
		} else if (i == 4) made = Place(inside, box, index);
		if (made) memcpy(field, made, SizeOf(inside));
		SetCase(field, made ? 0 : 1, optional); // some, none
		free(made);
	}
	SendToWindow(window, "createTab", value);
}

#pragma mark - Bookmarks

static NSString *Text(const void *string) {
	static ObjectOfString object;
	if (!object) object = (ObjectOfString)dlsym(RTLD_DEFAULT, "$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF");
	return object ? CFBridgingRelease(object(*(const SwiftString *)string)) : @"";
}
// Calls `with` for each value of an IdentifiedArray: its ID key path, its ID closure (two words), a hash table, the keys and the values.
static void Each(const uint8_t *array, Metadata element, void (^with)(const uint8_t *value)) {
	const uint8_t *values = ((const uint8_t *const *)(const void *)array)[5];
	if (!values) return;
	size_t align = (*(const uint32_t *)&Witnesses(element)[10] & 0xff) + 1, stride = (size_t)Witnesses(element)[9];
	int64_t count = *(const int64_t *)(const void *)(values + 0x10);
	for (int64_t i = 0; i < count; ++i) with(values + ((0x20 + align - 1) & ~(align - 1)) + (size_t)i * stride);
}
// Adds the bookmarks that were ticked, as sidebar items. A ticked folder keeps what's ticked in it; in one that isn't, they move up.
static size_t BookmarkOffset(int field) { return ((const size_t *)Type(kBookmark))[10 + field]; } // it's a class, with its offsets elsewhere
static void AddBookmark(const uint8_t *bookmark, NSString *parent, NSMutableArray *ids, NSMutableArray *items) {
	Metadata type = Type(kBookmark);
	enum { kURL = 3, kTitle = 4, kChildren = 9, kSelected = 10 };
	BOOL selected = bookmark[BookmarkOffset(kSelected)] & 1;
	const uint8_t *children = bookmark + BookmarkOffset(kChildren), *address = bookmark + BookmarkOffset(kURL);
	NSString *title = Text(bookmark + BookmarkOffset(kTitle)), *identifier = NSUUID.UUID.UUIDString;
	NSNumber *now = @(NSDate.date.timeIntervalSinceReferenceDate);
	if (CaseOf(children, Inside(type, "children")) == 0) {
		NSMutableArray *inside = selected ? [NSMutableArray new] : ids;
		NSUInteger at = items.count;
		Each(children, type, ^(const uint8_t *child) { AddBookmark(*(const uint8_t *const *)(const void *)child, selected ? identifier : parent, inside, items); });
		if (!selected || !inside.count) return;
		[ids addObject:identifier];
		[items insertObject:@{@"id": identifier, @"parentID": parent, @"title": title, @"childrenIds": @[], @"createdAt": now, @"isUnread": @NO, @"data": @{@"list": @{}}} atIndex:at];
	} else if (selected && CaseOf(address, Inside(type, "url")) == 0) {
		static ObjectOfURL object;
		if (!object) object = (ObjectOfURL)dlsym(RTLD_DEFAULT, "$s10Foundation3URLV19_bridgeToObjectiveCSo5NSURLCyF");
		NSString *url = object ? ((NSURL *)CFBridgingRelease(object(address))).absoluteString : nil;
		if (!url.length) return;
		[ids addObject:identifier];
		[items addObject:@{@"id": identifier, @"parentID": parent, @"title": NSNull.null, @"childrenIds": @[], @"createdAt": now, @"isUnread": @NO,
			@"data": @{@"tab": @{@"savedURL": url, @"savedTitle": title, @"savedMuteStatus": @"allowAudio", @"timeLastActiveAt": now}}}];
	}
}
static NSArray *PickedBookmarks(const uint8_t *setup, NSString *parent) {
	NSMutableArray *items = [NSMutableArray new];
	Metadata import = Type(kImportState), profile = Type(kImportProfile);
	Each(setup + Offset(Type(kSetupState), 3) + Offset(import, 1), profile, ^(const uint8_t *state) {
		const uint8_t *root = *(const uint8_t *const *)(const void *)(state + Offset(profile, 10)); // Bookmarks' first field
		if (!root) return;
		// The root isn't a folder of the user's.
		Metadata type = Type(kBookmark);
		const uint8_t *children = root + BookmarkOffset(9);
		if (CaseOf(children, Inside(type, "children")) == 0)
			Each(children, type, ^(const uint8_t *child) { AddBookmark(*(const uint8_t *const *)(const void *)child, parent, [NSMutableArray new], items); });
	});
	return items;
}
// Lets Arc's own code read the items from JSON, as it does its sidebar file, and puts them in at once.
static BOOL InsertItems(NSString *window, NSArray *items, NSString *parent, NSInteger index) {
	static const char *const action = "_forTest_insertSidebarItems";
	const void *(*conforms)(Metadata, const void *) = dlsym(RTLD_DEFAULT, "swift_conformsToProtocol");
	const void *decodable = dlsym(RTLD_DEFAULT, "$sSeMp");
	DataOf dataOf = (DataOf)dlsym(RTLD_DEFAULT, "$s10Foundation4DataV36_unconditionallyBridgeFromObjectiveCyACSo6NSDataCSgFZ");
	MetadataOf decoderType = (MetadataOf)dlsym(RTLD_DEFAULT, "$s10Foundation11JSONDecoderCMa");
	NewDecoder newDecoder = (NewDecoder)dlsym(RTLD_DEFAULT, "$s10Foundation11JSONDecoderCACycfC");
	Decode decode = (Decode)dlsym(RTLD_DEFAULT, "$s10Foundation11JSONDecoderC6decode_4fromxxm_AA4DataVtKSeRzlFTj");
	Metadata both = Inside(WindowAction(), action);
	NSData *json = [NSJSONSerialization dataWithJSONObject:items options:0 error:nil];
	if (!json || !both || !conforms || !decodable || !dataOf || !decoderType || !newDecoder || !decode) return NO;
	Metadata list = Element(both, 0), strategy = Element(both, 1);
	const void *how = conforms(list, decodable);
	if (!how) return NO;
	uint8_t *value = New(both);
	void *error = NULL, *decoder = newDecoder(decoderType(0));
	decode(value, list, dataOf((__bridge void *)json), list, how, decoder, &error);
	release(decoder);
	if (error) { free(value); return NO; }
	uint8_t *place = Place(strategy, parent, index);
	memcpy(value + ElementOffset(both, 1), place, SizeOf(strategy));
	free(place);
	SendToWindow(window, action, value);
	return YES;
}

// Everything in one insertion lands in the same place, so each folder's contents go in on their own, after the folder.
static BOOL InsertBookmarks(NSString *window, NSArray<NSDictionary *> *items, NSString *pinned, NSInteger index) {
	NSMutableArray<NSString *> *parents = [NSMutableArray new];
	NSMutableDictionary<NSString *, NSMutableArray *> *inside = [NSMutableDictionary new];
	for (NSDictionary *item in items) {
		NSString *parent = item[@"parentID"];
		if (!inside[parent]) {
			inside[parent] = [NSMutableArray new];
			[parents addObject:parent];
		}
		[inside[parent] addObject:item];
	}
	BOOL all = YES;
	for (NSString *parent in parents) all = InsertItems(window, inside[parent], parent, [parent isEqual:pinned] ? index : 0) && all;
	return all;
}

#pragma mark - The choices

// Puts the choices in the front window. Arc starts with a few favorites chosen; when it's played again, they're only added if something
// was changed. The color goes through the action Arc's Undo uses.
static void AddChoices(const uint8_t *setup) {
	// "Enable Arc Max": the features its page shows, answered by ArcMod.
	if (setup[Offset(Type(kSetupState), 9)] & 1) {
		for (NSString *key in @[ArcModPreviewsKey, ArcModAskOnPageKey, ArcModTidyDownloadsKey]) [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
		ArcModSetTidyTitlesOn(YES); // also passes them all on to Arc's switches
	}

	id window = nil;
	for (id candidate in [NSApp valueForKey:@"appleScriptWindows"]) if (!window && ![[candidate valueForKey:@"incognito"] boolValue] && [candidate valueForKey:@"activeSpace"]) window = candidate;
	NSString *windowID = [window valueForKey:@"id"], *spaceID = [[window valueForKey:@"activeSpace"] valueForKey:@"id"];
	if (!windowID.length || !spaceID.length || !Field(NSApp.delegate, "store")) return ArcModLogLine(@"welcome", @"no window for the choices");

	Metadata undo = Inside(WindowAction(), "undo"), both = Inside(undo, "undoUpdateSpaceTheme"), theme = Element(both, 1);
	uint8_t *change = New(both);
	((ValueOf)Code(kPickedTheme))(change + ElementOffset(both, 1), setup);
	if (CaseOf(change + ElementOffset(both, 1), theme) == 0) {
		PutString(change, spaceID);
		SendToWindow(windowID, "undo", Wrap(undo, "undoUpdateSpaceTheme", change));
		ArcModLogLine(@"welcome", @"color set");
	} else free(change);

	NSDictionary *sidebar = Sidebar();
	NSString *pinned = nil;
	for (NSDictionary *space in sidebar[@"spaces"]) if ([space isKindOfClass:NSDictionary.class] && [space[@"id"] isEqual:spaceID]) pinned = ValueFor(@"pinned", space[@"containerIDs"]);
	NSArray *bookmarks = pinned ? PickedBookmarks(setup, pinned) : nil;
	if (bookmarks.count) {
		NSInteger before = 0;
		HostsIn(pinned, sidebar, &before);
		ArcModLogLine(@"welcome", InsertBookmarks(windowID, bookmarks, pinned, before) ? @"bookmarks added" : @"the bookmarks couldn't be added");
	}

	NSData *chosen = Cases(Favorites(setup)[1]);
	if (gAsked && [chosen isEqual:gFirstFavorites]) return;
	NSString *box = ValueFor(@{@"default": @YES}, sidebar[@"topAppsContainerIDs"]);
	NSInteger count = 0;
	NSSet<NSString *> *hosts = HostsIn(box, sidebar, &count);
	for (NSUInteger i = 0; box && i < chosen.length; ++i) {
		uint8_t app = ((const uint8_t *)chosen.bytes)[i];
		if (app >= sizeof(kApps) / sizeof(*kApps) || [hosts containsObject:[NSURL URLWithString:kApps[app]].host]) continue;
		AddFavorite(windowID, kApps[app], box, count++);
	}
	ArcModLogLine(@"welcome", box ? @"favorites added" : @"no place for the favorites");
}

// The patched end of Arc's onboarding calls this from inside its reducer, so everything waits until that's done. Starting over goes
// through the same code, so it only counts on the last page.
__attribute__((visibility("default"), used)) void ArcModOnboardingFinished(void) {
	dispatch_async(dispatch_get_main_queue(), ^{
		if (!gOpen) return;
		__block BOOL done = NO;
		ReadState(^(__unused int stage, const uint8_t *setup) {
			if (!setup || Step(setup) != kStepFinished) return;
			done = YES;
			AddChoices(setup);
		});
		if (!done) return;
		ArcModLogLine(@"welcome", @"finished");
		EndWelcome();
	});
}

BOOL ArcModShowOnboarding(BOOL importsAllowed, BOOL asked) {
	if (gOpen) { [gWindow makeKeyAndOrderFront:nil]; return YES; }
	if (!ArcModOnboardingAvailable() || !Manager()) return NO;
	gOpen = YES;
	gSetupSent = NO;
	gAsked = asked;
	gImportLater = nil;
	gImportsAllowed = importsAllowed;
	gHidden = [NSMutableArray new];
	ArcModForgetWelcomeCard();
	MakeShorter();
	SendAction(AuthStore(), NULL, 0, (const int[][2]){{kAuthAction, kActionReset}}, 1); // from the start, also the second time
	SetVisible(YES);
	static BOOL shown; // Arc looks for browsers to import from when its view first appears, and starting over forgets them
	if (shown) SendAction(AuthStore(), NULL, 0, (const int[][2]){{kWizardAction, kWizardAppear}, {kAuthAction, kActionWizard}}, 2);
	shown = YES;
	AddExtras(); // before the window is first drawn, so it has its size
	gWatch = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(__unused NSTimer *timer) { Watch(); }];
	[NSRunLoop.mainRunLoop addTimer:gWatch forMode:NSRunLoopCommonModes];
	ArcModLogLine(@"welcome", @"shown");
	return YES;
}
