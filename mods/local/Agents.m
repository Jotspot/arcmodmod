#import "Agents.h"
#import "AgentProcesses.h"
#import "AgentSidebar.h"
#import "ThemeRoom.h"
#import "AgentsFiles.h"
#import "TidyTabs.h"
#import "Log.h"
#import "SafariStreaming.h"
#import <PDFKit/PDFKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UserNotifications/UserNotifications.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// The chat and what the agent does are JavaScript (agents/, bundled by tools/agents-files.ts), in one web view that can load nothing from the
// web. It asks for things by message; this file answers for tabs, pages and the panel, and AgentProcesses.m for the CLIs, files and tools.
//
// A page is reached through its own DevTools, in the engine, as in BrowseForMe.m. Nothing listens on the network for it.

NSString *const ArcModAgentsKey = @"ArcModAgents";
static NSString *const kSettingsKey = @"ArcModAgentsSettings", *const kScheme = @"arcmod-agents";
static const CGFloat kGap = 6, kLeast = 520, kPage = 360, kBoxRound = 26;

typedef void (^Reply)(id value, NSString *error);

@protocol ArcModAgentTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification;
@end
@protocol ArcModAgentContents <NSObject>
- (id<ArcModAgentTools>)devTools;
- (NSView *)nativeView;
- (NSURL *)url;
- (NSString *)title;
- (BOOL)isLoading;
- (NSImage *)favicon;
- (void)focusPage;
@end
typedef id<ArcModAgentContents> Page;

@interface ArcModAgentCommand : NSObject
@property (nonatomic, copy) NSString *domain, *name, *params;
@end
@implementation ArcModAgentCommand
@end

static void Log(NSString *text) { ArcModLogLine(@"agents", text); }
static NSString *JSON(id value) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed | NSJSONWritingSortedKeys error:NULL];
	return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"null";
}
static id Parsed(NSString *json) { return json ? [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingFragmentsAllowed error:NULL] : nil; }
static NSString *Text(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
static double Number(id value) { return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0; }

BOOL ArcModAgentsOn(void) { return ArcModAgentsAvailable() && [NSUserDefaults.standardUserDefaults boolForKey:ArcModAgentsKey]; }
BOOL ArcModAgentsAvailable(void) {
	if (@available(macOS 14.5, *)) {} else return NO; // what the chat is drawn with
	Class contents = NSClassFromString(@"ArcWebContents"), tools = NSClassFromString(@"ArcWebContentsDevTools");
	for (NSString *name in @[@"devTools", @"nativeView", @"url", @"title", @"isLoading", @"favicon", @"focusPage", @"initWithWebContents:"])
		if (![contents instancesRespondToSelector:NSSelectorFromString(name)]) return NO;
	return [tools instancesRespondToSelector:@selector(execute:completion:error:)] && [tools instancesRespondToSelector:@selector(subscribe:autoEnable:notification:)];
}

#pragma mark - Pages

static NSHashTable *gPages;
static char kNumber, kWatched, kItem;

typedef id (*InitWithContents)(id __attribute__((ns_consumed)), SEL, const void *) __attribute__((ns_returns_retained));
static InitWithContents gInit;
static id Init(id __attribute__((ns_consumed)) self, SEL command, const void *contents) __attribute__((ns_returns_retained));
static id Init(id __attribute__((ns_consumed)) self, SEL command, const void *contents) {
	id page = gInit(self, command, contents);
	if (page && NSThread.isMainThread) [gPages addObject:page];
	return page;
}

static NSNumber *NumberOf(Page page) {
	static NSInteger last;
	NSNumber *number = objc_getAssociatedObject(page, &kNumber);
	if (!number) objc_setAssociatedObject(page, &kNumber, number = @(++last), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return number;
}
static Page PageOf(id number) {
	for (Page page in gPages) if ([NumberOf(page) isEqual:number]) return page;
	return nil;
}
// Nothing in an incognito window is ever read or kept.
static BOOL IsPrivate(Page page) {
	SEL context = NSSelectorFromString(@"arcmodBrowserContext"), identifier = NSSelectorFromString(@"id"), incognito = NSSelectorFromString(@"isIncognito");
	if (![page respondsToSelector:context]) return YES;
	id owner = ((id (*)(id, SEL))objc_msgSend)(page, context);
	id about = [owner respondsToSelector:identifier] ? ((id (*)(id, SEL))objc_msgSend)(owner, identifier) : nil;
	return ![about respondsToSelector:incognito] || ((BOOL (*)(id, SEL))objc_msgSend)(about, incognito);
}
static NSString *AddressOf(Page page) {
	NSURL *url = [page url];
	NSString *address = [url isKindOfClass:NSURL.class] ? url.absoluteString : @"";
	return [address hasPrefix:@"about:blank"] ? @"about:blank" : address;
}
// A site shown by WebKit has its page there, which DevTools can't see.
static BOOL IsOurs(Page page) {
	NSString *address = AddressOf(page);
	for (NSString *start in @[@"https:", @"http:", @"file:", @"about:blank"]) if ([address hasPrefix:start]) return !IsPrivate(page) && !ArcModWebKitPage(page);
	return NO;
}

static void Send(Page page, NSString *method, NSDictionary *params, NSTimeInterval patience, void (^then)(NSString *result, NSString *error)) {
	NSArray<NSString *> *parts = [method componentsSeparatedByString:@"."];
	if (!page || !IsOurs(page)) return then(nil, @"The tab was closed, or its page can't be used.");
	if (parts.count != 2) return then(nil, @"Unknown.");
	ArcModAgentCommand *command = [ArcModAgentCommand new];
	command.domain = parts[0], command.name = parts[1], command.params = JSON(params);
	__block BOOL over = NO;
	void (^once)(NSString *, NSString *) = ^(NSString *result, NSString *error) {
		if (over) return;
		over = YES;
		then(result, error);
	};
	NSError *problem = nil;
	BOOL sent = [[page devTools] execute:command completion:^(NSString *result, NSError *error) {
		id said = Parsed(error.localizedDescription);
		NSString *words = !error ? nil : [said isKindOfClass:NSDictionary.class] ? Text(said[@"message"]) : error.localizedDescription;
		dispatch_async(dispatch_get_main_queue(), ^{ once(result ?: @"{}", words); });
	} error:&problem];
	if (!sent) return once(nil, problem.localizedDescription ?: @"The page can't be reached.");
	// A page that goes away meanwhile never answers.
	if (patience > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(patience * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ once(nil, @"The page didn't answer."); });
}

#pragma mark - The panel

// Arc's own Edit menu speaks to its pages, so these go to the chat directly. nil: to whatever has the keyboard.
static BOOL Edit(NSEvent *event, id to) {
	NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
	NSString *key = event.charactersIgnoringModifiers.lowercaseString;
	SEL action = NULL;
	if (flags == NSEventModifierFlagCommand) {
		if ([key isEqual:@"c"]) action = @selector(copy:);
		else if ([key isEqual:@"v"]) action = @selector(paste:);
		else if ([key isEqual:@"x"]) action = @selector(cut:);
		else if ([key isEqual:@"a"]) action = @selector(selectAll:);
		else if ([key isEqual:@"z"]) action = NSSelectorFromString(@"undo:");
	} else if (flags == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && [key isEqual:@"z"]) action = NSSelectorFromString(@"redo:");
	return action && [NSApp sendAction:action to:to from:nil];
}

@interface ArcModAgentPanel : NSPanel
@end
@implementation ArcModAgentPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (BOOL)performKeyEquivalent:(NSEvent *)event { return Edit(event, nil) || [super performKeyEquivalent:event]; }
@end

// The chat inside Arc's window: a card like the page's own, in the frame that Arc draws around it.
@interface ArcModAgentCard : NSView
@end
@implementation ArcModAgentCard
- (BOOL)mouseDownCanMoveWindow { return NO; }
@end

@interface ArcModAgents : NSObject <WKScriptMessageHandlerWithReply, WKURLSchemeHandler, WKNavigationDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, readonly) NSString *mode;
@property (nonatomic, readonly) Page front;
- (void)whenReady:(dispatch_block_t)run;
- (void)tell:(NSString *)name data:(NSDictionary *)data;
- (void)press:(NSString *)name;
- (BOOL)isArmed:(NSString *)name;
- (BOOL)isPanel:(NSWindow *)window;
- (BOOL)isInside:(NSResponder *)focused;
- (void)windowChanged:(NSWindow *)window;
- (void)windowCloses:(NSWindow *)window;
- (void)look;
- (void)pace;
- (void)stop;
- (void)unload;
- (void)showSettings;
- (BOOL)closesSettings:(NSWindow *)window;
@end

static ArcModAgents *gAgents;
static __weak NSWindow *gBrowser; // the browser window the user is in, or was in last
static BOOL IsBrowser(NSWindow *window) { return [NSStringFromClass(window.class) hasSuffix:@"BrowserWindow"]; }

@implementation ArcModAgents {
	WKWebView *_web;
	ArcModAgentPanel *_panel;
	ArcModAgentProcesses *_processes;
	NSTimer *_timer;
	NSString *_said, *_mode;
	NSMutableArray<dispatch_block_t> *_whenReady;
	BOOL _ready;
	NSMutableDictionary<NSString *, id> *_keys;
	NSCache<NSString *, NSData *> *_icons;
	__weak NSWindow *_home;            // the window the panel stands beside or over
	NSRect _before, _made;             // that window's frame before it made room, and the one it was given
	CGFloat _width, _height;
	NSNumber *_chosen;
	NSArray<NSDictionary *> *_tasks;   // as stage.mjs told them last
	NSDate *_listed;                   // when Arc was last asked which of its tabs is which
	NSSet<NSString *> *_pinned;        // those of the agents' tabs that the user has pinned since
	NSDate *_pinnedAt;
	ArcModAgentCard *_card;
	NSArray<NSLayoutConstraint *> *_fits; // the card's width, right, top and bottom
	NSLayoutConstraint *_edge;         // Arc's own: how far the page is from the window's right side
	CGFloat _arcs, _taken;             // what Arc wants that to be, and what the chat takes from it
	BOOL _setting;
	NSView *_stage, *_glass;           // what holds the web view, and Liquid Glass behind it (macOS 26)
	NSSize _box;                       // the ⌘J box in its panel, which has room around it for the shadow
	NSWindow *_settings;
	WKWebView *_settingsWeb;
}

- (instancetype)init {
	if (!(self = [super init])) return nil;
	_mode = @"none", _keys = [NSMutableDictionary new], _whenReady = [NSMutableArray new], _icons = [NSCache new];
	return self;
}

static NSString *Folder(void) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	return [[support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"] stringByAppendingPathComponent:@"ArcMod Agents"];
}

// The system's own glass, where it has it and the user hasn't asked for less transparency. An early macOS 26 has the view without its setters.
static BOOL HasGlass(void) {
	Class glass = NSClassFromString(@"NSGlassEffectView");
	return [glass instancesRespondToSelector:NSSelectorFromString(@"setCornerRadius:")] && [glass instancesRespondToSelector:NSSelectorFromString(@"setStyle:")]
		&& !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
}
// The web view in the chat's card or in the panel, on glass. The page itself only tints it.
- (void)put:(NSView *)view on:(NSView *)ground {
	if (HasGlass() && !_glass) _glass = [[NSClassFromString(@"NSGlassEffectView") alloc] initWithFrame:ground.bounds];
	for (NSView *each in _glass ? @[_glass, view] : @[view]) {
		each.frame = ground.bounds, each.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[ground addSubview:each];
	}
}
- (void)putInPanel {
	_stage.frame = _panel.contentView.bounds, _stage.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[_panel.contentView addSubview:_stage];
	[self put:_web on:_stage];
}
- (void)round:(CGFloat)radius { if (_glass) [_glass setValue:@(radius) forKey:@"cornerRadius"]; }

- (void)load {
	if (_web) return;
	__weak typeof(self) weakSelf = self;
	_processes = [[ArcModAgentProcesses alloc] initWithFolder:Folder() event:^(NSString *name, NSDictionary *data) { [weakSelf tell:name data:data]; }];
	WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
	configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
	[configuration setURLSchemeHandler:self forURLScheme:kScheme];
	[configuration.userContentController addScriptMessageHandlerWithReply:self contentWorld:WKContentWorld.pageWorld name:@"arcmod"];
	if (HasGlass()) [configuration.userContentController addUserScript:[[WKUserScript alloc] initWithSource:@"document.documentElement.classList.add('za-glass')" injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
	// A task goes on while the panel is closed.
	if (@available(macOS 14.0, *)) configuration.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicyNone;
	_web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 380, 600) configuration:configuration];
	_web.navigationDelegate = self;
	[_web setValue:@NO forKey:@"drawsBackground"];
	_panel = [[ArcModAgentPanel alloc] initWithContentRect:_web.frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
	_panel.opaque = NO, _panel.backgroundColor = NSColor.clearColor, _panel.hasShadow = NO;
	_panel.releasedWhenClosed = NO, _panel.hidesOnDeactivate = NO, _panel.title = @"Agent Chat";
	_panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
	_stage = [NSView new], _stage.wantsLayer = YES;
	_panel.contentView = [NSView new], _panel.contentView.wantsLayer = YES;
	[self putInPanel];
	[_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[kScheme stringByAppendingString:@"://app/"]]]];
	[self pace];
}

- (void)unload {
	[_processes stop];
	[_settings close];
	_mode = @"none";
	[self place:NO];
	_tasks = nil;
	[self showTasks];
	[_web.configuration.userContentController removeAllScriptMessageHandlers];
	_web = nil, _panel = nil, _stage = _glass = nil, _processes = nil, _ready = NO, _said = nil;
	[_whenReady removeAllObjects], [_keys removeAllObjects];
	[self pace];
}

- (void)whenReady:(dispatch_block_t)run {
	[self load];
	if (_ready) run();
	else [_whenReady addObject:[run copy]];
}

- (void)tell:(NSString *)name data:(NSDictionary *)data {
	Tell(_web, name, data);
}
static void Tell(WKWebView *web, NSString *name, NSDictionary *data) {
	[web callAsyncJavaScript:@"arcmodEvent(name, data)" arguments:@{@"name": name, @"data": data} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}

#pragma mark The settings' window

- (void)showSettings {
	if (!_settings) {
		WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
		configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
		[configuration setURLSchemeHandler:self forURLScheme:kScheme];
		[configuration.userContentController addScriptMessageHandlerWithReply:self contentWorld:WKContentWorld.pageWorld name:@"arcmod"];
		_settingsWeb = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 560, 640) configuration:configuration];
		_settingsWeb.navigationDelegate = self;
		[_settingsWeb setValue:@NO forKey:@"drawsBackground"];
		_settings = [[NSWindow alloc] initWithContentRect:_settingsWeb.frame styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
		_settings.title = @"Agent Settings", _settings.releasedWhenClosed = NO, _settings.contentView = _settingsWeb;
		_settings.contentMinSize = NSMakeSize(440, 320), _settings.appearance = [self look:nil];
		_settings.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
		[_settingsWeb loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[kScheme stringByAppendingString:@"://app/settings"]]]];
		[_settings center];
	}
	[_settings makeKeyAndOrderFront:nil];
}
- (BOOL)closesSettings:(NSWindow *)window {
	if (!window || window != _settings) return NO;
	[_settings close];
	return YES;
}
- (void)dropSettings {
	[_settingsWeb.configuration.userContentController removeAllScriptMessageHandlers];
	_settings = nil, _settingsWeb = nil;
}
// What the user chose for the chat: as the Mac is, or always light or dark.
- (NSAppearance *)look:(NSString *)wanted {
	wanted = wanted ?: Text([NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey][@"agents.look"]);
	return [wanted isEqual:@"light"] ? [NSAppearance appearanceNamed:NSAppearanceNameAqua] : [wanted isEqual:@"dark"] ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : NSApp.effectiveAppearance;
}
- (void)wear {
	NSAppearance *look = [self look:nil];
	for (id each in @[_card ?: NSNull.null, _panel ?: NSNull.null, _settings ?: NSNull.null])
		if (each != NSNull.null && ![[each appearance].name isEqual:look.name]) [each setAppearance:look];
	// Less transparency can be asked for meanwhile.
	BOOL glass = HasGlass();
	if (!_glass || _glass.hidden == !glass) return;
	_glass.hidden = !glass;
	[self tell:@"theme" data:@{@"glass": @(glass)}];
}

- (void)press:(NSString *)name { [self whenReady:^{ [self look]; [self tell:name data:@{}]; }]; }
- (BOOL)isArmed:(NSString *)name { return _web && [_keys[name] isEqual:@YES]; }
- (NSString *)mode { return _mode; }
- (BOOL)isPanel:(NSWindow *)window { return window && window == _panel; }
- (BOOL)isInside:(NSResponder *)focused { return _card.superview && [focused isKindOfClass:NSView.class] && [(NSView *)focused isDescendantOf:_card]; }
- (void)stop { [_processes stop]; }

#pragma mark What it loads

- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
	NSURL *url = task.request.URL;
	NSData *data = nil;
	NSString *type = @"text/plain";
#define FILE(name) [NSData dataWithBytesNoCopy:(void *)kAgents_##name length:sizeof kAgents_##name freeWhenDone:NO]
	if ([url.path isEqual:@"/"] || !url.path.length || [url.path isEqual:@"/settings"]) data = FILE(html), type = @"text/html; charset=utf-8";
	else if ([url.path isEqual:@"/app.js"]) data = FILE(app), type = @"text/javascript; charset=utf-8";
	else if ([url.path isEqual:@"/app.css"]) data = FILE(style), type = @"text/css; charset=utf-8";
	else if ([url.path isEqual:@"/icon"]) data = [self iconOf:[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems.firstObject.value], type = @"image/png";
	NSDictionary *headers = @{@"Content-Type": type, @"Cache-Control": @"no-store",
		@"Content-Security-Policy": @"default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'none'"};
	[task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:url statusCode:data ? 200 : 404 HTTPVersion:@"HTTP/1.1" headerFields:headers]];
	[task didReceiveData:data ?: NSData.data];
	[task didFinish];
}
- (void)webView:(__unused WKWebView *)web stopURLSchemeTask:(__unused id<WKURLSchemeTask>)task {}
- (void)webView:(__unused WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
	decide([action.request.URL.scheme isEqual:kScheme] ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
	if (web == _settingsWeb) return [_settings close];
	Log(@"the chat's process ended; it starts anew when it's next opened");
	[self unload];
}

// A site's icon as its page has it. Asking the site for one would tell it something.
- (NSData *)iconOf:(NSString *)address {
	NSString *host = [NSURL URLWithString:address ?: @""].host ?: @"";
	for (Page page in gPages) {
		NSURL *url = [page url];
		if (!host.length || ![url isKindOfClass:NSURL.class] || ![url.host isEqual:host] || IsPrivate(page)) continue;
		NSImage *icon = [page favicon];
		NSData *data = icon ? PNG(icon) : nil;
		if (!data) continue;
		[_icons setObject:data forKey:host];
		return data;
	}
	return [_icons objectForKey:host] ?: PNG([NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil]);
}
static NSData *PNG(NSImage *image) {
	NSBitmapImageRep *drawn = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:drawn];
	[NSGraphicsContext saveGraphicsState];
	NSGraphicsContext.currentContext = context;
	CGFloat scale = MIN(32 / MAX(image.size.width, 1), 32 / MAX(image.size.height, 1)), wide = image.size.width * scale, tall = image.size.height * scale;
	NSRect place = NSMakeRect((32 - wide) / 2, (32 - tall) / 2, wide, tall);
	[image drawInRect:place fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
	if (image.template) {
		[NSColor.systemGrayColor set];
		NSRectFillUsingOperation(NSMakeRect(0, 0, 32, 32), NSCompositingOperationSourceIn);
	}
	[NSGraphicsContext restoreGraphicsState];
	return [drawn representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

#pragma mark What it asks

// What's saved, and who answers until the user chooses: someone who only has Codex shouldn't be told that Claude Code is missing.
static NSDictionary<NSString *, NSString *> *Ranking(void) {
	NSMutableArray<NSString *> *on = [NSMutableArray new], *off = [NSMutableArray new];
	for (NSString *agent in ArcModAgentOrder()) [ArcModAgentOn(agent) ? on : off addObject:agent];
	// With all of them off, Max's features rest, but ⌘J has a switch of its own.
	if (!on.count) on = off, off = [NSMutableArray new];
	NSString *first = on.firstObject;
	for (NSString *agent in on) if (ArcModAgentInstalled(agent)) { first = agent; break; }
	return @{@"agents.provider.usual": first, @"agents.provider.off": [off componentsJoinedByString:@","]};
}
static NSDictionary *Settings(void) {
	NSMutableDictionary *settings = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey] mutableCopy] ?: [NSMutableDictionary new];
	[settings addEntriesFromDictionary:Ranking()];
	return settings;
}

// The order or a switch in Settings → Max changed. A new first one there takes over from what was chosen in the chat.
static void Ranked(BOOL newFirst) {
	NSMutableDictionary *changed = [Ranking() mutableCopy];
	if (newFirst) {
		NSMutableDictionary *settings = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey] mutableCopy];
		[settings removeObjectForKey:@"agents.provider"];
		if (settings) [NSUserDefaults.standardUserDefaults setObject:settings forKey:kSettingsKey];
		changed[@"agents.provider"] = @"auto";
	}
	for (NSString *name in changed) {
		if (gAgents && gAgents->_ready) Tell(gAgents->_web, @"setting", @{@"name": name, @"value": changed[name]});
		if (gAgents && gAgents->_settingsWeb) Tell(gAgents->_settingsWeb, @"setting", @{@"name": name, @"value": changed[name]});
	}
}

- (void)userContentController:(__unused WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id, NSString *))handler {
	NSDictionary *body = message.body;
	if (!message.frameInfo.mainFrame || ![message.frameInfo.securityOrigin.protocol isEqual:kScheme] || ![body isKindOfClass:NSDictionary.class]) return handler(nil, @"No.");
	NSDictionary *data = [body[@"data"] isKindOfClass:NSDictionary.class] ? body[@"data"] : @{};
	// The settings' window asks for two things only.
	if (message.webView == _settingsWeb) {
		NSString *name = Text(body[@"name"]);
		if ([name isEqual:@"settings.begin"]) return handler(@{@"value": Settings()}, nil);
		if ([name isEqual:@"setting"]) [self keep:data from:_settingsWeb];
		return handler(@{}, nil);
	}
	[self run:Text(body[@"name"]) data:data reply:^(id value, NSString *error) { handler(error ? @{@"error": error} : value ? @{@"value": value} : @{}, nil); }];
}

- (void)run:(NSString *)name data:(NSDictionary *)data reply:(Reply)reply {
	if ([_processes run:name data:data reply:reply]) return [self pace];
	Page page = PageOf(data[@"page"]);
	if ([name isEqual:@"page.send"]) {
		NSString *method = Text(data[@"method"]);
		// Some wait for the user to press something in the page.
		NSTimeInterval patience = [method isEqual:@"Runtime.evaluate"] ? 0 : 25;
		return Send(page, method, [data[@"params"] isKindOfClass:NSDictionary.class] ? data[@"params"] : @{}, patience, reply);
	}
	if ([name isEqual:@"page.open"]) return [self open:PageOf(data[@"beside"]) reply:reply];
	if ([name isEqual:@"page.close"]) {
		// As the user would, so that Arc puts it away properly; the engine's own way for one that isn't known.
		id tab = page ? [self tabWithItem:objc_getAssociatedObject(page, &kItem)] : nil;
		if (!tab) return [self target:page command:@"closeTarget" reply:reply];
		((void (*)(id, SEL, id))objc_msgSend)(tab, @selector(close:), [NSScriptCommand new]);
		return reply(@YES, nil);
	}
	if ([name isEqual:@"page.show"]) return [self target:page command:@"activateTarget" reply:reply];
	if ([name isEqual:@"nap"]) {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(60000, Number(data[@"ms"])) * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{ reply(nil, nil); });
		return;
	}
	if ([name isEqual:@"google.export"]) return [self export:data[@"url"] page:page reply:reply];
	if ([name isEqual:@"pdf.text"]) return [self readPDF:Text(data[@"data"]) reply:reply];
	if ([name isEqual:@"menu"]) return [self showMenu:data page:page reply:reply];
	if ([name isEqual:@"begin"]) return reply(@{
		@"folder": _processes.folder, @"settings": Settings(),
		@"pageScript": [[NSString alloc] initWithBytes:kAgents_page length:sizeof kAgents_page encoding:NSUTF8StringEncoding],
		@"pages": [self pages], @"accent": Accent()}, nil);
	if ([name isEqual:@"sidebar"]) return reply([self sidebar], nil);

	if ([name isEqual:@"ready"]) {
		_ready = YES;
		Log(@"ready");
		NSArray<dispatch_block_t> *waiting = [_whenReady copy];
		[_whenReady removeAllObjects];
		for (dispatch_block_t each in waiting) each();
	} else if ([name isEqual:@"failed"]) Log(@"it didn't start");
	else if ([name isEqual:@"log"]) Log(Text(data[@"text"]));
	else if ([name isEqual:@"setting"]) [self keep:data from:_web];
	else if ([name isEqual:@"settings"]) [self showSettings];
	else if ([name isEqual:@"keys"]) [_keys addEntriesFromDictionary:data];
	else if ([name isEqual:@"page.watch"]) [self watch:page];
	else if ([name isEqual:@"tasks"]) {
		_tasks = [data[@"tasks"] isKindOfClass:NSArray.class] ? data[@"tasks"] : nil;
		[self showTasks], [self pace];
	}
	else if ([name isEqual:@"panel"]) {
		_mode = Text(data[@"mode"]), _width = Number(data[@"width"]), _height = Number(data[@"height"]);
		_box = NSMakeSize(Number(data[@"boxWidth"]), Number(data[@"boxHeight"]));
		[self place:[data[@"focus"] isEqual:@YES]];
	} else if ([name isEqual:@"panel.leave"]) {
		NSWindow *home = _home ?: gBrowser;
		if (NSApp.active) [home makeKeyWindow];
		Page front = home ? ArcModPageInFront(home) : nil;
		if (NSApp.active) [front focusPage];
	} else if ([name isEqual:@"copy"]) {
		[NSPasteboard.generalPasteboard clearContents];
		[NSPasteboard.generalPasteboard setString:Text(data[@"text"]) forType:NSPasteboardTypeString];
	} else if ([name isEqual:@"mailto"]) {
		NSURL *url = [NSURL URLWithString:Text(data[@"url"])];
		if ([url.scheme isEqual:@"mailto"]) [NSWorkspace.sharedWorkspace openURL:url];
	} else if ([name isEqual:@"notify"]) [self notify:Text(data[@"title"]) text:Text(data[@"text"])];
	else return reply(nil, @"Unknown.");
	reply(nil, nil);
}

- (void)keep:(NSDictionary *)data from:(WKWebView *)web {
	NSString *name = Text(data[@"name"]);
	if (!name.length || !([data[@"value"] isKindOfClass:NSString.class] || [data[@"value"] isKindOfClass:NSNumber.class])) return;
	NSMutableDictionary *settings = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey] mutableCopy] ?: [NSMutableDictionary new];
	settings[name] = data[@"value"];
	[NSUserDefaults.standardUserDefaults setObject:settings forKey:kSettingsKey];
	WKWebView *other = web == _web ? _settingsWeb : _ready ? _web : nil;
	if (other) Tell(other, @"setting", @{@"name": name, @"value": data[@"value"]});
	if ([name isEqual:@"agents.look"]) [self wear];
}

static NSString *Accent(void) {
	NSColor *color = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	return color ? [NSString stringWithFormat:@"rgb(%.0f %.0f %.0f)", color.redComponent * 255, color.greenComponent * 255, color.blueComponent * 255] : @"";
}

- (void)notify:(NSString *)title text:(NSString *)text {
	UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
	[center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL allowed, __unused NSError *error) {
		if (!allowed) return;
		UNMutableNotificationContent *content = [UNMutableNotificationContent new];
		content.title = title, content.body = text;
		[center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil] withCompletionHandler:nil];
	}];
}

- (void)showMenu:(NSDictionary *)data page:(Page)page reply:(Reply)reply {
	NSMenu *menu = [NSMenu new];
	menu.autoenablesItems = NO;
	for (NSDictionary *group in data[@"groups"]) {
		if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
		if (Text(group[@"name"]).length) [menu addItemWithTitle:group[@"name"] action:nil keyEquivalent:@""].enabled = NO;
		for (NSDictionary *about in group[@"items"]) {
			NSMenuItem *item = [menu addItemWithTitle:Text(about[@"name"]) action:@selector(chose:) keyEquivalent:@""];
			item.target = self, item.representedObject = about[@"at"];
			item.state = [about[@"chosen"] isEqual:@YES] ? NSControlStateValueOn : NSControlStateValueOff;
			item.enabled = ![about[@"off"] isEqual:@YES];
		}
	}
	NSView *view = data[@"page"] ? [page nativeView] : _web;
	if (!view.window) return reply(nil, nil);
	NSPoint place = NSMakePoint(Number(data[@"x"]), Number(data[@"y"]));
	if (!view.flipped) place.y = NSHeight(view.bounds) - place.y;
	// Not inside the message, which would hold up the web view.
	dispatch_async(dispatch_get_main_queue(), ^{
		self->_chosen = nil;
		[menu popUpMenuPositioningItem:nil atLocation:place inView:view];
		dispatch_async(dispatch_get_main_queue(), ^{ // the item's action comes after the menu is gone
			reply(self->_chosen, nil);
		});
	});
}
- (void)chose:(NSMenuItem *)item { _chosen = item.representedObject; }

#pragma mark Tabs

- (Page)front {
	NSWindow *window = [_mode isEqual:@"none"] || !_home ? gBrowser : _home;
	Page page = window ? ArcModPageInFront(window) : nil;
	if (page) [gPages addObject:page];
	return page && IsOurs(page) ? page : nil;
}

- (NSDictionary *)pages {
	NSMutableArray *pages = [NSMutableArray new];
	Page front = self.front;
	for (Page page in gPages) if (IsOurs(page)) [pages addObject:@{@"id": NumberOf(page), @"url": AddressOf(page), @"title": [page title] ?: @"", @"busy": @([page isLoading])}];
	[pages sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];
	return @{@"pages": pages, @"front": front ? NumberOf(front) : NSNull.null, @"active": @(NSApp.active), @"focused": @(front && NSApp.keyWindow == [front nativeView].window && ![self isInside:NSApp.keyWindow.firstResponder])};
}

// Says so when anything about the tabs is different.
- (void)look {
	if (!_web || !_ready) return;
	NSDictionary *now = [self pages];
	NSString *said = JSON(now);
	if ([said isEqual:_said]) return;
	_said = said;
	[self tell:@"pages" data:now];
}

// Often while it's on screen or at work, seldom otherwise, and not at all when it's off.
- (void)pace {
	BOOL on = ArcModAgentsOn(), near = _web && (![_mode isEqual:@"none"] || _processes.busy);
	// A folder left open after its task only has to keep up with the list.
	NSTimeInterval every = !on ? 0 : near ? 0.3 : _tasks.count ? 1 : 2;
	if (_timer.timeInterval == every && (_timer || !every)) return;
	[_timer invalidate];
	_timer = nil;
	if (!every) return;
	__weak typeof(self) weakSelf = self;
	_timer = [NSTimer scheduledTimerWithTimeInterval:every repeats:YES block:^(__unused NSTimer *timer) { [weakSelf tick]; }];
	_timer.tolerance = every / 4;
}
- (void)tick {
	if (!NSApp.active && !_processes.busy) return [self pace];
	// "Handle with Claude" is there without the chat having been opened.
	if (!_web && [self isMail:self.front]) [self load];
	[self look];
	if (_card.superview && _edge.active) [self fit];
	else if (_card.superview) [self leave], [self place:NO]; // Arc laid its window out anew
	if (_tasks.count) [self showTasks];
	[self pace];
}
- (BOOL)isMail:(Page)page {
	id wanted = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey][@"agents.gmail-button"];
	return page && [wanted isEqual:@YES] && [AddressOf(page) hasPrefix:@"https://mail.google.com/mail/"];
}

#pragma mark In Arc's sidebar

// Arc's own tabs, each once, as its AppleScript support has them.
static void EachTab(void (^run)(id tab, NSString *item, BOOL *stop)) {
	NSMutableSet *seen = [NSMutableSet new];
	BOOL stop = NO;
	@try {
		for (id window in [NSApp valueForKey:@"appleScriptWindows"]) for (id space in [window valueForKey:@"appleScriptSpaces"]) for (id tab in [space valueForKey:@"appleScriptTabs"]) {
			NSString *item = Text([tab valueForKey:@"id"]);
			if (!item.length || [seen containsObject:item]) continue;
			[seen addObject:item];
			run(tab, item, &stop);
			if (stop) return;
		}
	} @catch (NSException *problem) { Log([@"Arc didn't list its tabs: " stringByAppendingString:problem.name]); }
}
static NSString *AddressOfTab(id tab) {
	id url = [tab valueForKey:@"URL"];
	return [url isKindOfClass:NSURL.class] ? [url absoluteString] : Text(url);
}
- (id)tabWithItem:(NSString *)item {
	__block id found = nil;
	if (item.length) EachTab(^(id tab, NSString *each, BOOL *stop) { if ([each isEqual:item] && [tab respondsToSelector:@selector(close:)]) found = tab, *stop = YES; });
	return found;
}

// Which of Arc's tabs has this page: the one in front of its window, or the only one at its address with its title.
- (void)recognize:(NSArray<id> *)pages {
	if (_listed && -_listed.timeIntervalSinceNow < 1.5) return;
	_listed = NSDate.date;
	Page front = self.front;
	if (front && [pages containsObject:front]) @try {
		for (id window in [NSApp valueForKey:@"appleScriptWindows"]) {
			id tab = [window valueForKey:@"activeTab"];
			if ([AddressOfTab(tab) isEqual:[page_url(front) absoluteString]] && [Text([tab valueForKey:@"title"]) isEqual:[front title] ?: @""]) objc_setAssociatedObject(front, &kItem, Text([tab valueForKey:@"id"]), OBJC_ASSOCIATION_COPY_NONATOMIC);
		}
	} @catch (__unused NSException *problem) {}
	NSMutableDictionary<NSNumber *, NSMutableArray *> *exact = [NSMutableDictionary new], *near = [NSMutableDictionary new];
	EachTab(^(id tab, NSString *item, __unused BOOL *stop) {
		NSString *address = AddressOfTab(tab), *title = Text([tab valueForKey:@"title"]);
		for (Page page in pages) if ([address isEqual:[page_url(page) absoluteString]]) {
			NSMutableDictionary *into = [title isEqual:[page title] ?: @""] ? exact : near;
			if (!into[NumberOf(page)]) into[NumberOf(page)] = [NSMutableArray new];
			[into[NumberOf(page)] addObject:item];
		}
	});
	for (Page page in pages) {
		if (objc_getAssociatedObject(page, &kItem)) continue;
		NSArray *same = exact[NumberOf(page)] ?: near[NumberOf(page)];
		if (same.count == 1) objc_setAssociatedObject(page, &kItem, same[0], OBJC_ASSOCIATION_COPY_NONATOMIC);
	}
}
static NSURL *page_url(Page page) {
	NSURL *url = [page url];
	return [url isKindOfClass:NSURL.class] ? url : nil;
}

- (void)showTasks {
	NSMutableArray *unknown = [NSMutableArray new];
	NSMutableArray<NSDictionary *> *shown = [NSMutableArray new];
	Page front = self.front;
	for (int again = 0; again < 2; again++) {
		[shown removeAllObjects], [unknown removeAllObjects];
		for (NSDictionary *task in _tasks) {
			NSMutableArray *tabs = [NSMutableArray new];
			for (NSDictionary *tab in task[@"tabs"]) {
				Page page = PageOf(tab[@"page"]);
				if (!page) continue;
				NSString *item = objc_getAssociatedObject(page, &kItem), *title = [page title];
				if (!item) [unknown addObject:page];
				NSMutableDictionary *about = [tab mutableCopy];
				about[@"title"] = title.length && ![title hasPrefix:@"about:blank"] ? title : page_url(page).host ?: @"New tab", about[@"front"] = @(page == front);
				about[@"icon"] = [page favicon] ?: [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
				about[@"item"] = item;
				[tabs addObject:about];
			}
			if (!tabs.count) continue;
			NSMutableDictionary *with = [task mutableCopy];
			with[@"tabs"] = tabs;
			[shown addObject:with];
		}
		if (!unknown.count || again) break;
		[self recognize:unknown];
	}
	// A tab that the user has pinned, or made a favorite, is the user's: it isn't in the folder any more.
	if (shown.count && (!_pinnedAt || -_pinnedAt.timeIntervalSinceNow > 3)) {
		NSMutableSet<NSString *> *items = [NSMutableSet new], *pinned = [NSMutableSet new];
		for (NSDictionary *task in shown) for (NSDictionary *tab in task[@"tabs"]) if ([tab[@"own"] boolValue] && tab[@"item"]) [items addObject:tab[@"item"]];
		if (items.count) EachTab(^(id tab, NSString *item, __unused BOOL *stop) { if ([items containsObject:item] && ![[[tab valueForKey:@"location"] description] isEqual:@"unpinned"]) [pinned addObject:item]; });
		_pinned = pinned, _pinnedAt = NSDate.date;
	}
	for (NSDictionary *task in shown) for (NSMutableDictionary *tab in task[@"tabs"]) if (tab[@"item"] && [_pinned containsObject:tab[@"item"]]) tab[@"own"] = @NO;
	__weak typeof(self) weakSelf = self;
	ArcModShowAgentTasks(shown, _home ?: gBrowser, ^(NSString *task, NSString *action, NSNumber *page) {
		[weakSelf tell:@"task" data:@{@"id": task, @"action": action, @"page": page ?: NSNull.null}];
	});
}

// The sidebar's tabs, in every space, as Arc's own AppleScript support tells them.
- (NSArray *)sidebar {
	NSMutableArray *all = [NSMutableArray new];
	NSMutableSet *seen = [NSMutableSet new];
	@try {
		for (id window in [NSApp valueForKey:@"appleScriptWindows"]) {
			if ([[window valueForKey:@"incognito"] boolValue]) continue;
			NSString *current = Text([[window valueForKey:@"activeSpace"] valueForKey:@"title"]);
			for (id space in [window valueForKey:@"appleScriptSpaces"]) {
				NSString *name = Text([space valueForKey:@"title"]);
				for (id tab in [space valueForKey:@"appleScriptTabs"]) {
					NSString *key = Text([tab valueForKey:@"id"]), *url = [[tab valueForKey:@"URL"] description] ?: @"";
					if (!key.length || [seen containsObject:key] || all.count >= 500) continue;
					[seen addObject:key];
					[all addObject:@{@"key": key, @"url": url, @"title": Text([tab valueForKey:@"title"]), @"space": [name isEqual:current] ? @"" : name,
						@"pinned": @(![[[tab valueForKey:@"location"] description] isEqual:@"unpinned"])}];
				}
			}
		}
	} @catch (NSException *problem) { Log([@"Arc didn't list its tabs: " stringByAppendingString:problem.name]); }
	return all;
}

- (void)target:(Page)page command:(NSString *)command reply:(Reply)reply {
	Send(page, @"Target.getTargetInfo", @{}, 10, ^(NSString *result, NSString *error) {
		id info = Parsed(result);
		NSString *target = [info isKindOfClass:NSDictionary.class] ? info[@"targetInfo"][@"targetId"] : nil;
		if (!target) return reply(nil, error ?: @"The tab is gone.");
		// The page closes before it can answer.
		if ([command isEqual:@"closeTarget"]) {
			Send(page, @"Target.closeTarget", @{@"targetId": target}, 5, ^(__unused NSString *done, __unused NSString *problem) {});
			return reply(@YES, nil);
		}
		Send(page, [@"Target." stringByAppendingString:command], @{@"targetId": target}, 10, reply);
	});
}

// A tab in the background, as upstream's own tools for agents open theirs. It begins at an address of its own, to know it by.
- (void)open:(Page)beside reply:(Reply)reply {
	Page by = beside ?: self.front;
	if (!by) for (Page page in gPages) if (IsOurs(page) && [page nativeView].window) { by = page; break; }
	if (!by) return reply(nil, @"Open a web page in ArcMod first, so there's a window to work in.");
	NSString *address = [@"about:blank#arcmod-" stringByAppendingString:NSUUID.UUID.UUIDString];
	__weak typeof(self) weakSelf = self;
	Send(by, @"Target.getTargetInfo", @{}, 10, ^(NSString *result, __unused NSString *error) {
		id info = Parsed(result);
		NSString *profile = [info isKindOfClass:NSDictionary.class] ? info[@"targetInfo"][@"browserContextId"] : nil;
		NSMutableDictionary *params = [@{@"url": address, @"background": @YES, @"newWindow": @NO} mutableCopy];
		if (profile) params[@"browserContextId"] = profile;
		NSMutableSet<NSString *> *before = [NSMutableSet new];
		EachTab(^(__unused id tab, NSString *item, __unused BOOL *stop) { [before addObject:item]; });
		Send(by, @"Target.createTarget", params, 15, ^(__unused NSString *made, NSString *problem) {
			if (problem) return reply(nil, [@"A tab couldn't be opened: " stringByAppendingString:problem]);
			[weakSelf find:address before:before tries:50 reply:reply];
		});
	});
}
- (void)find:(NSString *)address before:(NSSet<NSString *> *)before tries:(NSInteger)tries reply:(Reply)reply {
	for (Page page in gPages) {
		NSURL *url = [page url];
		if (![url isKindOfClass:NSURL.class] || ![url.absoluteString isEqual:address]) continue;
		[self look];
		return [self know:page at:address before:before tries:6 reply:reply];
	}
	if (tries <= 0) return reply(nil, @"A tab was opened, but can't be reached.");
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self find:address before:before tries:tries - 1 reply:reply]; });
}
// Its place in the sidebar, for its folder and to close it: the tab at the address that only it has, or the only one that wasn't there before.
- (void)know:(Page)page at:(NSString *)address before:(NSSet<NSString *> *)before tries:(NSInteger)tries reply:(Reply)reply {
	__block NSString *is = nil;
	NSMutableArray<NSString *> *fresh = [NSMutableArray new];
	EachTab(^(id tab, NSString *item, BOOL *stop) {
		if ([AddressOfTab(tab) isEqual:address]) is = item, *stop = YES;
		else if (![before containsObject:item]) [fresh addObject:item];
	});
	if (!is && tries <= 1 && fresh.count == 1) is = fresh[0];
	if (is) objc_setAssociatedObject(page, &kItem, is, OBJC_ASSOCIATION_COPY_NONATOMIC);
	if (is || tries <= 1) return reply(NumberOf(page), nil);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self know:page at:address before:before tries:tries - 1 reply:reply]; });
}

// An alert in a tab that a task works in would wait for someone who isn't looking.
- (void)watch:(Page)page {
	if (!page || objc_getAssociatedObject(page, &kWatched)) return;
	ArcModAgentCommand *event = [ArcModAgentCommand new];
	event.domain = @"Page", event.name = @"javascriptDialogOpening", event.params = @"{}";
	NSNumber *number = NumberOf(page);
	__weak typeof(self) weakSelf = self;
	NSNumber *subscription = [[page devTools] subscribe:event autoEnable:YES notification:^(__unused NSNumber *identifier, NSString *payload, __unused NSError *error) {
		NSDictionary *said = Parsed(payload);
		if (![said isKindOfClass:NSDictionary.class]) return;
		dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf tell:@"dialog" data:@{@"page": number, @"type": Text(said[@"type"]), @"message": Text(said[@"message"])}]; });
	}];
	if (subscription) objc_setAssociatedObject(page, &kWatched, subscription, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark Files that a page only draws

// Google's own plain-text export of a file, asked for with the tab's sign-in. Google sends it on to another of its addresses, which gets no cookies.
- (void)export:(id)address page:(Page)page reply:(Reply)reply {
	NSURL *url = [NSURL URLWithString:Text(address)];
	BOOL google = [url.scheme isEqual:@"https"] && [url.host isEqual:@"docs.google.com"] && [[page url].host isEqual:@"docs.google.com"];
	if (!google) return reply(nil, @"That isn't one of Google's files.");
	Send(page, @"Network.getCookies", @{@"urls": @[url.absoluteString]}, 10, ^(NSString *result, NSString *error) {
		NSDictionary *answer = Parsed(result);
		if (error || ![answer isKindOfClass:NSDictionary.class]) return reply(nil, @"its sign-in couldn't be had");
		NSMutableArray<NSString *> *cookies = [NSMutableArray new];
		for (NSDictionary *cookie in answer[@"cookies"]) [cookies addObject:[NSString stringWithFormat:@"%@=%@", cookie[@"name"], cookie[@"value"]]];
		NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
		request.HTTPShouldHandleCookies = NO;
		[request setValue:[cookies componentsJoinedByString:@"; "] forHTTPHeaderField:@"Cookie"];
		NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:self delegateQueue:NSOperationQueue.mainQueue];
		[[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *problem) {
			NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
			NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
			if (status != 200 || !text || ![@[@"text/plain", @"text/csv"] containsObject:response.MIMEType ?: @""]) return reply(nil, @"Google gave no text");
			reply([[text stringByReplacingOccurrencesOfString:@"\ufeff" withString:@""] stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"], nil);
		}] resume];
		[session finishTasksAndInvalidate];
	});
}
- (void)URLSession:(__unused NSURLSession *)session task:(__unused NSURLSessionTask *)task willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))handler {
	NSString *host = request.URL.host ?: @"";
	BOOL same = [host isEqual:@"docs.google.com"];
	if (![request.URL.scheme isEqual:@"https"] || (!same && ![host hasSuffix:@".googleusercontent.com"])) return handler(nil);
	NSMutableURLRequest *next = [request mutableCopy];
	if (!same) [next setValue:nil forHTTPHeaderField:@"Cookie"];
	handler(next);
}

- (void)readPDF:(NSString *)encoded reply:(Reply)reply {
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
		PDFDocument *document = data ? [[PDFDocument alloc] initWithData:data] : nil;
		NSMutableString *text = [NSMutableString new];
		for (NSUInteger at = 0; at < MIN(document.pageCount, 200u) && text.length < 400000; at++)
			[text appendFormat:@"\n\n[Page %lu of %lu]\n%@", (unsigned long)at + 1, (unsigned long)document.pageCount, [document pageAtIndex:at].string ?: @""];
		dispatch_async(dispatch_get_main_queue(), ^{ reply(text, document ? nil : @"this PDF can't be read"); });
	});
}

#pragma mark Inside Arc's window

// Arc's view for everything in the window, and in it the one with the sidebar and the page, which it holds a few points in from the sides
// (WindowContentsContainerViewController). Only that distance, on the right, is made larger here: by the chat, and a gap. Arc sets it anew
// now and then (full screen, themes), and what it wants is kept and added to.
static char kEdgeSeen;
static NSViewController *Within(NSViewController *from, NSString *name, int deep) {
	if ([NSStringFromClass(from.class) hasSuffix:name]) return from;
	if (deep) for (NSViewController *child in from.childViewControllers) {
		NSViewController *found = Within(child, name, deep - 1);
		if (found) return found;
	}
	return nil;
}
static BOOL IsRight(NSLayoutAttribute side) { return side == NSLayoutAttributeTrailing || side == NSLayoutAttributeRight; }
static NSLayoutConstraint *EdgeOf(NSWindow *window) {
	NSViewController *holder = Within(window.contentViewController, @"WindowContentsContainerViewController", 4);
	NSView *all = holder.viewLoaded ? holder.view : nil;
	NSView *page = [(Page)ArcModPageInFront(window) nativeView];
	for (NSLayoutConstraint *each in all.constraints) {
		if (!each.active || !IsRight(each.firstAttribute) || !IsRight(each.secondAttribute) || each.relation != NSLayoutRelationEqual) continue;
		NSView *inner = each.firstItem == all ? each.secondItem : each.secondItem == all ? each.firstItem : nil;
		if ([inner isKindOfClass:NSView.class] && inner.superview == all && [page isDescendantOf:inner]) return each;
	}
	return nil;
}
- (NSView *)inner { return _edge.firstItem == _card.superview ? _edge.secondItem : _edge.firstItem; }
- (void)take:(CGFloat)room {
	_taken = room, _setting = YES;
	_edge.constant = _arcs + (_edge.firstItem == _card.superview ? room : -room);
	_setting = NO;
	ArcModSetThemeRoom(_card.window, room);
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
	if (context != &kEdgeSeen) return [super observeValueForKeyPath:path ofObject:object change:change context:context];
	if (_setting || object != _edge) return;
	_arcs = _edge.constant;
	[self take:_taken];
}

// The page's own card: the outermost rounded view around it. The chat is as tall, and as round.
static NSView *CardOf(NSView *page, NSView *inner) {
	NSView *card = nil;
	for (NSView *view = page; view && view != inner; view = view.superview) if (view.layer.cornerRadius >= 4 && NSWidth(view.bounds) >= NSWidth(page.bounds)) card = view;
	return card;
}
- (void)fit {
	NSView *all = _card.superview, *inner = self.inner;
	if (!all || !inner) return;
	NSView *page = [(Page)ArcModPageInFront(all.window) nativeView];
	NSView *card = [page isDescendantOf:inner] ? CardOf(page, inner) ?: page : nil;
	NSRect whole = [inner convertRect:inner.bounds toView:nil], around = card ? [card convertRect:card.bounds toView:nil] : whole;
	// Measured only while they make sense: a page can be half its size in a split, or on its way in.
	CGFloat top = NSMaxY(whole) - NSMaxY(around), bottom = NSMinY(around) - NSMinY(whole), right = NSMaxX(whole) - NSMaxX(around);
	if (top < 0 || top > 60) top = 0;
	if (bottom < 0 || bottom > 24) bottom = 0;
	if (right < 0 || right > 24) right = 0;
	CGFloat side = ABS(_arcs) + right, tabs = card ? MIN(320, MAX(0, NSMinX(around) - NSMinX(whole))) : 240;
	CGFloat wide = round(MAX(280, MIN(_width, NSWidth(all.bounds) - 2 * side - tabs - kPage)));
	_card.layer.cornerRadius = card.layer.cornerRadius >= 4 ? card.layer.cornerRadius : side > 0 ? 10 : 0;
	[self round:_card.layer.cornerRadius];
	NSArray<NSNumber *> *sizes = @[@(wide), @(-side), @(top), @(-bottom)];
	for (NSUInteger i = 0; i < 4; i++) if (_fits[i].constant != sizes[i].doubleValue) _fits[i].constant = sizes[i].doubleValue;
	CGFloat gap = MAX(6, MIN(side, 10));
	// The page's card keeps its own distance from the inner view's side (right), so what's taken is the chat and the whole gap.
	if (_taken != wide + gap) [self take:wide + gap];
	// Not the window's color, which is the theme's.
	[self wear];
}
- (BOOL)enter:(NSWindow *)window {
	if (_card.superview && _card.window == window) {
		[self fit];
		return YES;
	}
	[self leave];
	NSLayoutConstraint *edge = EdgeOf(window);
	if (!edge) {
		static BOOL said;
		if (!said) said = YES, Log(@"the window isn't built as expected; the chat stands beside it");
		return NO;
	}
	NSView *all = [edge.firstItem superview] == edge.secondItem ? edge.secondItem : edge.firstItem, *inner = edge.firstItem == all ? edge.secondItem : edge.firstItem;
	_card = _card ?: [[ArcModAgentCard alloc] initWithFrame:NSZeroRect];
	_card.wantsLayer = YES, _card.layer.masksToBounds = YES, _card.layer.cornerCurve = kCACornerCurveContinuous;
	_card.translatesAutoresizingMaskIntoConstraints = NO;
	[self put:_web on:_card];
	[all addSubview:_card positioned:NSWindowAbove relativeTo:inner];
	_fits = @[[_card.widthAnchor constraintEqualToConstant:_width], [_card.trailingAnchor constraintEqualToAnchor:all.trailingAnchor],
		[_card.topAnchor constraintEqualToAnchor:inner.topAnchor], [_card.bottomAnchor constraintEqualToAnchor:inner.bottomAnchor]];
	// A window made narrow squeezes the chat before it breaks anything of Arc's.
	_fits[0].priority = NSLayoutPriorityDefaultHigh;
	[NSLayoutConstraint activateConstraints:_fits];
	_edge = edge, _arcs = edge.constant, _taken = 0;
	[edge addObserver:self forKeyPath:@"constant" options:0 context:&kEdgeSeen];
	[self fit];
	if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
		CABasicAnimation *seen = [CABasicAnimation animationWithKeyPath:@"opacity"], *from = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
		seen.fromValue = @0, from.fromValue = @24;
		CAAnimationGroup *in = [CAAnimationGroup animation];
		in.animations = @[seen, from], in.duration = 0.22, in.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
		[_card.layer addAnimation:in forKey:@"in"];
	}
	return YES;
}
- (void)leave {
	if (_edge) {
		[_edge removeObserver:self forKeyPath:@"constant" context:&kEdgeSeen];
		_setting = YES, _edge.constant = _arcs, _setting = NO;
		_edge = nil;
	}
	_taken = 0;
	if (!_card.superview) return;
	ArcModSetThemeRoom(_card.window, 0);
	[_card.layer removeAllAnimations];
	[_card removeFromSuperview];
	[self putInPanel];
}

#pragma mark Where it stands

static BOOL IsFullScreen(NSWindow *window) { return (window.styleMask & NSWindowStyleMaskFullScreen) != 0; }

// Where the chat can't be in the window: right beside it. The window makes room if there's none, so the chat is next to the page and not over it.
// In full screen it can't, and is over the page's right side.
- (NSRect)columnBeside:(NSWindow *)window {
	NSRect frame = window.frame, screen = window.screen.visibleFrame;
	if (IsFullScreen(window)) return NSMakeRect(NSMaxX(frame) - _width - kGap, NSMinY(frame) + kGap, _width, NSHeight(frame) - 2 * kGap);
	CGFloat missing = NSMaxX(frame) + kGap + _width - NSMaxX(screen);
	if (missing > 0 && !window.inLiveResize) {
		NSRect room = frame;
		CGFloat narrower = MIN(missing, MAX(0, NSWidth(frame) - kLeast));
		room.size.width -= narrower;
		room.origin.x -= MIN(missing - narrower, MAX(0, NSMinX(frame) - NSMinX(screen)));
		if (NSIsEmptyRect(_before)) _before = frame;
		_made = room;
		[window setFrame:room display:YES];
		_made = frame = window.frame;
	}
	return NSMakeRect(MIN(NSMaxX(frame) + kGap, NSMaxX(screen) - _width), NSMinY(frame), _width, NSHeight(frame));
}

- (void)giveBack {
	NSWindow *window = _home;
	// One the user moved or sized since is as they want it.
	if (!NSIsEmptyRect(_before) && window && !IsFullScreen(window) && NSEqualRects(window.frame, _made)) [window setFrame:_before display:YES];
	_before = _made = NSZeroRect;
}

- (void)place:(BOOL)focus {
	BOOL shown = ![_mode isEqual:@"none"], column = [_mode isEqual:@"column"];
	NSWindow *window = (_panel.visible || _card.superview) && _home ? _home : gBrowser;
	[self pace];
	if (column && window && [self enter:window]) {
		[self giveBack];
		[_panel.parentWindow removeChildWindow:_panel];
		[_panel orderOut:nil];
		_home = window;
		if (focus && NSApp.active) {
			[window makeKeyWindow];
			[window makeFirstResponder:_web];
		}
		return [self look];
	}
	if (_card.superview) {
		BOOL had = [self isInside:window.firstResponder];
		[self leave];
		if (had && !shown) [window makeFirstResponder:nil];
	}
	if (!column) [self giveBack];
	if (!shown || !window) {
		BOOL key = _panel.keyWindow;
		[_panel.parentWindow removeChildWindow:_panel];
		[_panel orderOut:nil];
		if (key && NSApp.active) [window makeKeyWindow];
		_home = nil;
		return;
	}
	_home = window;
	NSRect frame;
	if (column) frame = [self columnBeside:window];
	else {
		NSView *page = [(Page)ArcModPageInFront(window) nativeView];
		NSRect over = page.window == window ? [window convertRectToScreen:[page convertRect:page.bounds toView:nil]] : window.frame;
		CGFloat wide = MIN(_width, NSWidth(over)), tall = MIN(_height, NSHeight(over));
		frame = NSMakeRect(NSMidX(over) - wide / 2, NSMinY(over), wide, tall);
	}
	[self wear];
	BOOL comes = !column && !_panel.visible;
	if (comes) _stage.layer.opacity = 0;
	if (!NSEqualRects(_panel.frame, NSIntegralRect(frame))) [_panel setFrame:NSIntegralRect(frame) display:NO];
	// The box stands at the panel's foot, in the middle of the room for its shadow.
	CGFloat around = column ? 0 : (NSWidth(_panel.frame) - _box.width) / 2;
	_glass.frame = column ? _stage.bounds : NSMakeRect(around, around, _box.width, MIN(_box.height, NSHeight(_stage.bounds) - around));
	_glass.autoresizingMask = column ? NSViewWidthSizable | NSViewHeightSizable : NSViewNotSizable;
	[self round:column ? 10 : kBoxRound];
	if (_panel.parentWindow != window) {
		[_panel.parentWindow removeChildWindow:_panel];
		[window addChildWindow:_panel ordered:NSWindowAbove];
	}
	if (focus && NSApp.active) {
		[_panel makeKeyAndOrderFront:nil];
		[_panel makeFirstResponder:_web];
	}
	if (comes) [self rise];
	[self look];
}
// Up from the page's foot, once the box is drawn. The window server moves it, so nothing the page does meanwhile holds it up.
- (void)rise {
	CALayer *layer = _stage.layer;
	__block BOOL gone = NO;
	dispatch_block_t go = ^{
		if (gone) return;
		gone = YES;
		layer.opacity = 1;
		CABasicAnimation *seen = [CABasicAnimation animationWithKeyPath:@"opacity"];
		seen.fromValue = @0, seen.duration = 0.14;
		[layer addAnimation:seen forKey:@"seen"];
		if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
		CASpringAnimation *up = [CASpringAnimation animationWithKeyPath:@"transform.translation.y"];
		up.fromValue = @(-self->_box.height - 24), up.toValue = @0;
		up.mass = 1, up.stiffness = 300, up.damping = 31, up.duration = up.settlingDuration;
		[layer addAnimation:up forKey:@"up"];
	};
	SEL drawn = NSSelectorFromString(@"_doAfterNextPresentationUpdate:");
	if ([_web respondsToSelector:drawn]) ((void (*)(id, SEL, dispatch_block_t))objc_msgSend)(_web, drawn, go);
	// It says nothing while the window is covered.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), go);
}

// The window was sized, went into full screen, or is another now.
- (void)windowChanged:(NSWindow *)window {
	if (window != _home || [_mode isEqual:@"none"]) return;
	if (_card.superview) return [self fit];
	if (window.inLiveResize || NSEqualRects(window.frame, _made)) return;
	[self place:NO];
}
- (void)windowCloses:(NSWindow *)window {
	if (window && window == _settings) return [self dropSettings];
	if (window == gBrowser) gBrowser = nil;
	if (window != _home) return;
	[self leave];
	[window removeChildWindow:_panel];
	_before = _made = NSZeroRect;
	_home = nil;
	for (NSWindow *other in NSApp.orderedWindows) if (other != window && IsBrowser(other)) { gBrowser = other; break; }
	[_panel orderOut:nil];
	if (gBrowser) [self place:NO];
}
@end

#pragma mark - Keys and presses

static BOOL InCommandBar(NSResponder *responder) {
	NSView *view = [responder isKindOfClass:NSView.class] ? (NSView *)responder : nil;
	if ([view isKindOfClass:NSTextView.class] && [[(NSTextView *)view delegate] isKindOfClass:NSView.class]) view = (NSView *)[(NSTextView *)view delegate];
	for (; view; view = view.superview) if ([NSStringFromClass(view.class) containsString:@"CommandBar"]) return YES;
	return NO;
}

static NSEvent *Key(NSEvent *event, NSWindow *window) {
	NSResponder *focused = window.firstResponder;
	BOOL inside = [gAgents isInside:focused], panel = inside || [gAgents isPanel:window], browser = IsBrowser(window);
	NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
	unsigned short code = event.keyCode;
	BOOL enter = code == 36 || code == 76;
	if (flags == NSEventModifierFlagCommand && enter && !panel && InCommandBar(focused)) {
		id wanted = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey][@"agents.assign"];
		NSString *text = [focused isKindOfClass:NSTextView.class] ? [(NSTextView *)focused string] : @"";
		text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		if (!text.length || [wanted isEqual:@NO] || event.isARepeat) return event;
		[gAgents whenReady:^{ [gAgents look]; [gAgents tell:@"assign" data:@{@"text": text}]; }];
		// Closes the Command Bar, as the user would.
		NSEvent *escape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:event.locationInWindow modifierFlags:0 timestamp:event.timestamp windowNumber:event.windowNumber context:nil
			characters:@"\e" charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
		[NSApp postEvent:escape atStart:YES];
		return nil;
	}
	// Arc's own ⌘W would close a tab behind it.
	if ((flags == NSEventModifierFlagCommand && [event.charactersIgnoringModifiers.lowercaseString isEqual:@"w"]) || (!flags && code == 53)) if ([gAgents closesSettings:window]) return nil;
	if (!panel && !browser) return event;
	if (flags == NSEventModifierFlagCommand && [event.charactersIgnoringModifiers.lowercaseString isEqual:@"j"]) {
		if (!event.isARepeat) [gAgents press:@"ask"];
		return nil;
	}
	id escapes = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSettingsKey][@"agents.shift-escape"];
	if (flags == NSEventModifierFlagShift && code == 53 && ![escapes isEqual:@NO] && !InCommandBar(focused)) {
		if (!event.isARepeat) [gAgents press:@"chat"];
		return nil;
	}
	if (flags == NSEventModifierFlagCommand && [event.charactersIgnoringModifiers isEqual:@"."] && [gAgents isArmed:@"stop"]) {
		[gAgents tell:@"key" data:@{@"name": @"stop"}];
		return nil;
	}
	// In Arc's window the chat isn't the first to be asked for these.
	if (inside && Edit(event, focused)) return nil;
	if (inside && enter && flags == NSEventModifierFlagCommand) return [focused performKeyEquivalent:event] ? nil : event;
	if (panel || InCommandBar(focused)) return event;
	// Done, or hand back: wherever in the window the keyboard is. In the chat it's the chat that knows, as words may be waiting there to be sent.
	if (flags == NSEventModifierFlagCommand && enter && [gAgents isArmed:@"enter"]) {
		[gAgents tell:@"key" data:@{@"name": @"enter"}];
		return nil;
	}
	NSView *page = [[gAgents front] nativeView];
	BOOL inPage = page && [focused isKindOfClass:NSView.class] && [(NSView *)focused isDescendantOf:page];
	if (inPage && !(flags & NSEventModifierFlagCommand) && ([gAgents isArmed:@"stop"] || [gAgents isArmed:@"enter"]))
		[gAgents tell:@"input" data:@{@"page": NumberOf([gAgents front]), @"mouse": @NO}];
	return event;
}

static void Press(NSEvent *event) {
	NSWindow *window = event.window;
	if (!IsBrowser(window)) return;
	if ([gAgents.mode isEqual:@"card"]) [gAgents tell:@"outside" data:@{}];
	if (![gAgents isArmed:@"stop"] && ![gAgents isArmed:@"enter"]) return;
	Page front = [gAgents front];
	NSView *page = [front nativeView];
	if (page.window == window && NSPointInRect([page convertPoint:event.locationInWindow fromView:nil], page.bounds)) [gAgents tell:@"input" data:@{@"page": NumberOf(front), @"mouse": @YES}];
}

#pragma mark - On and off

static id gKeyMonitor, gPressMonitor;

static void Follow(void) {
	BOOL on = ArcModAgentsOn();
	if (on && !gKeyMonitor) {
		gAgents = gAgents ?: [ArcModAgents new];
		if (IsBrowser(NSApp.mainWindow)) gBrowser = NSApp.mainWindow;
		gKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { return Key(event, event.window); }];
		gPressMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown handler:^NSEvent *(NSEvent *event) { Press(event); return event; }];
	} else if (!on && gKeyMonitor) {
		[NSEvent removeMonitor:gKeyMonitor], [NSEvent removeMonitor:gPressMonitor];
		gKeyMonitor = gPressMonitor = nil;
		[gAgents unload];
	}
	[gAgents pace];
}

void ArcModSetAgentsOn(BOOL on) {
	[NSUserDefaults.standardUserDefaults setBool:on forKey:ArcModAgentsKey];
	Follow();
}
void ArcModToggleAgentChat(void) { if (ArcModAgentsOn()) [gAgents press:@"chat"]; }
void ArcModOpenAgentSettings(void) { if (ArcModAgentsOn()) [gAgents showSettings]; }

void ArcModInstallAgents(void) {
	if (!ArcModAgentsAvailable()) return Log(@"not the expected engine or macOS; agents are off");
	Method method = class_getInstanceMethod(NSClassFromString(@"ArcWebContents"), @selector(initWithWebContents:));
	gPages = [NSHashTable weakObjectsHashTable];
	gInit = (InitWithContents)method_setImplementation(method, (IMP)Init);
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	[center addObserverForName:ArcModAgentsRankedNotification object:nil queue:nil usingBlock:^(NSNotification *note) { Ranked([note.object boolValue]); }];
	[center addObserverForName:NSWindowDidBecomeMainNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
		if (IsBrowser(note.object)) gBrowser = note.object;
	}];
	for (NSNotificationName name in @[NSWindowDidResizeNotification, NSWindowDidEndLiveResizeNotification, NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification])
		[center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { [gAgents windowChanged:note.object]; }];
	[center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) { [gAgents windowCloses:note.object]; }];
	[center addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) { [gAgents stop]; }];
	dispatch_async(dispatch_get_main_queue(), ^{ Follow(); });
}

#ifdef ARCMOD_AGENTS_TEST
id ArcModAgentsForTests(void);
id ArcModAgentsForTests(void) { return gAgents; }
NSEvent *ArcModAgentKeyForTests(NSEvent *event, NSWindow *window);
NSEvent *ArcModAgentKeyForTests(NSEvent *event, NSWindow *window) { return Key(event, window); }
#endif
