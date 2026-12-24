#import "CommandBarAI.h"
#import <QuartzCore/QuartzCore.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <objc/runtime.h>

// The Command Bar offers each profile's search engines as sites to search: type a name, press Tab, then the words.
// Claude and Gemini are added to that list, through the engine's own preferences, and show up in Arc's search settings too.
//
// Claude's address takes the question and leaves it in the box. Gemini's page ignores one in its address, so ArcMod types it
// in. Neither is sent until you press Return: any website can link to these addresses, and must not be able to ask as you.

NSString *const ArcModAssistantClaude = @"Claude", *const ArcModAssistantGemini = @"Gemini";
static NSString *const kAddedKey = @"ArcModAssistantsAdded"; // "<profile>/<assistant>#<file>" for each one added
static NSString *const kGeminiHost = @"gemini.google.com";

typedef struct { __unsafe_unretained NSString *name, *keyword, *url, *icon; } Site;
static const Site kAssistants[] = {
	{@"Claude", @"claude.ai", @"https://claude.ai/new?q=%s", @"https://claude.ai/favicon.ico"},
	{@"Gemini", @"gemini.google.com", @"https://gemini.google.com/app?q=%s", @"https://www.gstatic.com/lamda/images/gemini_sparkle_4g_512_lt_f94943af3be039176192d.png"},
};

// Arc's own list (0x100522e38), as it adds it. It does that once per Mac and then sets "seededPopularSiteSearches", so profiles that
// came later, or were replaced by an import, don't have it: Tab after "youtube" then only completes the address.
static NSString *const kSitesKey = @"ArcModSitesChecked"; // the profiles that were looked at
static const Site kSites[] = {
	{@"Google Drive", @"drive.google.com", @"https://drive.google.com/drive/search?q=%s", @"https://drive.google.com/favicon.ico"},
	{@"Gmail", @"mail.google.com", @"https://mail.google.com/mail/ca/u/0/#apps/%s", @"https://mail.google.com/favicon.ico"},
	{@"Google Maps", @"maps.google.com", @"https://www.google.com/maps/search/%s", @"https://www.google.com/images/branding/product/ico/maps15_bnuw3a_32dp.ico"},
	{@"Google Calendar", @"calendar.google.com", @"https://calendar.google.com/calendar/u/0/r/search?q=%s", @"https://calendar.google.com/googlecalendar/images/favicons_2020q4/calendar_14.ico"},
	{@"Google Docs", @"docs.google.com", @"https://docs.google.com/document/u/0/?q=%s", @"https://ssl.gstatic.com/docs/documents/images/kix-favicon7.ico"},
	{@"Dropbox", @"dropbox.com", @"https://www.dropbox.com/search/personal?&query=%s", @"https://cfl.dropboxstatic.com/static/metaserver/static/images/favicon-vfl8lUR9B.ico"},
	{@"Amazon", @"amazon.com", @"https://www.amazon.com/s?k=%s", @"https://www.amazon.com/favicon.ico"},
	{@"GitHub", @"github.com", @"https://github.com/search?q=%s", @"https://github.com/favicon.ico"},
	{@"Figma", @"figma.com", @"https://www.figma.com/files/search?q=%s", @"https://static.figma.com/app/icon/1/favicon.png"},
	{@"X", @"x.com", @"https://x.com/search?q=%s", @"https://x.com/favicon.ico"},
	{@"X", @"twitter.com", @"https://twitter.com/search?q=%s", @"https://x.com/favicon.ico"},
	{@"YouTube", @"youtube.com", @"https://www.youtube.com/results?search_query=%s", @"https://www.youtube.com/s/desktop/9318de79/img/favicon_32x32.png"},
	{@"Wikipedia", @"wikipedia.org", @"https://wikipedia.org/w/index.php?search=%s", @"https://en.wikipedia.org/favicon.ico"},
	{@"Reddit", @"reddit.com", @"https://www.reddit.com/search/?q=%s", @"https://reddit.com/favicon.ico"},
	{@"SoundCloud", @"soundcloud.com", @"https://soundcloud.com/search?q=%s", @"https://soundcloud.com/favicon.ico"},
	{@"Asana", @"asana.com", @"https://app.asana.com/0/search?q=%s", @"https://asana.com/favicon.ico"},
	{@"LinkedIn", @"linkedin.com", @"https://linkedin.com/search/results/all/?keywords=%s", @"https://www.linkedin.com/favicon.ico"},
	{@"Apple Music", @"music.apple.com", @"https://music.apple.com/us/search?term=%s", @"https://music.apple.com/favicon.ico"},
	{@"Spotify", @"spotify.com", @"https://open.spotify.com/search/%s", @"https://www.scdn.co/i/_global/favicon.ico"},
};

@interface NSObject (ArcModEngine)
- (id)init:(NSString *)name keyword:(NSString *)keyword url:(NSString *)url faviconUrl:(NSString *)icon;
- (BOOL)addSearchEngine:(id)engine error:(NSError **)error;
- (BOOL)removeSearchEngine:(id)engine error:(NSError **)error;
- (BOOL)setIsActiveSearchEngine:(id)engine isActive:(BOOL)active error:(NSError **)error;
- (NSArray *)getSearchEngines;
- (id)arcmodBrowserContext;
- (id)preferences;
- (BOOL)isIncognito;
- (void)executeJavascript:(NSString *)script completion:(void (^)(void))completion; // the engine passes a result that isn't used here
@end

static void Log(NSString *text) { fprintf(stderr, "[ArcMod] command bar: %s\n", text.UTF8String); }

static NSString *SwitchKey(NSString *assistant) { return [@"ArcModCommandBar" stringByAppendingString:assistant]; }
BOOL ArcModAssistantOn(NSString *assistant) {
	id saved = [NSUserDefaults.standardUserDefaults objectForKey:SwitchKey(assistant)];
	return saved ? [saved boolValue] : YES;
}

// The profiles seen so far. Their lists follow the switches.
static NSHashTable *Contexts(void) {
	static NSHashTable *contexts;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ contexts = [NSHashTable weakObjectsHashTable]; });
	return contexts;
}

static id EngineWithKeyword(id preferences, NSString *keyword) {
	for (id engine in [preferences getSearchEngines]) if ([[engine valueForKey:@"keyword"] isEqual:keyword]) return engine;
	return nil;
}

static BOOL Add(id preferences, Site site, NSError **error) {
	id engine = [[NSClassFromString(@"ArcSearchEngine") alloc] init:site.name keyword:site.keyword url:site.url faviconUrl:site.icon];
	if (![preferences addSearchEngine:engine error:error]) { Log([NSString stringWithFormat:@"couldn't add %@: %@", site.name, *error]); return NO; }
	engine = EngineWithKeyword(preferences, site.keyword);
	if (engine && ![preferences setIsActiveSearchEngine:engine isActive:YES error:error]) Log([NSString stringWithFormat:@"couldn't turn on %@: %@", site.name, *error]);
	return YES;
}

// The number of the file the profile keeps its search engines in. An import puts another file there, without what was added to the
// old one, so what was noted about a profile only counts for the same file. nil when it can't be read.
static NSString *FileNumber(NSString *profile) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
	if (!support || !name) return nil;
	NSString *file = [NSString pathWithComponents:@[support, name, @"User Data", profile, @"Web Data"]];
	return [[NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL][NSFileSystemFileNumber] stringValue];
}
static NSString *Mark(NSString *text, NSString *file) { return file ? [NSString stringWithFormat:@"%@#%@", text, file] : text; }
// The notes without those about this text, for this file or an earlier one.
static NSMutableArray<NSString *> *Without(NSArray<NSString *> *marks, NSString *text) {
	NSMutableArray<NSString *> *left = [NSMutableArray new];
	for (NSString *mark in marks) if (![mark isEqual:text] && ![mark hasPrefix:[text stringByAppendingString:@"#"]]) [left addObject:mark];
	return left;
}

// Once for each profile, so that sites the user takes off stay off. A profile with YouTube or Wikipedia has had Arc's list.
static void AddMissingSites(id preferences, NSString *profile) {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	NSArray<NSString *> *checked = [defaults arrayForKey:kSitesKey] ?: @[];
	NSString *mark = Mark(profile, FileNumber(profile));
	if ([checked containsObject:mark]) return;
	if (!EngineWithKeyword(preferences, @"youtube.com") && !EngineWithKeyword(preferences, @"wikipedia.org")) {
		for (size_t i = 0; i < sizeof kSites / sizeof *kSites; i++) {
			NSError *error = nil;
			if (!EngineWithKeyword(preferences, kSites[i].keyword)) Add(preferences, kSites[i], &error);
		}
	}
	[defaults setObject:[Without(checked, profile) arrayByAddingObject:mark] forKey:kSitesKey];
}

// NO when the profile isn't ready to take one yet.
static BOOL Update(id context) {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	id preferences = [context preferences];
	NSString *profile = [[context valueForKey:@"id"] valueForKey:@"directoryBasename"];
	if (!profile.length || ![preferences getSearchEngines].count) return NO;
	AddMissingSites(preferences, profile);
	BOOL done = YES;
	for (size_t i = 0; i < sizeof kAssistants / sizeof *kAssistants; i++) {
		const Site assistant = kAssistants[i];
		NSString *text = [NSString stringWithFormat:@"%@/%@", profile, assistant.name], *mark = Mark(text, FileNumber(profile));
		NSArray<NSString *> *known = [defaults arrayForKey:kAddedKey] ?: @[];
		NSMutableArray<NSString *> *added = Without(known, text);
		id engine = EngineWithKeyword(preferences, assistant.keyword);
		BOOL on = ArcModAssistantOn(assistant.name), ours = [known containsObject:mark];
		NSError *error = nil;
		// One the user made, or took off in Arc's search settings, is left as it is.
		if (on && !engine && !ours) {
			if (!Add(preferences, assistant, &error)) { done = NO; continue; }
			[added addObject:mark];
		} else if (!on && ours) {
			if (engine && ![preferences removeSearchEngine:engine error:&error]) { Log([NSString stringWithFormat:@"couldn't remove %@: %@", assistant.name, error]); continue; }
		} else if (on && engine && !ours && added.count < known.count) [added addObject:mark]; // noted by an earlier ArcMod
		else continue;
		[defaults setObject:added forKey:kAddedKey];
	}
	return done;
}

static void Follow(id context, int triesLeft) {
	if (!context || [[context valueForKey:@"id"] isIncognito]) return;
	[Contexts() addObject:context];
	if (Update(context) || triesLeft <= 0) return;
	__weak id weakContext = context;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Follow(weakContext, triesLeft - 1); });
}

// The engine makes one of these for each profile that opens. It's still loading then.
static id (*gOriginalInit)(id, SEL, const void *);
static id Init(id self, SEL command, const void *native) {
	id context = gOriginalInit(self, command, native);
	__weak id weakContext = context;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Follow(weakContext, 5); });
	return context;
}

void ArcModSetAssistantOn(NSString *assistant, BOOL on) {
	[NSUserDefaults.standardUserDefaults setBool:on forKey:SwitchKey(assistant)];
	for (id context in Contexts().allObjects) Update(context);
}

#pragma mark - Gemini's question

static NSString *QuestionIn(NSURL *url) {
	if (![url isKindOfClass:NSURL.class] || ![url.scheme isEqual:@"https"] || ![url.host isEqual:kGeminiHost] || ![url.path isEqual:@"/app"]) return nil;
	for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems)
		if ([item.name isEqual:@"q"] && item.value.length) return item.value;
	return nil;
}

// The page builds its box some time after it loads, so this asks again until it's there. The question comes from the page's own
// address, so nothing is put into the script. Clearing the address keeps a reload from typing it again.
static NSString *const kFillScript =
	@"(()=>{const u=new URL(location.href);if(u.hostname!=='gemini.google.com')return 'wait';const q=u.searchParams.get('q');if(!q)return 'done';"
	@"const e=document.querySelector('rich-textarea [contenteditable=true],[contenteditable=true][role=textbox]');"
	@"if(!e||document.readyState!=='complete')return 'wait';if(!e.innerText.trim()){e.focus();document.execCommand('insertText',false,q)}"
	@"history.replaceState(history.state,'','/app');return 'done'})()";

static void Fill(__weak id weakContents, int triesLeft) {
	id contents = weakContents;
	if (!contents || !QuestionIn([contents valueForKey:@"url"])) return;
	[contents executeJavascript:kFillScript completion:^{}];
	if (triesLeft > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ Fill(weakContents, triesLeft - 1); });
}

static void (*gOriginalSetUrl)(id, SEL, NSURL *);
static void SetUrl(id self, SEL command, NSURL *url) {
	gOriginalSetUrl(self, command, url);
	__weak id weakSelf = self;
	// The tab can still be being made here.
	dispatch_async(dispatch_get_main_queue(), ^{
		id contents = weakSelf, context = [contents arcmodBrowserContext];
		if (context && ![Contexts() containsObject:context]) Follow(context, 5);
		if (contents && ArcModAssistantOn(ArcModAssistantGemini) && QuestionIn(url)) Fill(weakSelf, 40);
	});
}

#pragma mark - Colors and words

NSColor *ArcModAssistantColor(NSString *assistant) {
	BOOL isClaude = [assistant isEqual:ArcModAssistantClaude];
	if (!isClaude && ![assistant isEqual:ArcModAssistantGemini]) return nil;
	uint32_t rgb = isClaude ? 0xD97757 : 0x4285F4; // Google's blue
	return [NSColor colorWithSRGBRed:(rgb >> 16) / 255.0 green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

// What Arc does when a site is chosen (0x1021ea5b4): shows the pill, sets the name in it, then the field's placeholder. The
// color comes separately, before or after: Arc keeps it, sets the pill's shadow and asks for a redraw (0x1021eacdc). The pill
// is used again for the next site. So everything here goes by the name that's in the pill, and is done again when that changes.

static Class PillClass(void) { return NSClassFromString(@"CommandBar.CommandBarInputScopedSearchPillView"); }
static NSTextField *PillLabel(NSView *pill) {
	for (NSView *view in pill.subviews) if ([view isKindOfClass:NSTextField.class]) return (NSTextField *)view;
	return nil;
}
static NSColor *PillColor(NSView *pill) { return pill.hidden ? nil : ArcModAssistantColor(PillLabel(pill).stringValue); }

static const char kShadowKey = 0, kGlowedKey = 0;
static __weak NSView *gPill;

static void (*gOriginalSetShadow)(NSView *, SEL, NSShadow *);
static void ApplyShadow(NSView *pill) {
	NSShadow *shadow = objc_getAssociatedObject(pill, &kShadowKey);
	// By name alone: the color can come while the pill is still hidden.
	NSColor *color = ArcModAssistantColor(PillLabel(pill).stringValue);
	if (shadow && color) {
		shadow = [shadow copy];
		shadow.shadowColor = [color colorWithAlphaComponent:shadow.shadowColor.alphaComponent];
	}
	if (shadow) gOriginalSetShadow(pill, @selector(setShadow:), shadow);
}
static void SetShadow(NSView *self, SEL command, NSShadow *shadow) {
	(void)command;
	objc_setAssociatedObject(self, &kShadowKey, shadow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	if (shadow) ApplyShadow(self); else gOriginalSetShadow(self, @selector(setShadow:), nil);
}

// The glow that spreads out from behind the bar when a site is chosen. Arc's CommandBarContainer has one function for it, which
// takes the color and also makes the bar bounce. Arc calls it once it has a color from the site's icon, if it gets one. For these
// two it's called here instead, with theirs, and Arc's own glow is hidden. Both functions are Swift methods, so self is in x20.
typedef void (*GlowFunction)(void *color, __attribute__((swift_context)) void *container) __attribute__((swiftcall));
typedef bool (*GlowsFunction)(__attribute__((swift_context)) void *container) __attribute__((swiftcall));
static GlowFunction gGlow;
static GlowsFunction gGlows; // whether this bar has the effect at all
static BOOL gGlowing;
static __weak NSView *gArcGlow;
static CFTimeInterval gGlowTime;

static NSView *Ancestor(NSView *view, NSString *name) {
	Class class = NSClassFromString(name);
	while (view && ![view isKindOfClass:class]) view = view.superview;
	return view;
}

static void Glow(NSView *pill) {
	NSView *container = Ancestor(pill, @"CommandBar.CommandBarContainer");
	NSColor *color = PillColor(pill);
	if (!gGlow || !container.window || !color || !gGlows((__bridge void *)container)) return;
	gArcGlow.hidden = YES;
	gGlowTime = CACurrentMediaTime();
	gGlowing = YES;
	gGlow((__bridge void *)color, (__bridge void *)container);
	gGlowing = NO;
}

static void (*gOriginalContainerAdd)(NSView *, SEL, NSView *, NSWindowOrderingMode, NSView *);
static void ContainerAdd(NSView *self, SEL command, NSView *view, NSWindowOrderingMode place, NSView *other) {
	gOriginalContainerAdd(self, command, view, place, other);
	if (place != NSWindowBelow || ![NSStringFromClass(view.class) containsString:@"NSHostingView"]) return;
	if (gGlowing) { // Arc only takes off its latest one; this one has faded by then
		__weak NSView *weakView = view;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weakView removeFromSuperview]; });
		return;
	}
	gArcGlow = view;
	NSView *pill = gPill;
	if (![pill isDescendantOf:self] || !PillColor(pill) || !objc_getAssociatedObject(pill, &kGlowedKey)) return;
	view.hidden = YES;
	// The icon's color came late: don't bounce a second time.
	if (CACurrentMediaTime() - gGlowTime > 0.4) dispatch_async(dispatch_get_main_queue(), ^{ [self.layer removeAnimationForKey:@"arc_commandBarBounce"]; });
}

static void SetGlowed(NSView *pill, BOOL glowed) { objc_setAssociatedObject(pill, &kGlowedKey, glowed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static void (*gOriginalPillDidHide)(NSView *, SEL), (*gOriginalPillDidMove)(NSView *, SEL);
static void PillDidHide(NSView *self, SEL command) { gOriginalPillDidHide(self, command); SetGlowed(self, NO); }
static void PillDidMove(NSView *self, SEL command) { gOriginalPillDidMove(self, command); SetGlowed(self, NO); }

static void RedrawRows(NSView *view) {
	if ([view isKindOfClass:NSTableRowView.class]) view.needsDisplay = YES;
	else for (NSView *child in view.subviews) RedrawRows(child);
}

// The pill's label, to know when its text changes.
@interface ArcModPillLabel : NSTextField
@end
@implementation ArcModPillLabel
- (void)setStringValue:(NSString *)text {
	BOOL same = [text isEqual:self.stringValue];
	super.stringValue = text;
	NSView *pill = self.superview;
	if (![pill isKindOfClass:PillClass()]) return;
	ApplyShadow(pill);
	pill.needsDisplay = YES;
	if (!same) pill.needsLayout = YES;
	NSView *bar = Ancestor(pill, @"CommandBar.CommandBarView");
	if (bar) RedrawRows(bar);
	if (!PillColor(pill)) SetGlowed(pill, NO);
	else if (!objc_getAssociatedObject(pill, &kGlowedKey)) {
		gPill = pill;
		SetGlowed(pill, YES);
		dispatch_async(dispatch_get_main_queue(), ^{ Glow(pill); });
	}
}
@end

static void (*gOriginalPillDidAdd)(NSView *, SEL, NSView *), (*gOriginalPillUpdate)(NSView *, SEL), (*gOriginalPillLayout)(NSView *, SEL);
static void PillDidAdd(NSView *self, SEL command, NSView *view) {
	gOriginalPillDidAdd(self, command, view);
	if (object_getClass(view) == NSTextField.class) object_setClass(view, ArcModPillLabel.class); // the same size: it adds no storage
}
static void PaintPill(NSView *pill) {
	gPill = pill;
	NSColor *color = PillColor(pill);
	if (!color) return;
	[CATransaction begin];
	CATransaction.disableActions = YES;
	pill.layer.backgroundColor = color.CGColor;
	[CATransaction commit];
}
static void PillUpdate(NSView *self, SEL command) { gOriginalPillUpdate(self, command); PaintPill(self); }
static void PillLayout(NSView *self, SEL command) { gOriginalPillLayout(self, command); PaintPill(self); }

// The chosen suggestion has the site's color as well, on the second of the row's own two layers.
static void (*gOriginalRowUpdate)(NSTableRowView *, SEL);
static void RowUpdate(NSTableRowView *self, SEL command) {
	gOriginalRowUpdate(self, command);
	NSView *pill = gPill;
	NSColor *color = self.selected && self.window && pill.window == self.window ? PillColor(pill) : nil;
	NSArray<CALayer *> *layers = self.layer.sublayers;
	if (color && layers.count > 1 && !layers[1].delegate) layers[1].backgroundColor = color.CGColor;
}

// "Search…" is "Ask…" for these two. Arc compares the field's words with its own at every layout and sets them again when they
// differ, so the field has to say it has Arc's. Both calls are to super, which is why they're answered in the class above the field's.
static NSString *const kSearch = @"Search\u2026", *const kAsk = @"Ask\u2026";
static BOOL Asks(NSView *field) {
	for (NSView *view in field.superview.subviews) if ([view isKindOfClass:PillClass()]) return PillColor(view) != nil;
	return NO;
}
static void (*gOriginalSetPlaceholder)(NSTextField *, SEL, NSString *);
static NSString *(*gOriginalPlaceholder)(NSTextField *, SEL);
static void SetPlaceholder(NSTextField *self, SEL command, NSString *text) {
	gOriginalSetPlaceholder(self, command, [text isEqual:kSearch] && Asks(self) ? kAsk : text);
}
static NSString *Placeholder(NSTextField *self, SEL command) {
	NSString *text = gOriginalPlaceholder(self, command);
	if (![text isEqual:kAsk] && ![text isEqual:kSearch]) return text;
	if (!Asks(self)) return text;
	return [text isEqual:kAsk] ? kSearch : @""; // different from Arc's, so that it's set again as "Ask…"
}

// The build makes Arc's hint say "Ask Claude [Tab]", not "Search Claude" (tools/patch-local-mode.ts). It compares the name as
// Swift keeps a short one. Swift takes a string over in that form when it's a tagged pointer, which the engine's isn't.
static NSString *(*gOriginalName)(id, SEL);
static NSString *Name(id self, SEL command) {
	NSString *name = gOriginalName(self, command);
	return ArcModAssistantColor(name) ? [NSString stringWithFormat:@"%s", name.UTF8String] : name;
}

static IMP Replace(Class class, SEL selector, IMP implementation) {
	Method method = class_getInstanceMethod(class, selector);
	IMP original = method_getImplementation(method);
	// On the class itself, also when it inherits the method.
	if (!class_addMethod(class, selector, implementation, method_getTypeEncoding(method))) method_setImplementation(method, implementation);
	return original;
}

static void InstallGlow(Class pill) {
	static const uint8_t glow[] = {0xff, 0x83, 0x04, 0xd1, 0xeb, 0x2b, 0x0b, 0x6d, 0xe9, 0x23, 0x0c, 0x6d, 0xfa, 0x67, 0x0d, 0xa9},
		glows[] = {0xff, 0x43, 0x01, 0xd1, 0xf6, 0x57, 0x02, 0xa9, 0xf4, 0x4f, 0x03, 0xa9, 0xfd, 0x7b, 0x04, 0xa9};
	Class container = NSClassFromString(@"CommandBar.CommandBarContainer");
	Method layout = class_getInstanceMethod(container, @selector(layout));
	uint64_t slide = (uint64_t)_dyld_get_image_vmaddr_slide(0);
	// Arc 1.168.0's code, or nothing.
	if (!layout || (uint64_t)method_getImplementation(layout) - slide != 0x1021d732c || memcmp((void *)(slide + 0x1021d8ae0), glow, sizeof glow) ||
		memcmp((void *)(slide + 0x1021d5a4c), glows, sizeof glows)) {
		Log(@"the Command Bar's glow isn't the expected one; it keeps Arc's color");
		return;
	}
	gGlow = (GlowFunction)(slide + 0x1021d8ae0);
	gGlows = (GlowsFunction)(slide + 0x1021d5a4c);
	gOriginalContainerAdd = (void (*)(NSView *, SEL, NSView *, NSWindowOrderingMode, NSView *))Replace(container, @selector(addSubview:positioned:relativeTo:), (IMP)ContainerAdd);
	gOriginalPillDidHide = (void (*)(NSView *, SEL))Replace(pill, @selector(viewDidHide), (IMP)PillDidHide);
	gOriginalPillDidMove = (void (*)(NSView *, SEL))Replace(pill, @selector(viewDidMoveToWindow), (IMP)PillDidMove);
}

static void InstallColors(void) {
	Class pill = PillClass(), row = NSClassFromString(@"CommandBar.CommandBarSuggestionRowView");
	Class field = class_getSuperclass(NSClassFromString(@"CommandBar.CommandBarTextField")), engine = NSClassFromString(@"ArcSearchEngine");
	if (![pill isSubclassOfClass:NSView.class] || ![row isSubclassOfClass:NSTableRowView.class] || ![field isSubclassOfClass:NSTextField.class] ||
		field == NSTextField.class || ![engine instancesRespondToSelector:@selector(name)]) {
		Log(@"the Command Bar's views aren't the expected ones; Claude and Gemini keep Arc's colors");
		return;
	}
	gOriginalPillDidAdd = (void (*)(NSView *, SEL, NSView *))Replace(pill, @selector(didAddSubview:), (IMP)PillDidAdd);
	gOriginalSetShadow = (void (*)(NSView *, SEL, NSShadow *))Replace(pill, @selector(setShadow:), (IMP)SetShadow);
	gOriginalPillUpdate = (void (*)(NSView *, SEL))Replace(pill, @selector(updateLayer), (IMP)PillUpdate);
	gOriginalPillLayout = (void (*)(NSView *, SEL))Replace(pill, @selector(layout), (IMP)PillLayout);
	gOriginalRowUpdate = (void (*)(NSTableRowView *, SEL))Replace(row, @selector(updateLayer), (IMP)RowUpdate);
	gOriginalSetPlaceholder = (void (*)(NSTextField *, SEL, NSString *))Replace(field, @selector(setPlaceholderString:), (IMP)SetPlaceholder);
	gOriginalPlaceholder = (NSString *(*)(NSTextField *, SEL))Replace(field, @selector(placeholderString), (IMP)Placeholder);
	gOriginalName = (NSString *(*)(id, SEL))Replace(engine, @selector(name), (IMP)Name);
	InstallGlow(pill);
}

void ArcModInstallCommandBarAI(void) {
	Class contents = NSClassFromString(@"ArcWebContents"), preferences = NSClassFromString(@"ArcBrowserContextPreferences"), engine = NSClassFromString(@"ArcSearchEngine");
	Method setUrl = class_getInstanceMethod(contents, NSSelectorFromString(@"setUrl:"));
	Method init = class_getInstanceMethod(NSClassFromString(@"ArcBrowserContext"), NSSelectorFromString(@"initWithBrowserContext:"));
	if (!setUrl || !init || ![contents instancesRespondToSelector:@selector(arcmodBrowserContext)] || ![contents instancesRespondToSelector:@selector(executeJavascript:completion:)] ||
		![preferences instancesRespondToSelector:@selector(addSearchEngine:error:)] || ![preferences instancesRespondToSelector:@selector(removeSearchEngine:error:)] ||
		![preferences instancesRespondToSelector:@selector(setIsActiveSearchEngine:isActive:error:)] || ![engine instancesRespondToSelector:@selector(init:keyword:url:faviconUrl:)]) {
		Log(@"this engine's search engine list isn't the expected one; Claude and Gemini aren't added");
		return;
	}
	InstallColors();
	gOriginalSetUrl = (void (*)(id, SEL, NSURL *))method_setImplementation(setUrl, (IMP)SetUrl);
	gOriginalInit = (id (*)(id, SEL, const void *))method_setImplementation(init, (IMP)Init);
}
