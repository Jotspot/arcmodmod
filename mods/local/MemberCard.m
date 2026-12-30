#import "MemberCard.h"
#import "CardShare.h"
#import "GiftArc.h"
#import "Log.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

// Arc's member card was on its Account page, which needs an account. The card itself (MembershipCard.MembershipCard) doesn't:
// it's a SwiftUI view made from a name, a date and a design, so ArcMod makes one with Arc's own code and shows it in a Settings
// tab laid out like that page. The name and date are the user's own words for the card. They are kept in ArcMod's settings, and nothing in Arc reads
// them: Arc is still signed out.
//
// The design is the one Arc saved in StorableMembershipCard.json, which an import from Arc brings along. ArcMod only reads that
// file; a new design is kept in ArcMod's settings.

static NSString *const kKey = @"ArcModMemberCard"; // name, joined, design, and which card the file of its picture is of
// Measured from Arc's Account page.
static const CGFloat kCardWidth = 240, kCardHeight = 360, kCardLeft = 35, kTop = 50, kBoxLeft = 309, kBoxWidth = 340, kInset = 16, kShadow = 40;

static void Log(NSString *text) { ArcModLogLine(@"member card", text); }

#pragma mark - Arc's code

#define SWIFT __attribute__((swiftcall))
#define RESULT __attribute__((swift_indirect_result))
#define SELF __attribute__((swift_context))

typedef struct { const void *type; uint64_t state; } Metadata;
typedef struct { uint64_t a, b; } String;
typedef struct { uint64_t transaction, location; uint8_t value; } Binding; // of a value of one byte
typedef struct { uint64_t blobs; int64_t palette; String shape, title; } State; // MembershipCardState?, nil when blobs is 0

typedef SWIFT Metadata MetadataAccessor(uint64_t request);
typedef SWIFT Metadata HostingAccessor(uint64_t request, const void *content, const void *view);
typedef SWIFT void MakeConfiguration(RESULT void *, uint64_t, uint64_t, const double *joined, const State *);
typedef SWIFT void MakeCard(RESULT void *, void *configuration, uint64_t, uint64_t, uint32_t, uint64_t, uint64_t, uint32_t, uint32_t accessories, uint8_t fallback);
typedef SWIFT void *MakeHosting(void *root, SELF const void *type);
typedef SWIFT void Get(RESULT void *, SELF void *);
typedef SWIFT void Set(const void *, SELF void *);
typedef SWIFT void MakeBinding(RESULT void *, Get *, void *, Set *, void *, const void *type);
typedef const void *TypeNamed(void *cache, const void *name);
typedef const void *KeyPath(const void *pattern, const void *arguments);
typedef SWIFT void *Render(uint32_t opaque, const void *type, const void *isView, double scale, SELF void *content);
typedef SWIFT String StringFrom(void *);
typedef SWIFT void *StringTo(uint64_t, uint64_t);
typedef SWIFT uint64_t ArrayFrom(void *, const void *type);
typedef SWIFT void *ArrayTo(uint64_t, const void *type);

static struct {
	MetadataAccessor *configurationType, *cardType;
	MakeConfiguration *makeConfiguration;
	MakeCard *makeCard;
	HostingAccessor *hostingType;
	MakeHosting *makeHosting;
	MakeBinding *makeBinding;
	TypeNamed *typeNamed;
	KeyPath *keyPath;
	Render *render;
	const void *(*pictureIsView)(void);
	StringFrom *stringFrom;
	StringTo *stringTo;
	ArrayFrom *arrayFrom;
	ArrayTo *arrayTo;
	const void *intType, *boolType, *scaleType, *isView;
} gArc;

#ifndef ARCMOD_MEMBER_CARD_TEST // the check loads Arc's code into a program of its own
static const struct mach_header *ArcModMemberCardImage(void) { return _dyld_get_image_header(0); }
#endif

static size_t SizeOf(const void *type) { return ((const size_t *)((void *const *)type)[-1])[8]; }

// Arc 1.168.0's code, or nothing.
static BOOL Ready(void) {
	static BOOL ready;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		static const struct { uint64_t address; uint8_t bytes[16]; } code[] = {
			{0x1016d6474, {0xe8, 0x03, 0x00, 0xaa, 0x69, 0x74, 0x01, 0xb0, 0x20, 0x7d, 0x41, 0xf9, 0x60, 0x00, 0x00, 0xb4}},
			{0x1016de35c, {0x21, 0x74, 0x01, 0xb0, 0x21, 0x20, 0x3a, 0x91, 0x02, 0x2f, 0x01, 0xd0, 0x42, 0x20, 0x12, 0x91}},
			{0x1016d65f8, {0xff, 0x03, 0x07, 0xd1, 0xfc, 0x6f, 0x16, 0xa9, 0xfa, 0x67, 0x17, 0xa9, 0xf8, 0x5f, 0x18, 0xa9}},
			{0x1016de1e0, {0xff, 0x03, 0x02, 0xd1, 0xfc, 0x6f, 0x02, 0xa9, 0xfa, 0x67, 0x03, 0xa9, 0xf8, 0x5f, 0x04, 0xa9}},
			// Arc's share picture: its generic types by name, the picture's type as a view, and the renderer.
			{0x100005134, {0xf4, 0x4f, 0xbe, 0xa9, 0xfd, 0x7b, 0x01, 0xa9, 0xfd, 0x43, 0x00, 0x91, 0xf3, 0x03, 0x00, 0xaa}},
			{0x101fc1324, {0x28, 0x2f, 0x01, 0xf0, 0x00, 0xfd, 0x44, 0xf9, 0x40, 0x00, 0x00, 0xb4, 0xc0, 0x03, 0x5f, 0xd6}},
			{0x100afb1a4, {0xe9, 0x23, 0xbb, 0x6d, 0xf8, 0x5f, 0x01, 0xa9, 0xf6, 0x57, 0x02, 0xa9, 0xf4, 0x4f, 0x03, 0xa9}},
		};
		enum { count = sizeof code / sizeof *code };
		// Fixed addresses are only looked at in Arc itself.
		const struct mach_header *image = ArcModMemberCardImage();
		if (!image) { Log(@"this isn't Arc 1.168.0; there's no card"); return; }
		const uint8_t *found[count];
		for (int i = 0; i < count; i++) {
			found[i] = (const uint8_t *)image + (code[i].address - 0x100000000);
			if (memcmp(found[i], code[i].bytes, 16)) { Log(@"Arc's code isn't the expected one; there's no card"); return; }
		}
		gArc.configurationType = (MetadataAccessor *)found[0];
		gArc.cardType = (MetadataAccessor *)found[1];
		gArc.makeConfiguration = (MakeConfiguration *)found[2];
		gArc.makeCard = (MakeCard *)found[3];
		gArc.typeNamed = (TypeNamed *)found[4];
		gArc.pictureIsView = (const void *(*)(void))found[5];
		gArc.render = (Render *)found[6];
		gArc.keyPath = dlsym(RTLD_DEFAULT, "swift_getKeyPath");
		const void *(*typeNamed)(const char *, size_t, const void *, const void *) = dlsym(RTLD_DEFAULT, "swift_getTypeByMangledNameInContext");
		const void *(*conforms)(const void *, const void *) = dlsym(RTLD_DEFAULT, "swift_conformsToProtocol");
		const void *view = dlsym(RTLD_DEFAULT, "$s7SwiftUI4ViewMp");
		gArc.isView = conforms && view ? conforms(gArc.cardType(0).type, view) : NULL;
		gArc.hostingType = dlsym(RTLD_DEFAULT, "$s7SwiftUI13NSHostingViewCMa");
		gArc.makeHosting = dlsym(RTLD_DEFAULT, "$s7SwiftUI13NSHostingViewC04rootD0ACyxGx_tcfC");
		gArc.makeBinding = dlsym(RTLD_DEFAULT, "$s7SwiftUI7BindingV3get3setACyxGxyc_yxctcfC");
		gArc.stringFrom = dlsym(RTLD_DEFAULT, "$sSS10FoundationE36_unconditionallyBridgeFromObjectiveCySSSo8NSStringCSgFZ");
		gArc.stringTo = dlsym(RTLD_DEFAULT, "$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF");
		gArc.arrayFrom = dlsym(RTLD_DEFAULT, "$sSa10FoundationE36_unconditionallyBridgeFromObjectiveCySayxGSo7NSArrayCSgFZ");
		gArc.arrayTo = dlsym(RTLD_DEFAULT, "$sSa10FoundationE19_bridgeToObjectiveCSo7NSArrayCyF");
		gArc.intType = dlsym(RTLD_DEFAULT, "$sSiN");
		gArc.boolType = dlsym(RTLD_DEFAULT, "$sSbN");
		static const char scale[] = "5ARCUI16HoverEffectScaleO";
		gArc.scaleType = typeNamed ? typeNamed(scale, sizeof scale - 1, NULL, NULL) : NULL;
		for (size_t i = 0; i < sizeof gArc / sizeof(void *); i++)
			if (!((void **)&gArc)[i]) { Log(@"this macOS doesn't have what the card needs; there's no card"); return; }
		ready = YES;
	});
	return ready;
}

static String Text(NSString *text) { return gArc.stringFrom((__bridge_retained void *)[text copy]); }

// The card's values are handed over to Arc's code, which frees them. Without a design, Arc makes up a new one.
static void *Configuration(NSString *name, NSDate *joined, NSDictionary *design) {
	State state = {0};
	if (design) {
		state.blobs = gArc.arrayFrom((__bridge_retained void *)[design[@"backgroundBlobInfo"] copy], gArc.intType);
		state.palette = [design[@"paletteNumber"] integerValue];
		state.shape = Text(design[@"shapeName"]);
		state.title = Text(design[@"title"]);
	}
	double date = joined.timeIntervalSinceReferenceDate; // what a Swift Date is
	String text = Text(name);
	void *configuration = calloc(1, SizeOf(gArc.configurationType(0).type) + 16);
	gArc.makeConfiguration(configuration, text.a, text.b, &date, &state);
	return configuration;
}

// What Arc's page kept for its card: whether the pointer is over it, and how much it grows then (none, small or large). The card
// sets the first itself and draws its tilt and shine from it. There's only ever one live card.
static uint8_t gHovered, gHoverScale;
static SWIFT void GetHovered(RESULT uint8_t *to, __unused SELF void *context) { *to = gHovered; }
static SWIFT void SetHovered(const uint8_t *from, __unused SELF void *context) { gHovered = *from & 1; }
static SWIFT void GetUnset(RESULT uint8_t *to, __unused SELF void *context) { *to = 0; }
static SWIFT void SetIgnore(__unused const uint8_t *from, __unused SELF void *context) {}
static SWIFT void GetScale(RESULT uint8_t *to, __unused SELF void *context) { *to = gHoverScale; }
static SWIFT void SetScale(const uint8_t *from, __unused SELF void *context) { gHoverScale = *from; }

static void PutCard(void *card, NSString *name, NSDate *joined, NSDictionary *design, BOOL live) {
	void *configuration = Configuration(name, joined, design);
	Binding hovered = {0}, scale = {0};
	gArc.makeBinding(&hovered, (Get *)(live ? GetHovered : GetUnset), NULL, (Set *)(live ? SetHovered : SetIgnore), NULL, gArc.boolType);
	gArc.makeBinding(&scale, (Get *)(live ? GetScale : GetUnset), NULL, (Set *)(live ? SetScale : SetIgnore), NULL, gArc.scaleType);
	gArc.makeCard(card, configuration, hovered.transaction, hovered.location, hovered.value, scale.transaction, scale.location, scale.value, 1, 0);
	free(configuration);
}

static NSView *Card(NSString *name, NSDate *joined, NSDictionary *design) {
	if (!Ready()) return nil;
	const void *type = gArc.cardType(0).type;
	void *card = calloc(1, SizeOf(type) + 16);
	gHovered = 0;
	gHoverScale = 1;
	PutCard(card, name, joined, design, YES);
	NSView *view = (__bridge_transfer NSView *)gArc.makeHosting(card, gArc.hostingType(0, type, gArc.isView).type);
	free(card);
	return view;
}

// The picture Arc's own share button made, built and drawn the way its Account page does: MembershipCardSharingMatte puts the
// background around the card, and an environment value tells the card it's being drawn into a picture.
static NSImage *SharePicture(NSString *name, NSDate *joined, NSDictionary *design) {
	if (!Ready()) return nil;
	uint8_t *image = (uint8_t *)ArcModMemberCardImage() - 0x100000000;
	const void *type = gArc.typeNamed(image + 0x1045a89e8, image + 0x1037800d0), *matte = gArc.typeNamed(image + 0x1045a89f0, image + 0x1037800f8);
	const void *isView = type && matte ? gArc.pictureIsView() : NULL;
	if (!isView) return nil;
	uint8_t *content = calloc(1, SizeOf(type) + 16);
	void *configuration = Configuration(name, joined, design);
	memcpy(content, configuration, SizeOf(gArc.configurationType(0).type));
	free(configuration);
	PutCard(content + ((const int32_t *)matte)[9], name, joined, design, NO);
	uint8_t *environment = content + ((const int32_t *)type)[9];
	*(const void **)environment = gArc.keyPath(image + 0x103780100, NULL);
	environment[8] = 1;
	NSImage *picture = (__bridge_transfer NSImage *)gArc.render(1, type, isView, 2, content);
	void (*destroy)(void *, const void *) = ((void (***)(void *, const void *))type)[-1][1];
	destroy(content, type);
	free(content);
	return picture;
}

// The same picture without Arc's renderer, which gives a black one on some Macs: the card as it's drawn in a window, which is never shown, on
// the color of its own art.
static id PlainPicture(NSString *name, NSDate *joined, NSDictionary *design) {
	if (!Ready() || !design) return nil;
	enum { kScale = 4, kWide = 412, kTall = 531 };
	void *card = calloc(1, SizeOf(gArc.cardType(0).type) + 16);
	PutCard(card, name, joined, design, NO);
	NSView *view = (__bridge_transfer NSView *)gArc.makeHosting(card, gArc.hostingType(0, gArc.cardType(0).type, gArc.isView).type);
	free(card);
	view.frame = NSMakeRect(0, 0, kCardWidth, kCardHeight);
	NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	[window.contentView addSubview:view];
	[view layoutSubtreeIfNeeded];
	NSBitmapImageRep *(^canvas)(NSInteger, NSInteger) = ^(NSInteger wide, NSInteger tall) {
		return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:wide pixelsHigh:tall bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	};
	NSBitmapImageRep *front = canvas((NSInteger)kCardWidth * kScale, (NSInteger)kCardHeight * kScale), *whole = canvas(kWide * kScale, kTall * kScale);
	front.size = view.bounds.size;
	[view cacheDisplayInRect:view.bounds toBitmapImageRep:front];
	// The strongest color where the art is.
	NSColor *art = nil;
	for (NSInteger y = 30; y < 200; y += 10) for (NSInteger x = 24; x < 220; x += 10) {
		NSColor *here = [front colorAtX:x * kScale y:y * kScale];
		if (here.alphaComponent > 0.9 && (!art || here.saturationComponent > art.saturationComponent)) art = here;
	}
	if (!art) return nil;
	[NSGraphicsContext saveGraphicsState];
	NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:whole];
	NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
	[art setFill];
	NSRectFill(NSMakeRect(0, 0, kWide * kScale, kTall * kScale));
	NSRect middle = NSMakeRect((kWide - kCardWidth) / 2 * kScale, (kTall - kCardHeight) / 2 * kScale, kCardWidth * kScale, kCardHeight * kScale);
	[[NSBezierPath bezierPathWithRoundedRect:middle xRadius:6 * kScale yRadius:6 * kScale] addClip];
	[front drawInRect:middle fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:NO hints:nil];
	[NSGraphicsContext restoreGraphicsState];
	return (__bridge id)whole.CGImage;
}

#pragma mark - What's on the card

// Only what Arc itself can have saved: it looks these up without checking.
static BOOL Valid(NSDictionary *design) {
	if (![design isKindOfClass:NSDictionary.class]) return NO;
	NSArray *blobs = design[@"backgroundBlobInfo"];
	NSNumber *palette = design[@"paletteNumber"];
	NSString *title = design[@"title"];
	if (![blobs isKindOfClass:NSArray.class] || blobs.count != 15 || ![palette isKindOfClass:NSNumber.class] || ![title isKindOfClass:NSString.class]) return NO;
	for (NSNumber *blob in blobs)
		if (![blob isKindOfClass:NSNumber.class] || blob.integerValue < 0 || blob.integerValue > 14) return NO;
	return palette.integerValue >= 0 && palette.integerValue < 8 && [@[@"Shape1", @"Shape2", @"Shape3", @"Shape4"] containsObject:design[@"shapeName"] ?: @""];
}

static NSDictionary *DesignOf(const uint8_t *made) {
	const int32_t *fields = (const int32_t *)gArc.configurationType(0).type; // the offset of each field is in the type
	const String *shape = (const String *)(made + 0x10), *title = (const String *)(made + 0x20);
	NSDictionary *design = @{
		@"paletteNumber": @(*(const int64_t *)(const void *)made),
		@"shapeName": (__bridge_transfer NSString *)gArc.stringTo(shape->a, shape->b),
		@"title": (__bridge_transfer NSString *)gArc.stringTo(title->a, title->b),
		@"backgroundBlobInfo": [(__bridge_transfer NSArray *)gArc.arrayTo(*(const uint64_t *)(made + fields[0x34 / 4]), gArc.intType) copy],
	};
	return Valid(design) ? design : nil;
}
// Arc's own generator always picks the first of its four shapes, so the shape is picked here: one of the others each time.
static NSDictionary *WithNewShape(NSDictionary *design, NSDictionary *before) {
	NSMutableArray<NSString *> *shapes = [@[@"Shape1", @"Shape2", @"Shape3", @"Shape4"] mutableCopy];
	[shapes removeObject:before[@"shapeName"] ?: @""];
	NSMutableDictionary *changed = [design mutableCopy];
	changed[@"shapeName"] = shapes[arc4random_uniform((uint32_t)shapes.count)];
	return design ? changed : nil;
}
static void Forget(void *configuration) { // a value of Arc's type, but not its memory
	const void *type = gArc.configurationType(0).type;
	((void (***)(void *, const void *))type)[-1][1](configuration, type);
}
static NSDictionary *NewDesign(NSDictionary *before) {
	if (!Ready()) return nil;
	void *made = Configuration(@"", NSDate.date, nil);
	NSDictionary *design = WithNewShape(DesignOf(made), before);
	Forget(made);
	free(made);
	return design;
}

static NSString *Folder(NSString *name) {
	return [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:name];
}

static NSString *OwnFolder(void) { return Folder(NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"); }

static NSDictionary *ArcDesign(void) {
	NSData *data = [NSData dataWithContentsOfFile:[OwnFolder() stringByAppendingPathComponent:@"StorableMembershipCard.json"]];
	NSDictionary *design = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
	return Valid(design) ? design : nil;
}

static id Saved(NSString *what, Class kind) {
	id value = [NSUserDefaults.standardUserDefaults dictionaryForKey:kKey][what];
	return [value isKindOfClass:kind] ? value : nil;
}
static void Save(NSString *what, id value) {
	NSMutableDictionary *card = [([NSUserDefaults.standardUserDefaults dictionaryForKey:kKey] ?: @{}) mutableCopy];
	card[what] = value;
	[NSUserDefaults.standardUserDefaults setObject:card forKey:kKey];
}

static NSString *Name(void) {
	NSString *name = Saved(@"name", NSString.class) ?: NSFullUserName();
	return name.length ? name : @"Arc Member";
}
// Whether an import from Arc filled this copy: it leaves what was here before in a folder (tools/import-arc-data.ts), and brings Arc's card.
static BOOL FromArc(void) {
	if (!ArcDesign()) return NO;
	for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:OwnFolder() error:NULL])
		if ([name hasPrefix:@"pre-import-"]) return YES;
	return NO;
}
static NSDate *Made(NSString *folder) { return [NSFileManager.defaultManager attributesOfItemAtPath:folder error:NULL].fileCreationDate; }
// For someone who brought their Arc along, the day Arc was first opened on this Mac: the closest thing to the day they joined that's here.
// Without an import, an Arc that happens to be on the Mac says nothing about them, so it's the day they started with ArcMod.
static NSDate *Joined(void) {
	NSDate *saved = Saved(@"joined", NSDate.class);
	if (saved && ![Saved(@"joinedByItself", NSNumber.class) boolValue]) return saved;
	NSDate *arc = FromArc() ? Made(Folder(@"Arc")) : nil;
	if (arc || !saved) {
		// A folder that was copied here can be older than ArcMod itself (28 November 2026).
		NSDate *own = Made(OwnFolder());
		saved = arc ?: (own.timeIntervalSince1970 >= 1795824000 ? own : NSDate.date);
		Save(@"joined", saved);
		Save(@"joinedByItself", arc ? nil : @YES); // an import that comes later still counts
	}
	return saved;
}
static NSDictionary *Design(void) {
	NSDictionary *design = Saved(@"design", NSDictionary.class);
	if (Valid(design)) return design;
	design = ArcDesign();
	if (!design && (design = NewDesign(nil))) Save(@"design", design);
	return design;
}

NSNotificationName const ArcModMemberNameChanged = @"ArcModMemberNameChanged";
static void NameChanged(void) { [NSNotificationCenter.defaultCenter postNotificationName:ArcModMemberNameChanged object:nil]; }

#pragma mark - The welcome's card

@interface ArcModCardFlipped : NSView
@end
@interface ArcModMemberPane : ArcModCardFlipped
- (void)showCard;
@end
static __weak ArcModMemberPane *gPane;

// The welcome's last page shows a card too, which Arc makes for the account it expects: here it had no name, and a date and a design that were
// nobody's. tools/welcome-card-bridge.ts calls this right before Arc makes the view of that card, and of the picture its button saves, so both
// are the card in Settings. Arc still makes the new designs for the dice there; one that's new is kept.
static NSMutableDictionary<NSDictionary *, NSDictionary *> *gWelcomeDesigns; // Arc's, and what's shown for each
static NSDictionary *gWelcomeDesign; // the last

void ArcModForgetWelcomeCard(void) { gWelcomeDesigns = nil; gWelcomeDesign = nil; }

__attribute__((visibility("default"), used)) void ArcModWelcomeCard(void *card, void *around);
void ArcModWelcomeCard(void *card, void *around) {
	if (!Ready() || !NSThread.isMainThread) return;
	NSDictionary *arcs = DesignOf(card);
	if (!arcs) return;
	NSDictionary *design = gWelcomeDesigns[arcs];
	if (!design) {
		// The first is the user's own, or a new one. The ones after it are the dice's.
		design = gWelcomeDesign ? WithNewShape(arcs, gWelcomeDesign) : Design();
		if (!design) return;
		if (gWelcomeDesign) dispatch_async(dispatch_get_main_queue(), ^{ // not while SwiftUI is drawing
			Save(@"design", design);
			[gPane showCard];
		});
		gWelcomeDesigns = gWelcomeDesigns ?: [NSMutableDictionary new];
		gWelcomeDesigns[arcs] = gWelcomeDesign = design;
	}
	size_t size = SizeOf(gArc.configurationType(0).type);
	void *places[] = {card, around};
	for (int i = 0; i < 2; i++) {
		if (!places[i]) continue;
		void *ours = Configuration(Name(), Joined(), design);
		Forget(places[i]);
		memcpy(places[i], ours, size);
		free(ours);
	}
}

#pragma mark - The page

const CGFloat ArcModMemberPaneHeight = kTop + kCardHeight + 27 + 28 + 5;

BOOL ArcModMemberCardAvailable(void) { return Ready(); }
NSString *ArcModMemberName(void) { return Name(); }
NSString *ArcModChosenName(void) { return Saved(@"name", NSString.class); }

@implementation ArcModCardFlipped
- (BOOL)isFlipped { return YES; }
@end

// Small gray text with links that run an action.
@interface ArcModCardText : NSTextView <NSTextViewDelegate>
@property (nonatomic, weak) id receiver;
@end
@implementation ArcModCardText
+ (instancetype)text:(NSString *)text links:(NSDictionary<NSString *, NSString *> *)links receiver:(id)receiver {
	ArcModCardText *view = [[self alloc] initWithFrame:NSMakeRect(0, 0, kBoxWidth - 2 * kInset, 10)];
	NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
		NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: NSColor.secondaryLabelColor}];
	for (NSString *words in links) [styled addAttribute:NSLinkAttributeName value:links[words] range:[text rangeOfString:words]];
	view.receiver = receiver;
	view.delegate = view;
	view.editable = NO;
	view.drawsBackground = NO;
	view.textContainerInset = NSZeroSize;
	view.textContainer.lineFragmentPadding = 0;
	view.linkTextAttributes = @{NSForegroundColorAttributeName: NSColor.secondaryLabelColor, NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle), NSCursorAttributeName: NSCursor.pointingHandCursor};
	[view.textStorage setAttributedString:styled];
	[view.layoutManager ensureLayoutForTextContainer:view.textContainer];
	[view.heightAnchor constraintEqualToConstant:ceil(NSHeight([view.layoutManager usedRectForTextContainer:view.textContainer]))].active = YES;
	[view.widthAnchor constraintEqualToConstant:kBoxWidth - 2 * kInset].active = YES;
	return view;
}
- (BOOL)textView:(__unused NSTextView *)view clickedOnLink:(id)link atIndex:(__unused NSUInteger)index {
	[NSApp sendAction:NSSelectorFromString(link) to:self.receiver from:self];
	return YES;
}
@end

static NSTextField *Label(NSString *text, CGFloat size, NSColor *color) {
	NSTextField *label = [NSTextField labelWithString:text];
	label.font = [NSFont systemFontOfSize:size];
	label.textColor = color;
	label.lineBreakMode = NSLineBreakByTruncatingTail;
	[label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	return label;
}

// Something on the left, and something at the right edge.
static NSView *Row(NSView *left, NSView *right) {
	NSStackView *row = [NSStackView new];
	[row addView:left inGravity:NSStackViewGravityLeading];
	[row addView:right inGravity:NSStackViewGravityTrailing];
	[row.widthAnchor constraintEqualToConstant:kBoxWidth - 2 * kInset].active = YES;
	return row;
}

static NSBox *Line(void) {
	NSBox *line = [NSBox new];
	line.boxType = NSBoxSeparator;
	[line.widthAnchor constraintEqualToConstant:kBoxWidth - 2 * kInset].active = YES;
	return line;
}

static NSView *Box(NSArray<NSView *> *rows, CGFloat spacing) {
	NSStackView *stack = [NSStackView stackViewWithViews:rows];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical;
	stack.alignment = NSLayoutAttributeLeading;
	stack.spacing = spacing;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	NSBox *box = [NSBox new];
	box.boxType = NSBoxCustom;
	box.titlePosition = NSNoTitle;
	box.cornerRadius = 5;
	box.borderColor = NSColor.separatorColor;
	box.fillColor = [NSColor.labelColor colorWithAlphaComponent:0.02];
	box.contentViewMargins = NSZeroSize;
	NSView *inside = [NSView new];
	[inside addSubview:stack];
	box.contentView = inside;
	[NSLayoutConstraint activateConstraints:@[
		[stack.topAnchor constraintEqualToAnchor:inside.topAnchor constant:14], [stack.bottomAnchor constraintEqualToAnchor:inside.bottomAnchor constant:-14],
		[stack.leadingAnchor constraintEqualToAnchor:inside.leadingAnchor constant:kInset], [box.widthAnchor constraintEqualToConstant:kBoxWidth],
	]];
	return box;
}

// Room around the card for its shadow, without catching clicks meant for the buttons below or boxes beside it.
@interface ArcModCardPicture : ArcModCardFlipped
@property (nonatomic, weak) NSView *card;
@end
@implementation ArcModCardPicture
- (NSView *)hitTest:(NSPoint)point {
	NSPoint local = [self convertPoint:point fromView:self.superview];
	return self.card && NSPointInRect(local, self.card.frame) ? [super hitTest:point] : nil;
}
@end

// An icon button under the card, with the rounded hover and press highlight of Arc's HoverableButtonStyle.
@interface ArcModCardIconButton : NSButton
@end
@implementation ArcModCardIconButton {
	NSTrackingArea *_tracking;
	BOOL _hovered;
}
- (void)refreshHover {
	BOOL inside = self.window && self.enabled && !self.hiddenOrHasHiddenAncestor &&
		[self mouse:[self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil] inRect:self.bounds];
	if (_hovered == inside) return;
	_hovered = inside;
	self.contentTintColor = inside ? NSColor.labelColor : NSColor.secondaryLabelColor;
	self.needsDisplay = YES;
}
- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_tracking) [self removeTrackingArea:_tracking];
	_tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
		options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:self userInfo:nil];
	[self addTrackingArea:_tracking];
	[self refreshHover];
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	[self refreshHover];
}
- (void)mouseEntered:(__unused NSEvent *)event {
	if (!self.enabled) return;
	_hovered = YES;
	self.contentTintColor = NSColor.labelColor;
	self.needsDisplay = YES;
}
- (void)mouseExited:(__unused NSEvent *)event {
	_hovered = NO;
	self.contentTintColor = NSColor.secondaryLabelColor;
	self.needsDisplay = YES;
}
- (void)mouseDown:(NSEvent *)event {
	[super mouseDown:event];
	[self refreshHover];
}
- (void)drawRect:(NSRect)dirtyRect {
	BOOL active = self.enabled && (self.isHighlighted || _hovered);
	self.contentTintColor = active ? NSColor.labelColor : NSColor.secondaryLabelColor;
	if (active) {
		[[NSColor.labelColor colorWithAlphaComponent:self.isHighlighted ? 0.12 : 0.07] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:5 yRadius:5] fill];
	}
	[super drawRect:dirtyRect];
}
@end

@implementation ArcModMemberPane {
	ArcModCardPicture *_picture;
	NSView *_card;
	NSDictionary *_design, *_arcDesign;
	NSTextField *_name;
	NSMenuItem *_original;
	NSButton *_share;
	NSProgressIndicator *_busy; // in place of that icon, while someone waits for the picture
	ArcModCardArt *_art; // of this card, for sharing
	NSUInteger _round; // which card that is
	BOOL _preparing;
	NSMutableArray<void (^)(ArcModCardArt *)> *_waiting;
	BOOL _seenVisible;
	__weak ArcModCardStage *_stage; // while the card is being shared
}

- (void)dealloc {
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSButton *)icon:(NSString *)symbol name:(NSString *)name action:(SEL)action {
	NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:name] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium]];
	ArcModCardIconButton *button = [ArcModCardIconButton buttonWithImage:image ?: [NSImage new] target:self action:action];
	button.bordered = NO;
	button.contentTintColor = NSColor.secondaryLabelColor;
	button.toolTip = name;
	button.accessibilityLabel = name;
	return button;
}

- (void)build:(ArcModMemberRows)rows receiver:(id)receiver {
	_arcDesign = ArcDesign();
	_picture = [[ArcModCardPicture alloc] initWithFrame:NSMakeRect(kCardLeft - kShadow, kTop - kShadow, kCardWidth + 2 * kShadow, kCardHeight + 2 * kShadow)];
	[self addSubview:_picture];
	NSArray<NSButton *> *icons = @[[self icon:@"square.and.arrow.up" name:@"Share Your Card" action:@selector(share:)],
		[self icon:@"square.and.arrow.down" name:@"Save Your Card as a Picture" action:@selector(savePicture:)], [self icon:@"dice" name:@"New Design" action:@selector(shuffle:)]];
	[icons enumerateObjectsUsingBlock:^(NSButton *icon, NSUInteger index, __unused BOOL *stop) {
		icon.frame = NSMakeRect(kCardLeft + kCardWidth / 2 - 40 + 40 * (CGFloat)index - 16, kTop + kCardHeight + 25, 32, 32);
		[self addSubview:icon];
	}];
	_share = icons.firstObject;
	_waiting = [NSMutableArray new];

	NSPopUpButton *more = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	[more addItemWithTitle:@""];
	more.itemArray.firstObject.image = [NSImage imageWithSystemSymbolName:@"ellipsis" accessibilityDescription:@"More"];
	((NSPopUpButtonCell *)more.cell).arrowPosition = NSPopUpNoArrow;
	more.menu.autoenablesItems = NO;
	more.accessibilityLabel = @"Card options";
	NSMenuItem *edit = [more.menu addItemWithTitle:@"Edit Name and Date\u2026" action:@selector(edit:) keyEquivalent:@""];
	NSMenuItem *original = [more.menu addItemWithTitle:@"Use Original Design" action:@selector(useOriginal:) keyEquivalent:@""];
	edit.target = original.target = self;
	_original = original;

	NSSwitch *updates = [NSSwitch new];
	updates.state = rows.updatesOn ? NSControlStateValueOn : NSControlStateValueOff;
	updates.enabled = rows.updatesAllowed;
	updates.target = receiver;
	updates.action = NSSelectorFromString(@"setAutomaticUpdates:");
	updates.accessibilityLabel = @"Check for Updates Daily";
	NSDateFormatter *when = [NSDateFormatter new];
	[when setLocalizedDateFormatFromTemplate:@"MMMdjmm"];
	NSMutableArray<NSString *> *news = [NSMutableArray new], *have = [NSMutableArray new], *acts = [NSMutableArray new];
	NSMutableDictionary<NSString *, NSString *> *links = [NSMutableDictionary new];
	for (ArcModReleaseSource *source in rows.sources) {
		if (source.available) [news addObject:[NSString stringWithFormat:@"%@ %@", source.name, source.available]];
		[have addObject:[NSString stringWithFormat:@"%@ %@", source.name, source.version ?: @"(unknown version)"]];
		// "Check ArcMod" also starts "Check Arc Mod Mod"'s first letters, but not its words, so each link finds its own.
		NSString *act = [NSString stringWithFormat:source.available ? source.way == ArcModUpdateInstalls ? @"Update %@" : @"See %@\u2019s update" : @"Check %@", source.name];
		[acts addObject:act];
		links[act] = source == rows.sources.lastObject ? @"update:" : @"updateTweaks:";
	}
	NSString *status = news.count ? [[news componentsJoinedByString:@" and "] stringByAppendingString:news.count > 1 ? @" are out" : @" is out"] :
		rows.checked ? [@"Last checked: " stringByAppendingString:[when stringFromDate:rows.checked]] : @"Not checked yet";
	NSTextField *dot = Label(@"\u25CF", 11, news.count ? NSColor.systemOrangeColor : rows.checked ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor);
	dot.accessibilityElement = NO;
	NSStackView *checked = [NSStackView stackViewWithViews:@[dot, Label(status, 12, NSColor.secondaryLabelColor)]];
	checked.spacing = 6;
	NSStackView *top = [NSStackView stackViewWithViews:@[Row(Label(@"Check for Updates Daily", 13, NSColor.labelColor), updates), checked]];
	top.orientation = NSUserInterfaceLayoutOrientationVertical;
	top.alignment = NSLayoutAttributeLeading;
	top.spacing = 6;
	ArcModCardText *about = [ArcModCardText text:[NSString stringWithFormat:@"You have %@. New versions come from GitHub, not The Browser Company.%@ %@.",
		[have componentsJoinedByString:@", on "], rows.sources.count > 1 ? @" Only update Arc Mod Mod: it brings the right ArcMod with it, and updating ArcMod by itself removes it." : @"", [acts componentsJoinedByString:@". "]] links:rows.updatesAllowed ? links : @{} receiver:receiver];

	NSButton *gift = [NSButton buttonWithTitle:@"Share Arc Mod Mod" image:[NSImage imageWithSystemSymbolName:@"gift" accessibilityDescription:nil] target:self action:@selector(shareArcMod:)];
	gift.imagePosition = NSImageLeading;
	ArcModCardText *import = [ArcModCardText text:@"Coming from Arc? Click here to bring your spaces, tabs, logins and extensions over. Arc isn\u2019t changed."
		links:rows.importAllowed ? @{@"Click here": @"importFromArc:"} : @{} receiver:receiver];

	NSTextField *name = _name = Label(Name(), 13, NSColor.secondaryLabelColor);
	[name.widthAnchor constraintLessThanOrEqualToConstant:200].active = YES;
	NSStackView *who = [NSStackView stackViewWithViews:@[name, more]];
	NSStackView *boxes = [NSStackView stackViewWithViews:@[
		Box(@[Row(Label(@"Name", 13, NSColor.labelColor), who)], 0), Box(@[top, Line(), about], 13),
		Box(@[Row(Label(@"Gift Arc Mod Mod to a Friend", 13, NSColor.labelColor), gift), Line(), import], 13)]];
	boxes.orientation = NSUserInterfaceLayoutOrientationVertical;
	boxes.spacing = 16;
	boxes.translatesAutoresizingMaskIntoConstraints = NO;
	[self addSubview:boxes];
	[NSLayoutConstraint activateConstraints:@[[boxes.topAnchor constraintEqualToAnchor:self.topAnchor constant:kTop], [boxes.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kBoxLeft]]];
	[self showCard];
}

// Arc's CardBackgroundView pauses its own repeating animation whenever the window isn't key, so detaching and reattaching a
// live NSHostingView on focus changes only strips its CoreAnimation layers and leaves the card frozen. We keep the live card
// mounted while the window is visible, and tear it down completely when the window closes or is hidden behind other windows.
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if (!self.window) [_stage removeFromSuperview];
	_seenVisible = NO;
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	for (NSNotificationName name in @[NSWindowDidBecomeKeyNotification, NSWindowDidChangeOcclusionStateNotification, NSWindowWillCloseNotification]) {
		[center removeObserver:self name:name object:nil];
		if (self.window) [center addObserver:self selector:@selector(windowChanged:) name:name object:self.window];
	}
	[self windowChanged:nil];
}
- (void)mountCard {
	[_card removeFromSuperview];
	_card = _design ? Card(Name(), Joined(), _design) : nil;
	_card.frame = NSMakeRect(kShadow, kShadow, kCardWidth, kCardHeight);
	_card.accessibilityLabel = [NSString stringWithFormat:@"Arc Card, %@, %@", Name(), _design[@"title"]];
	_picture.card = _card;
	if (_card) [_picture addSubview:_card];
	if (_stage) _card.alphaValue = 0; // it's in the user's hand
}
- (void)windowChanged:(NSNotification *)change {
	if (!self.window) return;
	BOOL closing = [change.name isEqualToString:NSWindowWillCloseNotification];
	BOOL occluded = (self.window.occlusionState & NSWindowOcclusionStateVisible) == 0;
	if (!occluded) _seenVisible = YES;
	if (!closing && self.window.visible && (!occluded || !_seenVisible)) {
		if (!_card) [self mountCard];
		[self prepareSoon:_round];
	} else if (_card) {
		[_card removeFromSuperview];
		_card = nil;
		_picture.card = nil;
	}
}

// Only the card and what's written about it changes; the page stays.
- (void)showCard {
	_design = Design();
	_art = nil;
	_preparing = NO;
	_round++;
	[self mountCard];
	_name.stringValue = Name();
	BOOL changed = NO;
	if (_arcDesign && _design)
		for (NSString *part in @[@"title", @"shapeName", @"paletteNumber", @"backgroundBlobInfo"]) changed |= ![_arcDesign[part] isEqual:_design[part]];
	_original.enabled = changed;
	[self windowChanged:nil];
}

// Arc takes most of a second to make its picture, on the main thread, and two more to draw it, which can be done elsewhere. So it's made ahead, while the user
// isn't doing anything, and kept in a file for as long as the card stays the same.
- (NSString *)pictureKey {
	NSDate *joined = Joined();
	NSInteger years = [NSCalendar.currentCalendar components:NSCalendarUnitYear fromDate:joined toDate:NSDate.date options:0].year; // there's a stamp for each
	return [NSString stringWithFormat:@"2|%@|%.0f|%ld|%@|%@|%@|%@", Name(), joined.timeIntervalSince1970, (long)years, _design[@"title"], _design[@"shapeName"], _design[@"paletteNumber"], [_design[@"backgroundBlobInfo"] componentsJoinedByString:@","]];
}
- (void)prepareSoon:(NSUInteger)round {
	if (_art || _preparing || round != _round || !_card || !self.window.visible) return;
	BOOL kept = [Saved(@"picture", NSString.class) isEqual:self.pictureKey];
	if (kept || _waiting.count || CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType) > 1) return [self prepare];
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepareLater) object:nil];
	[self performSelector:@selector(prepareLater) withObject:nil afterDelay:0.5];
}
- (void)prepareLater { [self prepareSoon:_round]; }
- (void)prepare {
	if (_art || _preparing) return;
	if (!_design || !Ready()) return [self prepared:nil];
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("arcmod.card", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
	_preparing = YES;
	NSUInteger round = _round;
	NSString *key = self.pictureKey, *folder = Folder(NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"), *file = [folder stringByAppendingPathComponent:@"ArcMod Card.png"];
	__weak ArcModMemberPane *weak = self;
	void (^done)(ArcModCardArt *) = ^(ArcModCardArt *art) { ArcModMemberPane *pane = weak; if (pane && round == pane->_round) [pane prepared:art]; };
	__block __weak void (^weakMake)(BOOL);
	void (^make)(BOOL) = ^(BOOL plain) {
		ArcModMemberPane *pane = weak;
		if (!pane || round != pane->_round) return;
		NSImage *picture = plain ? nil : SharePicture(Name(), Joined(), pane->_design);
		id image = plain ? PlainPicture(Name(), Joined(), pane->_design) : (__bridge id)[picture CGImageForProposedRect:NULL context:nil hints:nil];
		void (^again)(BOOL) = weakMake; // while this runs, so it's there
		dispatch_async(queue, ^{
			ArcModCardArt *art = [ArcModCardArt artFromImage:(__bridge CGImageRef)image];
			if (!art && !plain) return dispatch_async(dispatch_get_main_queue(), ^{
				Log(@"Arc's picture of the card is blank; making a plainer one");
				again(YES);
			});
			BOOL wrote = [art.png writeToFile:file options:NSDataWritingAtomic error:NULL];
			dispatch_async(dispatch_get_main_queue(), ^{
				ArcModMemberPane *now = weak;
				if (wrote) Save(@"picture", now && round == now->_round ? key : nil); // the file may be of a card that has changed since
				done(art);
			});
		});
	};
	weakMake = make;
	if (![Saved(@"picture", NSString.class) isEqual:key]) return make(NO);
	dispatch_async(queue, ^{
		ArcModCardArt *art = [ArcModCardArt artFromFile:file];
		dispatch_async(dispatch_get_main_queue(), ^{ if (art) done(art); else make(NO); });
	});
}
- (void)prepared:(ArcModCardArt *)art {
	_preparing = NO;
	_art = art;
	[_busy removeFromSuperview];
	_busy = nil;
	_share.hidden = NO;
	NSArray *waiting = _waiting.copy;
	[_waiting removeAllObjects];
	for (void (^then)(ArcModCardArt *) in waiting) then(art);
}
- (void)withArt:(void (^)(ArcModCardArt *))then {
	if (_art) return then(_art);
	[_waiting addObject:[then copy]];
	if (!_busy) {
		_busy = [[NSProgressIndicator alloc] initWithFrame:NSInsetRect(_share.frame, 8, 8)];
		_busy.style = NSProgressIndicatorStyleSpinning;
		_busy.controlSize = NSControlSizeSmall;
		_busy.accessibilityLabel = @"Getting your card ready";
		[self addSubview:_busy];
		[_busy startAnimation:nil];
		_share.hidden = YES;
	}
	// Once that can be seen.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{ [self prepare]; });
}

- (void)cardIsBack { _stage = nil; _card.alphaValue = 1; }
- (void)share:(__unused NSButton *)sender {
	if (_stage || (!_art && _waiting.count)) return;
	[self withArt:^(ArcModCardArt *art) { [self lift:art]; }];
}
- (void)lift:(ArcModCardArt *)art {
	NSView *page = self.enclosingScrollView ?: self, *card = _card;
	if (!self.window || _stage) return;
	if (!art || !card) { Log(@"no picture of the card to share"); return NSBeep(); }
	// What can be seen of the page, below the window's toolbar.
	NSView *over = page.superview ?: page;
	__weak ArcModMemberPane *weak = self;
	_stage = [ArcModCardStage showOver:over art:art card:[over convertRect:card.bounds fromView:card] save:^{ [weak savePicture:nil]; } closed:^{ [weak cardIsBack]; }];
	if (_stage) card.alphaValue = 0;
}
- (void)shareArcMod:(NSButton *)sender {
	ArcModShareArcModMod(sender);
}
- (void)savePicture:(__unused id)sender {
	if (!self.window) return;
	NSSavePanel *panel = [NSSavePanel savePanel];
	panel.nameFieldStringValue = @"Arc Card.png";
	NSWindow *window = self.window;
	[panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
		if (response != NSModalResponseOK) return;
		[self withArt:^(ArcModCardArt *art) {
			NSError *error;
			if (!art) return NSBeep();
			if ([art.png writeToURL:panel.URL options:NSDataWritingAtomic error:&error]) return;
			dispatch_async(dispatch_get_main_queue(), ^{ [[NSAlert alertWithError:error] beginSheetModalForWindow:window completionHandler:nil]; });
		}];
	}];
}

- (void)shuffle:(__unused id)sender {
	NSDictionary *design = NewDesign(_design);
	if (!design) return;
	Save(@"design", design);
	[self showCard];
}
- (void)useOriginal:(__unused id)sender {
	Save(@"design", nil);
	[self showCard];
}

- (void)edit:(__unused id)sender {
	if (!self.window) return;
	NSTextField *name = [NSTextField textFieldWithString:Name()];
	NSDatePicker *joined = [NSDatePicker new];
	joined.datePickerStyle = NSDatePickerStyleTextFieldAndStepper;
	joined.datePickerElements = NSDatePickerElementFlagYearMonthDay;
	joined.maxDate = NSDate.date;
	joined.dateValue = Joined();
	NSGridView *fields = [NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:@"Name:"], name], @[[NSTextField labelWithString:@"Joined:"], joined]]];
	[fields columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
	fields.rowAlignment = NSGridRowAlignmentFirstBaseline;
	[name.widthAnchor constraintEqualToConstant:170].active = YES;
	fields.frame = (NSRect){NSZeroPoint, fields.fittingSize};
	NSAlert *alert = [NSAlert new];
	alert.messageText = @"Edit your Arc Card";
	alert.informativeText = @"You get a stamp for each year since you joined.";
	alert.accessoryView = fields;
	[alert addButtonWithTitle:@"Save"];
	[alert addButtonWithTitle:@"Cancel"];
	alert.window.initialFirstResponder = name;
	[alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
		if (response != NSAlertFirstButtonReturn) return;
		NSString *text = [name.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		Save(@"name", text.length ? text : nil);
		Save(@"joined", joined.dateValue);
		Save(@"joinedByItself", nil);
		NameChanged();
		[self showCard];
	}];
}
@end

void ArcModSetMemberName(NSString *name) {
	Save(@"name", name.length ? name : nil);
	NameChanged();
	[gPane showCard]; // Settings may be open behind the welcome
}

NSView *ArcModBuildMemberPane(ArcModMemberRows rows, id receiver) {
	ArcModMemberPane *pane = [[ArcModMemberPane alloc] initWithFrame:NSMakeRect(0, 0, 684, ArcModMemberPaneHeight)];
	gPane = pane;
	[pane build:rows receiver:receiver];
	return pane;
}

#pragma mark - The card and General on one page

static NSScrollView *gPage;
static NSView *gGeneral, *gGeneralHome; // Arc's General view while it's in the page, and the view it came from
static NSArray<NSLayoutConstraint *> *gGeneralPins; // what Arc held it there with
static __weak NSScrollView *gInner; // General scrolls its settings itself, which the page does here instead
static NSLayoutConstraint *gGeneralTop, *gGeneralHeight, *gGeneralWidth;
static CGFloat gGeneralOwn, gGeneralContent, gAround; // the height Arc gives General, its content height, and what's outside its scroll view
static id gInnerWatcher, gPageWatcher;
static NSScrollerStyle gInnerStyle;
static BOOL gInnerScroller; // whether it had a scroller before moving into the page

void ArcModCloseMemberPage(void) {
	NSScrollView *page = gPage;
	gPage = nil;
	if (gInnerWatcher) [NSNotificationCenter.defaultCenter removeObserver:gInnerWatcher];
	if (gPageWatcher) [NSNotificationCenter.defaultCenter removeObserver:gPageWatcher];
	gInnerWatcher = gPageWatcher = nil;
	if (gInner) {
		[gInner.contentView scrollToPoint:NSZeroPoint];
		[gInner reflectScrolledClipView:gInner.contentView];
		gInner.hasVerticalScroller = gInnerScroller;
		gInner.scrollerStyle = gInnerStyle;
	}
	gInner = nil;
	gGeneralTop.active = gGeneralHeight.active = gGeneralWidth.active = NO; // height and width are on General itself, so they'd stay with it
	gGeneralTop = gGeneralHeight = gGeneralWidth = nil;
	if (gGeneral) {
		[gGeneral removeFromSuperview];
		[gGeneralHome addSubview:gGeneral positioned:NSWindowBelow relativeTo:page];
		[NSLayoutConstraint activateConstraints:gGeneralPins]; // the same ones, which Arc turns off itself later
	}
	gGeneral = gGeneralHome = nil;
	gGeneralPins = nil;
	[page removeFromSuperview];
}

NSWindow *ArcModMemberPageWindow(void) { return gPage.window; }

static BOOL HasGeneral(NSView *view) {
	if ([NSStringFromClass(view.class) containsString:@"GeneralPreferencePane"]) return YES;
	for (NSView *child in view.subviews) if (HasGeneral(child)) return YES;
	return NO;
}

// The lowest control in General, which is a fixed height with nothing in the rest of it.
static CGFloat Lowest(NSView *view, NSView *general) {
	CGFloat lowest = 0;
	for (NSView *child in view.subviews) {
		if (child.hidden) continue;
		if ([child isKindOfClass:NSControl.class] || [child isKindOfClass:NSBox.class]) {
			NSRect frame = [general convertRect:child.bounds fromView:child];
			lowest = MAX(lowest, general.flipped ? NSMaxY(frame) : NSHeight(general.bounds) - NSMinY(frame));
		}
		lowest = MAX(lowest, Lowest(child, general));
	}
	return lowest;
}

static NSScrollView *InnerScroll(NSView *view) {
	if ([view isKindOfClass:NSScrollView.class]) return (NSScrollView *)view;
	for (NSView *child in view.subviews) {
		NSScrollView *found = InnerScroll(child);
		if (found) return found;
	}
	return nil;
}

// While General is in the page, the wheel over it always moves the outer page.
static void (*gOriginalWheel)(NSView *, SEL, NSEvent *);
static void Wheel(NSView *self, SEL command, NSEvent *event) {
	if (gPage && self == gInner) [gPage scrollWheel:event];
	else gOriginalWheel(self, command, event);
}

// Arc's PreferencesPaneContainer fixes General's inner ScrollView at 562pt, so resizing General's hosting view only centers
// the 562pt ScrollView and triggers an infinite SwiftUI layout loop. Instead, keep General at its native 562pt height, size
// the outer document to the full content height, and slide General + its inner clip view in lockstep past the card.
static void SyncGeneral(void) {
	if (!gPage || !gInner || !gGeneralTop) return;
	CGFloat overflow = MAX(0, gGeneralContent - gGeneralOwn);
	CGFloat pageY = NSMinY(gPage.contentView.bounds);
	CGFloat extra = MIN(MAX(0, pageY - ArcModMemberPaneHeight), overflow);
	CGFloat wantedTop = ArcModMemberPaneHeight + extra;
	if (fabs(gGeneralTop.constant - wantedTop) >= 0.5) {
		gGeneralTop.constant = wantedTop;
		[gPage.documentView layoutSubtreeIfNeeded];
	}
	CGFloat targetY = gInner.documentView.isFlipped ? extra : MAX(0, NSHeight(gInner.documentView.frame) - NSHeight(gInner.contentView.bounds) - extra);
	if (fabs(NSMinY(gInner.contentView.bounds) - targetY) >= 0.5) {
		[gInner.contentView scrollToPoint:NSMakePoint(0, targetY)];
		[gInner reflectScrolledClipView:gInner.contentView];
	}
}

static void FitGeneral(void) {
	if (!gPage || !gInner) return;
	gGeneralContent = ceil(NSHeight(gInner.documentView.frame) + gAround);
	NSView *document = gPage.documentView;
	NSSize wanted = NSMakeSize(NSWidth(document.frame), ArcModMemberPaneHeight + gGeneralContent);
	if (!NSEqualSizes(document.frame.size, wanted)) [document setFrameSize:wanted];
	SyncGeneral();
}

static void OpenUpGeneral(void) {
	NSScrollView *inner = InnerScroll(gGeneral);
	if (!inner.documentView) return;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		Class class = object_getClass(inner);
		Method method = class_getInstanceMethod(class, @selector(scrollWheel:));
		gOriginalWheel = (void (*)(NSView *, SEL, NSEvent *))method_getImplementation(method);
		if (!class_addMethod(class, @selector(scrollWheel:), (IMP)Wheel, method_getTypeEncoding(method))) method_setImplementation(method, (IMP)Wheel);
	});
	gInner = inner;
	gAround = MAX(0, gGeneralOwn - NSHeight(inner.contentView.frame));
	gInnerScroller = inner.hasVerticalScroller;
	gInnerStyle = inner.scrollerStyle;
	inner.hasVerticalScroller = NO;
	[inner.contentView scrollToPoint:NSZeroPoint];
	inner.documentView.postsFrameChangedNotifications = YES;
	gInnerWatcher = [NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification object:inner.documentView queue:nil
		usingBlock:^(__unused NSNotification *note) { dispatch_async(dispatch_get_main_queue(), ^{ FitGeneral(); }); }];
	gPage.contentView.postsBoundsChangedNotifications = YES;
	gPageWatcher = [NSNotificationCenter.defaultCenter addObserverForName:NSViewBoundsDidChangeNotification object:gPage.contentView queue:nil
		usingBlock:^(__unused NSNotification *note) { SyncGeneral(); }];
	FitGeneral();
}

// Arc pins the view of a tab to its container once the change of tabs is over, so until then it must stay where it is.
static void MoveGeneral(NSScrollView *page, NSView *home, int triesLeft) {
	if (page != gPage || page.superview != home) return;
	NSView *general;
	NSUInteger others = 0;
	for (NSView *view in home.subviews) {
		if (view == page) continue;
		others++;
		if (HasGeneral(view)) general = view;
	}
	NSMutableArray<NSLayoutConstraint *> *pins = [NSMutableArray new];
	for (NSLayoutConstraint *pin in home.constraints) if (general && (pin.firstItem == general || pin.secondItem == general)) [pins addObject:pin];
	if (!general || others != 1 || pins.count < 4) {
		if (triesLeft) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 60), dispatch_get_main_queue(), ^{ MoveGeneral(page, home, triesLeft - 1); });
		else {
			Log(@"General isn't laid out as expected; showing it without the card");
			ArcModCloseMemberPage();
		}
		return;
	}
	CGFloat height = NSHeight(general.frame), lowest = Lowest(general, general);
	NSView *document = page.documentView;
	gGeneral = general;
	gGeneralOwn = height;
	gGeneralContent = lowest > 100 ? MIN(height, lowest + 40) : height;
	gGeneralHome = home;
	gGeneralPins = pins;
	[general removeFromSuperview];
	general.translatesAutoresizingMaskIntoConstraints = NO;
	[document addSubview:general];
	[NSLayoutConstraint activateConstraints:@[
		gGeneralTop = [general.topAnchor constraintEqualToAnchor:document.topAnchor constant:ArcModMemberPaneHeight],
		[general.leadingAnchor constraintEqualToAnchor:document.leadingAnchor],
		gGeneralWidth = [general.widthAnchor constraintEqualToConstant:NSWidth(home.bounds)],
		gGeneralHeight = [general.heightAnchor constraintEqualToConstant:height],
	]];
	[document setFrameSize:NSMakeSize(NSWidth(document.frame), ArcModMemberPaneHeight + gGeneralContent)];
	[document layoutSubtreeIfNeeded];
	OpenUpGeneral();
}

BOOL ArcModOpenMemberPage(NSView *tabs, NSView *pane) {
	ArcModCloseMemberPage();
	if (!HasGeneral(tabs)) return NO;
	ArcModCardFlipped *document = [[ArcModCardFlipped alloc] initWithFrame:NSMakeRect(0, 0, MAX(684, NSWidth(tabs.bounds)), ArcModMemberPaneHeight)];
	document.clipsToBounds = YES;
	[document addSubview:pane];
	NSScrollView *page = [NSScrollView new];
	page.backgroundColor = NSColor.windowBackgroundColor;
	page.hasVerticalScroller = YES;
	page.autohidesScrollers = YES;
	page.automaticallyAdjustsContentInsets = NO;
	page.documentView = document;
	page.translatesAutoresizingMaskIntoConstraints = NO;
	[tabs addSubview:page];
	[NSLayoutConstraint activateConstraints:@[
		[page.topAnchor constraintEqualToAnchor:tabs.topAnchor], [page.bottomAnchor constraintEqualToAnchor:tabs.bottomAnchor],
		[page.leadingAnchor constraintEqualToAnchor:tabs.leadingAnchor], [page.trailingAnchor constraintEqualToAnchor:tabs.trailingAnchor],
	]];
	gPage = page;
	MoveGeneral(page, tabs, 120);
	return YES;
}
