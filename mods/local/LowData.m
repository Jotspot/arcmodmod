#import "LowData.h"
#import "AddressNote.h"
#import "Log.h"
#import "PageRequests.h"
#import "SafariStreaming.h"
#import <objc/message.h>

static NSString *const kLevel = @"ArcModLowData", *const kSites = @"ArcModLowDataFullSites", *const kSaved = @"ArcModLowDataSaved", *const kSince = @"ArcModLowDataSince";
static void Log(NSString *text) { ArcModLogLine(@"low data", text); }

@protocol ArcModDataTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification;
@end
@protocol ArcModDataPage <NSObject>
- (id<ArcModDataTools>)devTools;
- (NSURL *)url;
- (BOOL)isLoading;
- (void)reload;
@end
typedef id<ArcModDataPage> Page;

/// A command or an event of the engine's DevTools, as Arc describes one.
@interface ArcModDataCommand : NSObject
@property (copy, nonatomic) NSString *domain, *name, *params;
@end
@implementation ArcModDataCommand
@end
static ArcModDataCommand *Command(NSString *domain, NSString *name, NSDictionary *params) {
	ArcModDataCommand *command = [ArcModDataCommand new];
	command.domain = domain;
	command.name = name;
	command.params = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:NULL] encoding:NSUTF8StringEncoding];
	return command;
}

#pragma mark - The level

static NSMutableArray<void (^)(void)> *gWatchers;
static BOOL gAvailable;
BOOL ArcModLowDataAvailable(void) { return gAvailable; }
void ArcModWatchDataLevel(void (^changed)(void)) {
	if (!gWatchers) gWatchers = [NSMutableArray new];
	[gWatchers addObject:[changed copy]];
}
ArcModDataLevel ArcModCurrentDataLevel(void) {
	NSInteger level = gAvailable ? [NSUserDefaults.standardUserDefaults integerForKey:kLevel] : 0;
	return level < ArcModDataNormal || level > ArcModDataUltra ? ArcModDataNormal : level;
}
BOOL ArcModSavesData(void) { return ArcModCurrentDataLevel() != ArcModDataNormal; }
static NSArray<NSString *> *HeldKinds(ArcModDataLevel level) {
	return level == ArcModDataUltra ? @[@"Font", @"Image", @"Media"] : level == ArcModDataLow ? @[@"Font"] : @[];
}
// Most of what a news page weighs is these and what they load. Measured in December 2026: 6.9 to 3.9 MB on The Verge, 3.7 to 1.9 MB on the BBC, where
// leaving out only the pictures saved a tenth. Large networks only, and none that sites need to work.
static NSArray<NSString *> *AdHosts(void) {
	return @[@"doubleclick.net", @"googlesyndication.com", @"googletagmanager.com", @"googletagservices.com", @"google-analytics.com", @"googleadservices.com", @"adtrafficquality.google",
		@"amazon-adsystem.com", @"adnxs.com", @"adsrvr.org", @"criteo.com", @"criteo.net", @"taboola.com", @"outbrain.com", @"pubmatic.com", @"rubiconproject.com", @"openx.net",
		@"casalemedia.com", @"3lift.com", @"moatads.com", @"doubleverify.com", @"adsafeprotected.com", @"scorecardresearch.com", @"chartbeat.com", @"chartbeat.net", @"permutive.com",
		@"permutive.app", @"quantserve.com", @"hotjar.com", @"connect.facebook.net", @"bat.bing.com", @"clarity.ms", @"newrelic.com", @"nr-data.net", @"teads.tv", @"sharethrough.com",
		@"indexww.com", @"33across.com", @"id5-sync.com", @"rlcdn.com", @"concert.io"];
}
static BOOL IsAdHost(NSString *host) {
	for (NSString *ad in AdHosts()) if ([host isEqual:ad] || [host hasSuffix:[@"." stringByAppendingString:ad]]) return YES;
	return NO;
}
static NSArray<NSDictionary *> *HeldPatterns(ArcModDataLevel level) {
	NSMutableArray *patterns = [NSMutableArray new];
	if (level == ArcModDataNormal) return patterns;
	for (NSString *kind in HeldKinds(level)) [patterns addObject:@{@"urlPattern": @"*", @"resourceType": kind, @"requestStage": @"Request"}];
	for (NSString *ad in AdHosts()) for (NSString *before in @[@"", @"*."]) [patterns addObject:@{@"urlPattern": [NSString stringWithFormat:@"*://%@%@/*", before, ad], @"requestStage": @"Request"}];
	return patterns;
}
static NSArray<NSString *> *FullSites(void) { return [NSUserDefaults.standardUserDefaults stringArrayForKey:kSites] ?: @[]; }
static NSString *HostOf(Page page) {
	NSURL *url = [page url];
	if (![url isKindOfClass:NSURL.class] || ![@[@"http", @"https"] containsObject:url.scheme.lowercaseString ?: @""]) return nil;
	NSString *host = url.host.lowercaseString;
	return [host hasPrefix:@"www."] ? [host substringFromIndex:4] : host;
}
static BOOL LoadsAll(Page page) {
	NSString *host = HostOf(page);
	return host && [FullSites() containsObject:host];
}

#pragma mark - Pages

/// What was held back from the page a tab shows.
@interface ArcModDataCount : NSObject
@property (nonatomic) NSInteger held;
@property (nonatomic) double saved; // about how many bytes
@property (nonatomic, readonly) NSMutableSet<NSString *> *files; // a page can ask for the same one again and again
@property (nonatomic) BOOL modernFont; // a font in its newest format
@property (nonatomic, copy) NSString *address;
@property (nonatomic) BOOL loading;
@end
@implementation ArcModDataCount
- (instancetype)init {
	if ((self = [super init])) _files = [NSMutableSet new];
	return self;
}
- (void)startAgain { _held = 0; _saved = 0; _modernFont = NO; [_files removeAllObjects]; }
@end

// A file that's never asked for doesn't tell its size, so these are what such files weighed on 18 large sites in December 2026, in thousands of bytes. An ad's script also
// loads others: with all that came of them, ads weighed 2.5 times the scripts that were held back. On 12 other sites this was typically off by a factor of 1.5, mostly
// too low; one average for each kind of file had been off by 3.
static double AdScriptSize(NSString *host) {
	NSDictionary<NSString *, NSNumber *> *sizes = @{@"googletagmanager.com": @150, @"doubleclick.net": @80, @"permutive.app": @250, @"connect.facebook.net": @110, @"googlesyndication.com": @50,
		@"rubiconproject.com": @55, @"amazon-adsystem.com": @45, @"taboola.com": @60, @"concert.io": @80, @"googletagservices.com": @40};
	for (NSString *ad in sizes) if ([host isEqual:ad] || [host hasSuffix:[@"." stringByAppendingString:ad]]) return sizes[ad].doubleValue * 2.5;
	return 25 * 2.5;
}
// 0 for one that's another try at a file that was counted: when a font or a video is held back, a page asks for the same one in its next format.
static double TypicalSize(ArcModDataCount *count, NSString *kind, NSURL *url, BOOL ad) {
	NSString *type = url.pathExtension.lowercaseString;
	if (ad) return 1e3 * ([kind isEqual:@"Script"] ? AdScriptSize(url.host.lowercaseString) : 2);
	if ([kind isEqual:@"Font"]) {
		if ([type isEqual:@"woff2"]) count.modernFont = YES;
		else if (count.modernFont) return 0;
		return 36e3;
	}
	if ([kind isEqual:@"Media"]) {
		NSString *folder = [@"media in " stringByAppendingString:[url URLByDeletingLastPathComponent].absoluteString ?: @""];
		if ([count.files containsObject:folder]) return 0;
		[count.files addObject:folder];
		return 1e6;
	}
	NSDictionary<NSString *, NSNumber *> *pictures = @{@"svg": @3, @"gif": @1, @"jpg": @40, @"jpeg": @40, @"png": @25, @"webp": @20, @"avif": @20};
	return 1e3 * (pictures[type] ?: @9).doubleValue;
}
static double gSaved; // since kSince; written now and then
static NSString *Amount(double bytes) {
	if (bytes >= 1e5) bytes = round(bytes / 1e4) * 1e4; // it's an estimate
	return bytes < 1e6 ? [NSString stringWithFormat:@"%.0f KB", bytes / 1e3] : bytes < 1e9 ? [NSString stringWithFormat:@"%.1f MB", bytes / 1e6] : [NSString stringWithFormat:@"%.1f GB", bytes / 1e9];
}
static void KeepTotal(void) {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	if ([defaults doubleForKey:kSaved] == gSaved) return;
	if (![defaults objectForKey:kSince]) [defaults setObject:NSDate.date forKey:kSince];
	[defaults setDouble:gSaved forKey:kSaved];
}

static NSHashTable *gPages;
static char kCount, kWatched;

static ArcModDataCount *CountOf(Page page) {
	ArcModDataCount *count = objc_getAssociatedObject(page, &kCount);
	if (!count) objc_setAssociatedObject(page, &kCount, count = [ArcModDataCount new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	// It starts again with each page and each reload.
	NSURL *url = [page url];
	NSString *address = [url isKindOfClass:NSURL.class] ? [url.absoluteString componentsSeparatedByString:@"#"].firstObject : @"";
	BOOL loading = [page isLoading];
	if ((loading && !count.loading) || (count.address && ![address isEqual:count.address] && loading)) [count startAgain];
	count.address = address;
	count.loading = loading;
	return count;
}

static void Paused(Page page, NSString *payload) {
	id paused = payload ? [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
	if (![paused isKindOfClass:NSDictionary.class] || ![paused[@"requestId"] isKindOfClass:NSString.class]) return;
	id request = [paused[@"request"] isKindOfClass:NSDictionary.class] ? paused[@"request"][@"url"] : nil;
	NSString *host = [request isKindOfClass:NSString.class] ? [NSURL URLWithString:request].host : nil;
	// Answered in BrowseForMe.m and Notes.m.
	if ([host isEqual:@"search.arc.net"] || [host isEqual:@"notes.arcmod.invalid"]) return;
	ArcModDataLevel level = ArcModCurrentDataLevel();
	NSString *kind = [paused[@"resourceType"] isKindOfClass:NSString.class] ? paused[@"resourceType"] : @"";
	// A document is let through: it can be the page itself, as when someone opens a link that goes by way of an ad network.
	BOOL held = level != ArcModDataNormal && !LoadsAll(page) && ([HeldKinds(level) containsObject:kind] || (IsAdHost(host.lowercaseString) && ![kind isEqual:@"Document"]));
	NSMutableDictionary *answer = [@{@"requestId": paused[@"requestId"]} mutableCopy];
	if (held) answer[@"errorReason"] = @"BlockedByClient";
	[[page devTools] execute:Command(@"Fetch", held ? @"failRequest" : @"continueRequest", answer) completion:^(__unused NSString *result, __unused NSError *error) {} error:NULL];
	if (!held) return;
	ArcModDataCount *count = CountOf(page);
	if ([count.files containsObject:request]) return;
	[count.files addObject:request];
	count.held++;
	double size = TypicalSize(count, kind, [NSURL URLWithString:request], IsAdHost(host.lowercaseString));
	count.saved += size;
	gSaved += size;
}

static void Apply(Page page) {
	ArcModDataLevel level = ArcModCurrentDataLevel();
	id<ArcModDataTools> tools = [page devTools];
	if (!tools || (level == ArcModDataNormal && !objc_getAssociatedObject(page, &kWatched))) return;
	if (!objc_getAssociatedObject(page, &kWatched)) {
		__weak Page weakPage = page;
		NSNumber *watching = [tools subscribe:Command(@"Fetch", @"requestPaused", @{}) autoEnable:NO notification:^(__unused NSNumber *subscription, NSString *payload, __unused NSError *error) {
			void (^answer)(void) = ^{ Page later = weakPage; if (later) Paused(later, payload); };
			if (NSThread.isMainThread) answer(); else dispatch_async(dispatch_get_main_queue(), answer);
		}];
		if (!watching) return Log(@"the engine gave no subscription; a tab loads everything");
		objc_setAssociatedObject(page, &kWatched, watching, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	void (^done)(NSString *, NSError *) = ^(__unused NSString *result, NSError *error) {
		if (error) Log([@"the engine refused: " stringByAppendingString:error.localizedDescription]);
	};
	// navigator.connection.saveData, and "Save-Data: on" with what a page asks for.
	[tools execute:Command(@"Emulation", @"setDataSaverOverride", level == ArcModDataNormal ? @{} : @{@"dataSaverEnabled": @YES}) completion:done error:NULL];
	NSArray *patterns = ArcModSetHeldPatterns(tools, HeldPatterns(level));
	[tools execute:patterns.count ? Command(@"Fetch", @"enable", @{@"patterns": patterns}) : Command(@"Fetch", @"disable", @{}) completion:done error:NULL];
}

typedef id (*InitWithContents)(id __attribute__((ns_consumed)), SEL, const void *) __attribute__((ns_returns_retained));
static InitWithContents gInit;
static id Init(id __attribute__((ns_consumed)) self, SEL command, const void *contents) __attribute__((ns_returns_retained));
static id Init(id __attribute__((ns_consumed)) self, SEL command, const void *contents) {
	id page = gInit(self, command, contents);
	if (page && NSThread.isMainThread) {
		[gPages addObject:page];
		__weak id weakPage = page;
		if (ArcModCurrentDataLevel() != ArcModDataNormal) dispatch_async(dispatch_get_main_queue(), ^{ id later = weakPage; if (later) Apply(later); });
	}
	return page;
}

// Arc says how a tab is to be made with one of these. Its own "let it play" for a tab goes before ours.
typedef id (*ConfigurationInit)(id __attribute__((ns_consumed)), SEL) __attribute__((ns_returns_retained));
static ConfigurationInit gConfigurationInit;
static void SetAutoplayOff(id configuration, BOOL off) { ((void (*)(id, SEL, BOOL))objc_msgSend)(configuration, NSSelectorFromString(@"setDisallowAutoplay:"), off); }
static id InitConfiguration(id __attribute__((ns_consumed)) self, SEL command) __attribute__((ns_returns_retained));
static id InitConfiguration(id __attribute__((ns_consumed)) self, SEL command) {
	id configuration = gConfigurationInit(self, command);
	if (configuration && ArcModCurrentDataLevel() != ArcModDataNormal) SetAutoplayOff(configuration, YES);
	return configuration;
}
static void (*gForceAutoplay)(id, SEL, BOOL);
static void ForceAutoplay(id self, SEL command, BOOL force) {
	if (force && ArcModCurrentDataLevel() != ArcModDataNormal) SetAutoplayOff(self, NO);
	gForceAutoplay(self, command, force);
}

#pragma mark - The menu

@interface ArcModDataMenu : NSObject <NSMenuDelegate, NSMenuItemValidation>
@end
static ArcModDataMenu *gMenu;
static const NSInteger kLineTag = 90;
static void Refresh(void);
static Page PageInFront(void) { return ArcModPageInFront(NSApp.mainWindow ?: NSApp.keyWindow); }

@implementation ArcModDataMenu
- (void)menuNeedsUpdate:(NSMenu *)menu {
	Page page = PageInFront();
	double here = page && !LoadsAll(page) && ArcModCurrentDataLevel() != ArcModDataNormal ? CountOf(page).saved : 0;
	NSDate *since = [NSUserDefaults.standardUserDefaults objectForKey:kSince] ?: NSDate.date;
	NSMutableArray *lines = [NSMutableArray new];
	if (here > 0) [lines addObject:[NSString stringWithFormat:@"About %@ Less on This Page", Amount(here)]];
	if (gSaved > 0) [lines addObject:[NSString stringWithFormat:@"About %@ Less Since %@", Amount(gSaved), [NSDateFormatter localizedStringFromDate:since dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle]]];
	for (NSMenuItem *item in [menu.itemArray copy]) if (item.tag == kLineTag) [menu removeItem:item];
	if (lines.count) [lines addObject:@""];
	for (NSString *line in lines.reverseObjectEnumerator) {
		NSMenuItem *item = line.length ? [[NSMenuItem alloc] initWithTitle:line action:nil keyEquivalent:@""] : NSMenuItem.separatorItem;
		item.tag = kLineTag;
		[menu insertItem:item atIndex:0];
	}
}
- (void)choose:(NSMenuItem *)sender { ArcModSetDataLevel(sender.tag); }
- (void)loadEverything:(__unused id)sender {
	Page page = PageInFront();
	NSString *host = HostOf(page);
	if (!host) return;
	NSMutableArray *sites = [FullSites() mutableCopy];
	if ([sites containsObject:host]) [sites removeObject:host]; else [sites addObject:host];
	[NSUserDefaults.standardUserDefaults setObject:sites forKey:kSites];
	Refresh();
	if ([page respondsToSelector:@selector(reload)]) [page reload];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
	if (item.action == @selector(choose:)) {
		item.state = item.tag == ArcModCurrentDataLevel();
		return YES;
	}
	Page page = PageInFront();
	NSString *host = HostOf(page);
	item.title = host ? [NSString stringWithFormat:@"Load Everything on %@", host] : @"Load Everything on This Site";
	item.state = LoadsAll(page);
	return host && ArcModCurrentDataLevel() != ArcModDataNormal && !ArcModWebKitPage(page);
}
@end

NSMenu *ArcModLowDataMenu(void) {
	if (!gMenu) gMenu = [ArcModDataMenu new];
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Low Data Mode"];
	menu.delegate = gMenu;
	NSArray *titles = @[@"Off", @"Low: No Ads, Trackers, Web Fonts or Autoplay", @"Ultra Low: No Pictures or Video Either"];
	for (NSInteger level = ArcModDataNormal; level <= ArcModDataUltra; level++) {
		NSMenuItem *item = [menu addItemWithTitle:titles[level] action:@selector(choose:) keyEquivalent:@""];
		item.target = gMenu;
		item.tag = level;
	}
	[menu addItem:NSMenuItem.separatorItem];
	[menu addItemWithTitle:@"Load Everything on This Site" action:@selector(loadEverything:) keyEquivalent:@""].target = gMenu;
	return menu;
}

#pragma mark - The note in the address bar

// How much all pages went without so far: an arrow down and "1.1 MB" (AddressNote.m), in yellow. Before anything was held back it says which mode is on. Its tip has this page's share.
static NSString *const kNote = @"ArcModDataNote";

static void Show(NSWindow *window) {
	if (![NSStringFromClass(window.class) isEqualToString:@"Arc.BrowserWindow"]) return;
	ArcModDataLevel level = ArcModCurrentDataLevel();
	if (level == ArcModDataNormal) {
		ArcModRemoveAddressNote(window, kNote);
		return;
	}
	if (!window.visible || window.miniaturized) return;
	ArcModAddressNote *note = ArcModAddressNoteIn(window, kNote);
	if (!note) return;
	note.yellow = YES;
	note.symbol = @"arrow.down";
	note.pressed = ^(NSView *view) { [ArcModLowDataMenu() popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, view.flipped ? NSMaxY(view.bounds) + 6 : -6) inView:view]; };
	Page page = ArcModPageInFront(window);
	BOOL webkit = page && ArcModWebKitPage(page), full = webkit || LoadsAll(page);
	ArcModDataCount *count = page && !full ? CountOf(page) : nil;
	NSString *name = level == ArcModDataLow ? @"Low data" : @"Ultra low data";
	NSString *text = full ? @"Full data" : gSaved >= 1e3 ? Amount(gSaved) : level == ArcModDataLow ? @"Low data" : @"Ultra low";
	if (![note.text isEqual:text]) note.text = text;
	NSString *more = webkit ? [name stringByAppendingString:@" is on, but this site plays in WebKit, which loads everything"] : full ? [name stringByAppendingString:@" is on, but this site loads everything"]
		: gSaved < 1e3 ? [name stringByAppendingString:@" is on"] : [NSString stringWithFormat:@"%@: about %@ less so far%@", name, Amount(gSaved),
			count.held ? [NSString stringWithFormat:@". This page went without %ld %@, about %@", (long)count.held, count.held == 1 ? @"file" : @"files", Amount(count.saved)] : @""];
	if (![note.toolTip isEqual:more]) note.toolTip = note.accessibilityLabel = more;
	ArcModFitAddressNotes(window);
}

static NSTimer *gTimer;
static void Refresh(void) {
	for (NSWindow *window in NSApp.windows) Show(window);
	// Which tab is in front has no event to listen for here. It's only looked at while the mode is on.
	if (ArcModCurrentDataLevel() == ArcModDataNormal) { [gTimer invalidate]; gTimer = nil; }
	else if (!gTimer) {
		gTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(__unused NSTimer *timer) {
			if (!NSApp.hidden) for (NSWindow *window in NSApp.windows) Show(window);
			static int beats;
			if (++beats % 30 == 0) KeepTotal();
		}];
		gTimer.tolerance = 0.3;
	}
}

void ArcModSetDataLevel(ArcModDataLevel level) {
	if (level == ArcModCurrentDataLevel()) return;
	[NSUserDefaults.standardUserDefaults setInteger:level forKey:kLevel];
	Log(level == ArcModDataNormal ? @"off" : level == ArcModDataLow ? @"low" : @"ultra low");
	for (Page page in gPages.allObjects) Apply(page); // from each page's next load on; what's there stays
	Refresh();
	for (void (^changed)(void) in gWatchers) changed();
}

void ArcModInstallLowData(void) {
	Class contents = NSClassFromString(@"ArcWebContents"), tools = NSClassFromString(@"ArcWebContentsDevTools"), configuration = NSClassFromString(@"ArcWebContentsConfiguration");
	Method method = class_getInstanceMethod(contents, NSSelectorFromString(@"initWithWebContents:"));
	for (NSString *name in @[@"devTools", @"url", @"isLoading"]) if (![contents instancesRespondToSelector:NSSelectorFromString(name)]) method = NULL;
	if (!method || ![tools instancesRespondToSelector:@selector(execute:completion:error:)] || ![tools instancesRespondToSelector:@selector(subscribe:autoEnable:notification:)])
		return Log(@"the engine isn't the expected one; there's no low data mode");
	gAvailable = YES;
	gSaved = [NSUserDefaults.standardUserDefaults doubleForKey:kSaved];
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { KeepTotal(); }];
	gPages = [NSHashTable weakObjectsHashTable];
	gInit = (InitWithContents)method_setImplementation(method, (IMP)Init);
	Method init = class_getInstanceMethod(configuration, @selector(init)), force = class_getInstanceMethod(configuration, NSSelectorFromString(@"setForceAllowAutoplay:"));
	if (init && force && [configuration instancesRespondToSelector:NSSelectorFromString(@"setDisallowAutoplay:")]) {
		gConfigurationInit = (ConfigurationInit)method_getImplementation(init);
		if (!class_addMethod(configuration, @selector(init), (IMP)InitConfiguration, method_getTypeEncoding(init))) method_setImplementation(init, (IMP)InitConfiguration);
		gForceAutoplay = (void (*)(id, SEL, BOOL))method_setImplementation(force, (IMP)ForceAutoplay);
	} else Log(@"the engine has no switch for autoplay; videos start as they did");
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { Refresh(); }];
	[NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeMainNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { Show(note.object); }];
}
