// Runs Agents.m and AgentProcesses.m as they are, with nothing on screen, for tools/test-agents.ts. The engine is stood in for by
// headless Chrome: each of its pages is an ArcWebContents here, and its DevTools answer what Agents.m asks. Commands come as JSON lines.
#import "Agents.h"
#import "SafariStreaming.h"
#import "TidyTabs.h"
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
extern void object_setIvarWithStrongDefault(id object, Ivar ivar, id value);

NSString *const ArcModAgentClaude = @"claude", *const ArcModAgentCodex = @"codex", *const ArcModAgentAntigravity = @"agy";
static NSString *gFolder, *gFront;
NSString *ArcModFindTool(NSString *name) {
	NSString *path = [gFolder stringByAppendingPathComponent:name];
	return [NSFileManager.defaultManager isExecutableFileAtPath:path] ? path : nil;
}
static NSArray<NSString *> *gOrder;
NSArray<NSString *> *ArcModAgentOrder(void) { return gOrder ?: @[ArcModAgentClaude, ArcModAgentCodex, ArcModAgentAntigravity]; }
static NSArray<NSString *> *gOff;
BOOL ArcModAgentOn(NSString *agent) { return ![gOff containsObject:agent]; }
NSNotificationName const ArcModAgentsRankedNotification = @"ArcModAgentsRanked";
BOOL ArcModAgentInstalled(NSString *agent) { return gOrder || ArcModFindTool(agent) != nil; } // all of them, once the test ranks them
NSDictionary<NSString *, NSString *> *ArcModToolEnvironment(void) { return @{@"HOME": gFolder, @"PATH": @"/opt/homebrew/bin:/usr/bin:/bin"}; }
id ArcModWebKitPage(__unused id contents) { return nil; }

// Arc's folder icon with its own shape (0x10164808c): the front starts a quarter down, and turns about its corner at the lower left.
static CALayer *Part(NSView *icon, NSString *name) { return object_getIvar(icon, class_getInstanceVariable(icon.class, name.UTF8String)); }
static void LayFolder(NSView *icon, __unused SEL command) {
	CGFloat wide = NSWidth(icon.bounds), tall = NSHeight(icon.bounds), top = round(tall / 4 * 2) / 2, round = ceil(wide / 7);
	for (NSString *name in @[@"backLayer", @"frontContainerLayer"]) {
		CAShapeLayer *layer = (CAShapeLayer *)Part(icon, [@"$__lazy_storage_$_" stringByAppendingString:name]);
		BOOL front = [name hasPrefix:@"front"];
		CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(0, 0, front ? wide : wide - 1, tall - (front ? top : 0)), round, round, NULL);
		layer.anchorPoint = CGPointMake(0, 1), layer.bounds = CGPathGetBoundingBox(path), layer.position = CGPointMake(0, tall);
		layer.path = path, layer.lineWidth = 1.25;
		layer.strokeColor = [(NSColor *)(id)Part(icon, @"strokeColor") CGColor], layer.fillColor = [(NSColor *)(id)Part(icon, front ? @"frontFillColor" : @"backFillColor") CGColor];
		CGPathRelease(path);
	}
}
static void MakeFolderIcon(void) {
	Class class = objc_allocateClassPair(NSView.class, "FolderIcon.FolderIconView", 0);
	NSArray<NSString *> *layers = @[@"$__lazy_storage_$_backLayer", @"$__lazy_storage_$_frontContainerLayer"];
	for (NSString *name in [layers arrayByAddingObjectsFromArray:@[@"strokeColor", @"backFillColor", @"frontFillColor"]]) class_addIvar(class, name.UTF8String, sizeof(id), 3, "@");
	class_addMethod(class, @selector(layout), (IMP)LayFolder, "v@:");
	class_addMethod(class, @selector(isFlipped), imp_implementationWithBlock(^(__unused id me) { return YES; }), "B@:");
	class_addMethod(class, @selector(initWithFrame:), imp_implementationWithBlock(^(NSView *me, NSRect frame) {
		struct objc_super above = {me, NSView.class};
		me = ((id (*)(struct objc_super *, SEL, NSRect))objc_msgSendSuper)(&above, @selector(initWithFrame:), frame);
		me.wantsLayer = YES;
		for (NSString *name in layers) {
			CAShapeLayer *layer = [CAShapeLayer layer];
			object_setIvarWithStrongDefault(me, class_getInstanceVariable(me.class, name.UTF8String), layer);
			[me.layer addSublayer:layer];
		}
		return me;
	}), "@@:{CGRect={CGPoint=dd}{CGSize=dd}}");
	objc_registerClassPair(class);
}

static NSURLSessionWebSocketTask *gSocket;
static NSInteger gCount;
static NSMutableDictionary<NSNumber *, void (^)(NSDictionary *)> *gWaiting;
static NSMutableDictionary<NSString *, id> *gBySession;
static void Call(NSString *session, NSString *method, NSDictionary *params, void (^then)(NSDictionary *)) {
	NSNumber *identifier = @(++gCount);
	if (then) gWaiting[identifier] = then;
	NSMutableDictionary *message = [@{@"id": identifier, @"method": method, @"params": params ?: @{}} mutableCopy];
	if (session) message[@"sessionId"] = session;
	NSString *text = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL] encoding:NSUTF8StringEncoding];
	[gSocket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:text] completionHandler:^(__unused NSError *error) {}];
}
static void Say(NSDictionary *what) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:what options:NSJSONWritingFragmentsAllowed error:NULL];
	fwrite(data.bytes, 1, data.length, stdout), fputc('\n', stdout), fflush(stdout);
}

@interface ArcWebContentsDevTools : NSObject
@property (nonatomic) NSString *session, *target;
@property (nonatomic) NSMutableDictionary<NSString *, void (^)(NSNumber *, NSString *, NSError *)> *heard;
@end
@implementation ArcWebContentsDevTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(__unused NSError **)error {
	NSString *domain = [command valueForKey:@"domain"], *method = [NSString stringWithFormat:@"%@.%@", domain, [command valueForKey:@"name"]];
	NSMutableDictionary *params = [[NSJSONSerialization JSONObjectWithData:[[command valueForKey:@"params"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] mutableCopy];
	// A page's session of the engine may speak of other targets; Chrome's own may not.
	BOOL whole = [domain isEqual:@"Target"];
	if ([method isEqual:@"Target.getTargetInfo"]) params[@"targetId"] = self.target;
	Call(whole ? nil : self.session, method, params, ^(NSDictionary *answer) {
		NSDictionary *problem = answer[@"error"];
		id value = problem ?: answer[@"result"] ?: @{};
		NSString *text = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] encoding:NSUTF8StringEncoding];
		completion(problem ? nil : text, problem ? [NSError errorWithDomain:@"test" code:1 userInfo:@{NSLocalizedDescriptionKey: text}] : nil);
	});
	return YES;
}
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification {
	if (!self.heard) self.heard = [NSMutableDictionary new];
	self.heard[[NSString stringWithFormat:@"%@.%@", [event valueForKey:@"domain"], [event valueForKey:@"name"]]] = notification;
	if (enable) Call(self.session, [[event valueForKey:@"domain"] stringByAppendingString:@".enable"], @{}, nil);
	return @1;
}
@end

@interface TestContext : NSObject
@end
@implementation TestContext
- (id)id { return self; }
- (BOOL)isIncognito { return NO; }
@end

@interface ArcWebContents : NSObject
@property (nonatomic) ArcWebContentsDevTools *devTools;
@property (nonatomic) NSView *nativeView;
@property (nonatomic) NSURL *url;
@property (nonatomic) NSString *title;
@property (nonatomic) BOOL isLoading;
@property (nonatomic) NSImage *favicon;
@end
@implementation ArcWebContents
- (instancetype)initWithWebContents:(__unused const void *)contents { return [super init]; }
- (id)arcmodBrowserContext { return [TestContext new]; }
- (void)focusPage {}
@end

id ArcModPageInFront(__unused NSWindow *window) {
	for (ArcWebContents *page in gBySession.allValues) if (gFront && [page.devTools.target isEqual:gFront]) return page;
	return nil;
}

@interface BrowserWindow : NSWindow
@end
@implementation BrowserWindow
@end
static void StayHidden(__unused id self, __unused SEL command, __unused NSWindowOrderingMode mode, __unused NSInteger other) {}

static NSWindow *gWindow;

// Arc's window, as far as Agents.m and AgentSidebar.m look into it: a frame of 8 points, the sidebar, and the page's card in what's left.
@interface TestWindowContentsContainerViewController : NSViewController
@end
@implementation TestWindowContentsContainerViewController
@end
// The theme as Arc draws it: a frame of its color, and black behind the page. The names and fields are those ThemeRoom.m looks for.
typedef struct { NSEdgeInsets edges; uint8_t whole; } TestMode;
__attribute__((objc_runtime_name("TestWindowFrameBackgroundView"))) @interface TestThemeFrame : NSView { @public TestMode mode; } @end
@implementation TestThemeFrame @end
__attribute__((objc_runtime_name("WindowBackground.WindowBackgroundTranslucencyViewAppKit"))) @interface TestThemeBlur : NSView {
@public
	TestThemeFrame *$__lazy_storage_$_backgroundFrame, *foregroundFrame;
	TestMode layoutMode;
}
@end
@implementation TestThemeBlur @end
__attribute__((objc_runtime_name("WindowBackground.WindowBackgroundViewExperimental"))) @interface TestTheme : NSView {
@public
	TestThemeBlur *$__lazy_storage_$_translucencyView;
	NSView *hole;
}
@end
@implementation TestTheme
- (void)layout {
	[super layout];
	NSEdgeInsets by = $__lazy_storage_$_translucencyView->layoutMode.edges;
	hole.frame = NSInsetRect(NSMakeRect(by.left, by.bottom, NSWidth(self.bounds) - by.left - by.right, NSHeight(self.bounds) - by.top - by.bottom), 4, 4);
}
@end
static TestTheme *gTheme;
// Where nothing is shown, an animation is dropped as soon as it's added; so it's noted then.
static CABasicAnimation *gUp;
@interface CALayer (Test) @end
@implementation CALayer (Test)
- (void)test_addAnimation:(CAAnimation *)animation forKey:(NSString *)key {
	if ([key isEqual:@"up"]) gUp = (CABasicAnimation *)animation;
	[self test_addAnimation:animation forKey:key];
}
@end
@interface TestSidebarCellImageContainerView : NSView
@end
@implementation TestSidebarCellImageContainerView
@end
@interface TestTabCellView : NSView
@end
@implementation TestTabCellView
@end
@interface TestItem : NSObject
@property (nonatomic) NSString *item;
@end
@implementation TestItem
- (NSString *)description { return [NSString stringWithFormat:@"TablistItem.sidebarItem(id: Identifier(rawValue: \"%@\"), type: tab)", self.item]; }
@end
// The favorites as Arc has them: a page of one collection view, with the tray of tiles inside it.
@interface TestAppTrayItemWrapperView : NSView
@end
@implementation TestAppTrayItemWrapperView
@end
@interface TestAppTrayItemViewCollectionViewItem : NSCollectionViewItem
@end
@implementation TestAppTrayItemViewCollectionViewItem
- (void)loadView {
	self.view = [NSView new];
	self.view.wantsLayer = YES, self.view.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:0.5].CGColor, self.view.layer.cornerRadius = 8;
}
@end
@interface TestTray : NSObject <NSCollectionViewDataSource>
@end
static NSMutableArray<NSString *> *gFavorites;
@implementation TestTray
- (NSInteger)collectionView:(__unused NSCollectionView *)view numberOfItemsInSection:(__unused NSInteger)section { return (NSInteger)gFavorites.count; }
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)path { return [view makeItemWithIdentifier:@"tile" forIndexPath:path]; }
- (id)itemIdentifierForIndexPath:(NSIndexPath *)path { return gFavorites[(NSUInteger)path.item]; }
@end
static NSCollectionView *Tray(NSSize size, Class item, id source) {
	NSCollectionView *tray = [[NSCollectionView alloc] initWithFrame:NSMakeRect(0, 0, 224, 48)];
	NSCollectionViewFlowLayout *layout = [NSCollectionViewFlowLayout new];
	layout.itemSize = size, layout.minimumInteritemSpacing = 6, layout.minimumLineSpacing = 6;
	tray.collectionViewLayout = layout, tray.backgroundColors = @[NSColor.clearColor];
	[tray registerClass:item forItemWithIdentifier:@"tile"];
	tray.dataSource = source;
	return tray;
}
@interface TestSidebarPagingContainerAppTrayCollectionViewItem : NSCollectionViewItem
@property (nonatomic) NSCollectionView *tray;
@end
static NSCollectionView *gTray;
@implementation TestSidebarPagingContainerAppTrayCollectionViewItem
- (void)loadView { self.view = gTray; }
@end
@interface TestPages : TestTray
@end
@implementation TestPages
- (NSInteger)collectionView:(__unused NSCollectionView *)view numberOfItemsInSection:(__unused NSInteger)section { return 1; }
- (id)itemIdentifierForIndexPath:(__unused NSIndexPath *)path { return [gFavorites componentsJoinedByString:@" "]; }
@end

@interface TestSidebarViewController : NSViewController <NSOutlineViewDataSource, NSOutlineViewDelegate> {
	@public NSView *mediaControlsContainer;
	NSOutlineView *list;
	NSStackView *stack;
	NSMutableArray<TestItem *> *rows;
}
@end
@implementation TestSidebarViewController
- (NSInteger)outlineView:(__unused NSOutlineView *)view numberOfChildrenOfItem:(id)item { return item ? 0 : (NSInteger)rows.count; }
- (id)outlineView:(__unused NSOutlineView *)view child:(NSInteger)at ofItem:(__unused id)item { return rows[(NSUInteger)at]; }
- (BOOL)outlineView:(__unused NSOutlineView *)view isItemExpandable:(__unused id)item { return NO; }
- (CGFloat)outlineView:(__unused NSOutlineView *)view heightOfRowByItem:(__unused id)item { return 36; }
- (NSTableRowView *)outlineView:(NSOutlineView *)view rowViewForItem:(__unused id)item {
	NSTableRowView *row = [view makeViewWithIdentifier:@"row" owner:nil];
	if (!row) row = [NSTableRowView new], row.identifier = @"row";
	return row;
}
- (void)outlineView:(__unused NSOutlineView *)view didRemoveRowView:(__unused NSTableRowView *)row forRow:(__unused NSInteger)at {}
- (NSView *)outlineView:(__unused NSOutlineView *)view viewForTableColumn:(__unused NSTableColumn *)column item:(TestItem *)item {
	TestTabCellView *cell = [[TestTabCellView alloc] initWithFrame:NSMakeRect(0, 0, 224, 36)];
	TestSidebarCellImageContainerView *icon = [[TestSidebarCellImageContainerView alloc] initWithFrame:NSMakeRect(10, 10, 16, 16)];
	icon.wantsLayer = YES, icon.layer.backgroundColor = NSColor.systemBlueColor.CGColor;
	NSTextField *title = [NSTextField labelWithString:@"A tab"];
	for (ArcWebContents *page in gBySession.allValues) if ([page.devTools.target isEqual:item.item]) title.stringValue = page.title ?: @"";
	// The first tab plays sound: Arc puts a speaker beside its icon, and its name after that.
	title.frame = NSMakeRect(item == rows.firstObject ? 62 : 36, 9, 150, 18), title.wantsLayer = YES, title.textColor = [NSColor colorWithWhite:0.12 alpha:1];
	[cell addSubview:icon], [cell addSubview:title];
	return cell;
}
@end
static TestSidebarViewController *gSidebar;
static TestWindowContentsContainerViewController *gContainer;
static NSView *gCard;
static NSLayoutConstraint *gEdge;
static NSMutableArray<NSString *> *gClosed;
static void Build(void) {
	NSView *(^box)(NSView *, NSColor *) = ^(NSView *in, NSColor *color) {
		NSView *view = [NSView new];
		view.translatesAutoresizingMaskIntoConstraints = NO, view.wantsLayer = YES, view.layer.backgroundColor = color.CGColor;
		if ([in isKindOfClass:NSStackView.class]) [(NSStackView *)in addArrangedSubview:view]; else [in addSubview:view];
		return view;
	};
	NSViewController *top = [NSViewController new];
	top.view = [[NSView alloc] initWithFrame:gWindow.contentView.bounds];
	top.view.wantsLayer = YES, top.view.layer.backgroundColor = [NSColor colorWithSRGBRed:0.55 green:0.64 blue:0.85 alpha:1].CGColor;
	method_exchangeImplementations(class_getInstanceMethod(CALayer.class, @selector(addAnimation:forKey:)), class_getInstanceMethod(CALayer.class, @selector(test_addAnimation:forKey:)));
	gTheme = [[TestTheme alloc] initWithFrame:top.view.bounds];
	gTheme.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable, gTheme.wantsLayer = YES;
	TestThemeBlur *blur = gTheme->$__lazy_storage_$_translucencyView = [TestThemeBlur new];
	blur->$__lazy_storage_$_backgroundFrame = [TestThemeFrame new], blur->foregroundFrame = [TestThemeFrame new];
	blur->layoutMode.edges = blur->foregroundFrame->mode.edges = blur->$__lazy_storage_$_backgroundFrame->mode.edges = NSEdgeInsetsMake(8, 240, 8, 8);
	gTheme->hole = [NSView new], gTheme->hole.wantsLayer = YES, gTheme->hole.layer.backgroundColor = NSColor.blackColor.CGColor;
	[gTheme addSubview:gTheme->hole], [top.view addSubview:gTheme];
	gContainer = [TestWindowContentsContainerViewController new];
	gContainer.view = [[NSView alloc] initWithFrame:top.view.bounds];
	gContainer.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[top addChildViewController:gContainer], [top.view addSubview:gContainer.view];
	NSView *all = gContainer.view, *split = box(all, NSColor.clearColor);
	gEdge = [split.trailingAnchor constraintEqualToAnchor:all.trailingAnchor constant:0];
	gSidebar = [TestSidebarViewController new];
	gSidebar->rows = [NSMutableArray new];
	gSidebar.view = box(split, NSColor.clearColor);
	[gContainer addChildViewController:gSidebar];
	NSStackView *stack = gSidebar->stack = [NSStackView new];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical, stack.spacing = 0, stack.translatesAutoresizingMaskIntoConstraints = NO;
	[gSidebar.view addSubview:stack];
	NSOutlineView *list = gSidebar->list = [NSOutlineView new];
	[list addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"tab"]];
	list.headerView = nil, list.rowHeight = 36, list.intercellSpacing = NSMakeSize(0, 4), list.backgroundColor = NSColor.clearColor, list.dataSource = gSidebar, list.delegate = gSidebar;
	list.style = NSTableViewStylePlain, list.indentationPerLevel = 0;
	NSScrollView *scroll = [NSScrollView new];
	scroll.documentView = list, scroll.drawsBackground = NO, scroll.translatesAutoresizingMaskIntoConstraints = NO;
	[stack addArrangedSubview:scroll];
	gFavorites = [NSMutableArray arrayWithObjects:@"favorite-one", @"favorite-two", @"favorite-three", nil];
	static TestTray *tiles;
	static TestPages *pages;
	gTray = Tray(NSMakeSize(70, 44), TestAppTrayItemViewCollectionViewItem.class, tiles = [TestTray new]);
	NSCollectionView *paging = Tray(NSMakeSize(224, 48), TestSidebarPagingContainerAppTrayCollectionViewItem.class, pages = [TestPages new]);
	NSScrollView *top_ = [NSScrollView new];
	top_.documentView = paging, top_.drawsBackground = NO, top_.translatesAutoresizingMaskIntoConstraints = NO;
	[stack insertArrangedSubview:top_ atIndex:0];
	[top_.widthAnchor constraintEqualToConstant:224].active = [top_.heightAnchor constraintEqualToConstant:52].active = YES;
	NSView *player = gSidebar->mediaControlsContainer = box(stack, NSColor.clearColor), *dock = box(stack, NSColor.clearColor);
	gCard = box(split, NSColor.whiteColor);
	gCard.layer.cornerRadius = 10, gCard.layer.masksToBounds = YES;
	[NSLayoutConstraint activateConstraints:@[
		[split.leadingAnchor constraintEqualToAnchor:all.leadingAnchor constant:0], gEdge, [split.topAnchor constraintEqualToAnchor:all.topAnchor constant:8], [split.bottomAnchor constraintEqualToAnchor:all.bottomAnchor constant:-8],
		[gSidebar.view.leadingAnchor constraintEqualToAnchor:split.leadingAnchor], [gSidebar.view.topAnchor constraintEqualToAnchor:split.topAnchor], [gSidebar.view.bottomAnchor constraintEqualToAnchor:split.bottomAnchor],
		[gSidebar.view.widthAnchor constraintEqualToConstant:240], [gCard.leadingAnchor constraintEqualToAnchor:gSidebar.view.trailingAnchor], [gCard.trailingAnchor constraintEqualToAnchor:split.trailingAnchor constant:-8],
		[gCard.topAnchor constraintEqualToAnchor:split.topAnchor], [gCard.bottomAnchor constraintEqualToAnchor:split.bottomAnchor],
		[stack.leadingAnchor constraintEqualToAnchor:gSidebar.view.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:gSidebar.view.trailingAnchor], [stack.topAnchor constraintEqualToAnchor:gSidebar.view.topAnchor], [stack.bottomAnchor constraintEqualToAnchor:gSidebar.view.bottomAnchor],
		[scroll.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor constant:8], [scroll.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:-8],
		[player.widthAnchor constraintEqualToConstant:224], [player.heightAnchor constraintEqualToConstant:0], [dock.widthAnchor constraintEqualToConstant:224], [dock.heightAnchor constraintEqualToConstant:36]]];
	gWindow.contentViewController = top;
	[gWindow setContentSize:NSMakeSize(1300, 760)];
}
static void Relist(void) {
	NSMutableArray<TestItem *> *rows = [NSMutableArray new];
	for (ArcWebContents *page in [gBySession.allValues sortedArrayUsingComparator:^(ArcWebContents *a, ArcWebContents *b) { return [a.devTools.target compare:b.devTools.target]; }]) {
		TestItem *row = [TestItem new];
		row.item = page.devTools.target;
		[rows addObject:row];
	}
	gSidebar->rows = rows;
	[gSidebar->list reloadData];
}

// What Arc tells AppleScript of its tabs.
@interface TestTab : NSObject
@property (nonatomic) ArcWebContents *page;
@end
@implementation TestTab
- (NSString *)id { return self.page.devTools.target; }
- (NSString *)URL { return self.page.url.absoluteString; }
- (NSString *)title { return self.page.title; }
- (NSString *)location { return @"unpinned"; }
- (void)close:(__unused NSScriptCommand *)command {
	[gClosed addObject:self.id];
	Call(nil, @"Target.closeTarget", @{@"targetId": self.id}, nil);
}
@end
@interface TestSpace : NSObject
@end
@implementation TestSpace
- (NSString *)title { return @"Home"; }
- (NSArray *)appleScriptTabs {
	NSMutableArray *all = [NSMutableArray new];
	for (ArcWebContents *page in gBySession.allValues) {
		TestTab *tab = [TestTab new];
		tab.page = page;
		[all addObject:tab];
	}
	return all;
}
- (NSArray *)appleScriptSpaces { return @[self]; }
- (id)activeSpace { return self; }
- (id)activeTab {
	for (TestTab *tab in self.appleScriptTabs) if ([tab.id isEqual:gFront]) return tab;
	return nil;
}
- (BOOL)incognito { return NO; }
@end
@interface NSApplication (Test)
@end
@implementation NSApplication (Test)
- (NSArray *)appleScriptWindows { return @[[TestSpace new]]; }
@end

static void Heard(NSDictionary *message) {
	NSNumber *identifier = message[@"id"];
	if (identifier) {
		void (^then)(NSDictionary *) = gWaiting[identifier];
		gWaiting[identifier] = nil;
		if (then) then(message);
		return;
	}
	NSString *method = message[@"method"];
	NSDictionary *params = message[@"params"], *info = params[@"targetInfo"];
	if ([method isEqual:@"Target.attachedToTarget"] && [info[@"type"] isEqual:@"page"]) {
		ArcWebContents *page = [[ArcWebContents alloc] initWithWebContents:NULL];
		page.devTools = [ArcWebContentsDevTools new];
		page.devTools.session = params[@"sessionId"], page.devTools.target = info[@"targetId"];
		page.url = [NSURL URLWithString:info[@"url"]], page.title = info[@"title"];
		page.nativeView = [[NSView alloc] initWithFrame:gCard.bounds];
		page.nativeView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[gCard addSubview:page.nativeView];
		gBySession[params[@"sessionId"]] = page;
		Relist();
		Call(params[@"sessionId"], @"Page.enable", @{}, nil);
	} else if ([method isEqual:@"Target.targetInfoChanged"]) {
		for (ArcWebContents *page in gBySession.allValues) if ([page.devTools.target isEqual:info[@"targetId"]]) page.url = [NSURL URLWithString:info[@"url"]], page.title = info[@"title"];
	} else if ([method isEqual:@"Target.detachedFromTarget"]) gBySession[params[@"sessionId"]] = nil, Relist();
	ArcWebContents *page = gBySession[message[@"sessionId"] ?: @""];
	if ([method isEqual:@"Page.frameStartedLoading"]) page.isLoading = YES;
	if ([method isEqual:@"Page.frameStoppedLoading"]) page.isLoading = NO;
	void (^run)(NSNumber *, NSString *, NSError *) = page.devTools.heard[method ?: @""];
	if (run) run(@1, [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:NULL] encoding:NSUTF8StringEncoding], nil);
}
static void Listen(void) {
	[gSocket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
		if (error) return;
		NSData *data = [message.string dataUsingEncoding:NSUTF8StringEncoding];
		dispatch_async(dispatch_get_main_queue(), ^{ Heard([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]); });
		Listen();
	}];
}

extern id ArcModAgentsForTests(void);
static WKWebView *Web(void) { return [ArcModAgentsForTests() valueForKey:@"_web"]; }

static void Run(NSDictionary *asked) {
	NSString *name = asked[@"do"];
	void (^answer)(id) = ^(id value) { Say(@{@"id": asked[@"id"], @"value": value ?: NSNull.null}); };
	if ([name isEqual:@"js"]) {
		[Web() callAsyncJavaScript:asked[@"text"] arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) {
			error ? answer(@{@"error": [error.userInfo[@"WKJavaScriptExceptionMessage"] ?: error.localizedDescription description]}) : answer(value);
		}];
		return;
	}
	if ([name isEqual:@"front"]) {
		gFront = nil;
		for (ArcWebContents *page in gBySession.allValues) if ([page.url.absoluteString containsString:asked[@"text"]]) gFront = page.devTools.target;
		return answer(@(gFront != nil));
	}
	if ([name isEqual:@"page"]) {
		for (ArcWebContents *page in gBySession.allValues) if ([page.devTools.target isEqual:gFront])
			return Call(page.devTools.session, @"Runtime.evaluate", @{@"expression": asked[@"text"], @"returnByValue": @YES}, ^(NSDictionary *done) { answer(done[@"result"][@"result"][@"value"]); });
		return answer(nil);
	}
	if ([name isEqual:@"rank"]) { // the order, with a minus before each one that's off
		NSMutableArray *order = [NSMutableArray new], *off = [NSMutableArray new];
		for (NSString *each in [asked[@"text"] componentsSeparatedByString:@","]) {
			NSString *agent = [each stringByReplacingOccurrencesOfString:@"-" withString:@""];
			[order addObject:agent];
			if (![agent isEqual:each]) [off addObject:agent];
		}
		BOOL moved = ![order.firstObject isEqual:ArcModAgentOrder().firstObject];
		gOrder = order, gOff = off;
		[NSNotificationCenter.defaultCenter postNotificationName:ArcModAgentsRankedNotification object:@(moved)];
		return answer(nil);
	}
	if ([name isEqual:@"press"]) {
		[ArcModAgentsForTests() performSelector:@selector(press:) withObject:asked[@"text"]];
		return answer(nil);
	}
	if ([name isEqual:@"tell"]) {
		[ArcModAgentsForTests() performSelector:NSSelectorFromString(@"tell:data:") withObject:asked[@"text"] withObject:asked[@"data"]];
		return answer(nil);
	}
	if ([name isEqual:@"pages"]) {
		NSMutableArray *all = [NSMutableArray new];
		for (ArcWebContents *page in gBySession.allValues) [all addObject:page.url.absoluteString ?: @""];
		return answer(all);
	}
	if ([name isEqual:@"panel"]) {
		NSWindow *panel = [ArcModAgentsForTests() valueForKey:@"_panel"];
		return answer(@{@"panel": NSStringFromRect(panel.frame), @"window": NSStringFromRect(gWindow.frame), @"mode": [ArcModAgentsForTests() valueForKey:@"_mode"], @"child": @(panel.parentWindow == gWindow)});
	}
	if ([name isEqual:@"inside"]) {
		[gWindow layoutIfNeeded];
		NSView *web = Web();
		return answer(@{@"inside": @(web.window == gWindow), @"chat": NSStringFromRect([web convertRect:web.bounds toView:nil]), @"page": NSStringFromRect([gCard convertRect:gCard.bounds toView:nil]),
			@"right": @(NSMinX([web convertRect:web.bounds toView:nil]) - NSMaxX([gCard convertRect:gCard.bounds toView:nil])), @"frame": @(NSWidth(gWindow.contentView.bounds) - NSMaxX([web convertRect:web.bounds toView:nil])),
			@"wide": @(NSWidth(gCard.bounds)), @"edge": @(gEdge.constant), @"focus": @([gWindow.firstResponder isKindOfClass:NSView.class] && [(NSView *)gWindow.firstResponder isDescendantOf:web])});
	}
	// What is seen between the page and the chat, in a space of some color, and how far the hole goes.
	if ([name isEqual:@"gap"]) {
		NSArray<NSString *> *parts = [asked[@"text"] componentsSeparatedByString:@" "];
		if (parts.count == 3) gTheme.layer.backgroundColor = [NSColor colorWithSRGBRed:parts[0].doubleValue green:parts[1].doubleValue blue:parts[2].doubleValue alpha:1].CGColor;
		[gWindow layoutIfNeeded];
		NSView *all = gWindow.contentView;
		NSBitmapImageRep *drawn = [all bitmapImageRepForCachingDisplayInRect:all.bounds];
		[all cacheDisplayInRect:all.bounds toBitmapImageRep:drawn];
		CGFloat from = NSMaxX([gCard convertRect:gCard.bounds toView:nil]), scale = drawn.pixelsWide / NSWidth(all.bounds);
		CGFloat to = Web().window == gWindow ? NSMinX([Web() convertRect:Web().bounds toView:nil]) : NSWidth(all.bounds);
		NSColor *(^at)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) { return [[drawn colorAtX:(NSInteger)(x * scale) y:(NSInteger)(y * scale)] colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; };
		NSColor *theme = at(120, 2);
		NSInteger off = 0, seen = 0;
		for (CGFloat x = from + 0.5; x < to - 0.5; x += 1) for (CGFloat y = 2; y < NSHeight(all.bounds) - 2; y += 7) {
			NSColor *here = at(x, y);
			seen++, off += fabs(here.redComponent - theme.redComponent) + fabs(here.greenComponent - theme.greenComponent) + fabs(here.blueComponent - theme.blueComponent) > 0.03;
		}
		TestThemeBlur *blur = gTheme->$__lazy_storage_$_translucencyView;
		return answer(@{@"seen": @(seen), @"off": @(off), @"color": @[@(theme.redComponent), @(theme.greenComponent), @(theme.blueComponent)], @"hole": @(NSMaxX(gTheme->hole.frame) - from),
			@"same": blur->foregroundFrame->mode.edges.right == blur->layoutMode.edges.right ? @YES : @NO, @"right": @(blur->layoutMode.edges.right)});
	}
	// Arc's sidebar is made wider: it sets all its distances anew.
	if ([name isEqual:@"arc edges"]) {
		TestThemeBlur *blur = gTheme->$__lazy_storage_$_translucencyView;
		blur->layoutMode.edges = blur->foregroundFrame->mode.edges = NSEdgeInsetsMake(8, 240, 8, 8);
		gTheme.needsLayout = YES;
		return answer(nil);
	}
	if ([name isEqual:@"icons"]) {
		NSMutableArray *sizes = [NSMutableArray new];
		BOOL face = NO;
		double off = 99;
		for (NSInteger row = 0; row < gSidebar->list.numberOfRows; row++) for (NSView *each in [gSidebar->list rowViewAtRow:row makeIfNecessary:NO].subviews) if ([each.className isEqual:@"ArcModAgentFolder"]) for (NSView *line in each.subviews) {
			NSView *icon = [line valueForKey:@"_icon"], *folder = [line valueForKey:@"_folder"], *mark = [line valueForKey:@"_mark"];
			if (!icon.hidden) [sizes addObject:@(NSHeight(icon.frame))];
			else {
				face = !mark.hidden && NSContainsRect(folder.frame, mark.frame);
				[folder layoutSubtreeIfNeeded];
				CALayer *front = Part(folder.subviews.firstObject, @"$__lazy_storage_$_frontContainerLayer");
				CGPoint middle = [front convertPoint:CGPointMake(CGRectGetMidX(front.bounds), CGRectGetMidY(front.bounds)) toLayer:folder.layer];
				off = hypot(NSMinX(folder.frame) + middle.x - NSMidX(mark.frame), NSMinY(folder.frame) + middle.y - NSMidY(mark.frame));
			}
		}
		return answer(@{@"sizes": sizes, @"face": face ? @YES : @NO, @"off": @(off)});
	}
	if ([name isEqual:@"slide"]) {
		NSView *stage = [ArcModAgentsForTests() valueForKey:@"_stage"], *glass = [ArcModAgentsForTests() valueForKey:@"_glass"];
		return answer(@{@"seen": @(stage.layer.opacity), @"moves": gUp && [gUp.fromValue doubleValue] <= -NSHeight(glass ? glass.frame : NSZeroRect) && gUp.duration > 0.2 && gUp.duration < 1 ? @YES : @NO, @"glass": glass ? NSStringFromRect(glass.frame) : @"", @"round": [glass valueForKey:@"cornerRadius"] ?: @0});
	}
	if ([name isEqual:@"edge"]) { // Arc changes its frame while the chat is there
		gEdge.constant = [asked[@"text"] doubleValue];
		return answer(@(gEdge.constant));
	}
	if ([name isEqual:@"side"]) {
		[gWindow layoutIfNeeded];
		NSOutlineView *list = gSidebar->list;
		NSMutableArray *folder = [NSMutableArray new], *faces = [NSMutableArray new], *hidden = [NSMutableArray new], *tiles = [NSMutableArray new], *bare = [NSMutableArray new];
		NSString *(^pose)(NSView *) = ^NSString *(NSView *on) {
			for (NSView *each in on.subviews) if ([each.className isEqual:@"ArcModAgentBadge"]) return [each valueForKey:@"pose"];
			return nil;
		};
		__block NSInteger at = -1;
		double tall = 0, name = 1000;
		[list.hiddenRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, __unused BOOL *stop) { [hidden addObject:gSidebar->rows[row].item]; }];
		for (NSInteger row = 0; row < list.numberOfRows; row++) {
			NSView *cell = [list viewAtColumn:0 row:row makeIfNecessary:NO];
			if (pose(cell)) [faces addObject:@{@"tab": gSidebar->rows[(NSUInteger)row].item, @"pose": pose(cell)}];
			BOOL has = NO;
			for (NSView *each in [list rowViewAtRow:row makeIfNecessary:NO].subviews) if ([each.className isEqual:@"ArcModAgentFolder"]) {
				at = row, tall = NSHeight([list rectOfRow:row]), has = YES;
				for (NSView *line in [each.subviews sortedArrayUsingComparator:^(NSView *a, NSView *b) { return [@(NSMinY(a.frame)) compare:@(NSMinY(b.frame))]; }]) {
					[folder addObject:line.accessibilityLabel ?: @""];
					if ([line isKindOfClass:NSClassFromString(@"ArcModAgentRow")]) name = MIN(name, NSMinX([[line valueForKey:@"_title"] frame]));
				}
			}
			if (cell && has != cell.hidden) [bare addObject:@(row)]; // a tab that shows under the folder, or is lost without one
		}
		for (NSCollectionViewItem *tile in gTray.visibleItems) if (pose(tile.view)) [tiles addObject:gFavorites[(NSUInteger)[gTray indexPathForItem:tile].item]];
		return answer(@{@"folder": folder, @"hidden": hidden, @"faces": faces, @"front": gFront ?: @"", @"rows": @(list.numberOfRows), @"at": @(at), @"tall": @(tall), @"name": @(name), @"tiles": tiles, @"bare": bare, @"closed": gClosed});
	}
	if ([name isEqual:@"favorite"]) { // a task in a favorite, as ArcMod tells it; none takes it away
		extern void ArcModShowAgentTasks(NSArray *, NSWindow *, void (^)(NSString *, NSString *, NSNumber *));
		ArcModShowAgentTasks([asked[@"text"] length] ? @[@{@"id": @"f", @"name": @"Mail", @"works": @YES, @"faces": @YES, @"folder": @YES, @"pose": @"read", @"tabs": @[@{@"page": @99, @"own": @NO, @"pose": @"read", @"item": asked[@"text"]}]}] : @[], gWindow, ^(__unused NSString *a, __unused NSString *b, __unused NSNumber *c) {});
		return answer(nil);
	}
	if ([name isEqual:@"reload"]) { // Arc draws its list anew
		[gSidebar->list reloadData];
		[gWindow layoutIfNeeded];
		return answer(nil);
	}
	if ([name isEqual:@"cross"] || [name isEqual:@"fold"]) { // on the folder's own row
		for (NSInteger row = 0; row < gSidebar->list.numberOfRows; row++) for (NSView *each in [gSidebar->list rowViewAtRow:row makeIfNecessary:NO].subviews) if ([each.className isEqual:@"ArcModAgentFolder"])
			for (NSView *line in each.subviews) if (NSMinY(line.frame) == 0) {
				[name isEqual:@"fold"] ? (void)[line accessibilityPerformPress] : (void)[line performSelector:@selector(close:) withObject:nil];
				return answer(@YES);
			}
		return answer(@NO);
	}
	if ([name isEqual:@"settings"]) {
		ArcModOpenAgentSettings();
		NSWindow *window = [ArcModAgentsForTests() valueForKey:@"_settings"];
		return answer(@{@"title": window.title ?: @"", @"own": @(window != nil && window != gWindow)});
	}
	if ([name isEqual:@"settings.js"]) {
		WKWebView *web = [ArcModAgentsForTests() valueForKey:@"_settingsWeb"];
		if (!web) return answer(nil);
		[web callAsyncJavaScript:asked[@"text"] arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) { answer(error ? error.localizedDescription : value); }];
		return;
	}
	if ([name isEqual:@"settings.picture"]) {
		[(WKWebView *)[ArcModAgentsForTests() valueForKey:@"_settingsWeb"] takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
			[[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:asked[@"text"] atomically:YES];
			answer(error.localizedDescription);
		}];
		return;
	}
	if ([name isEqual:@"look"]) return answer([[ArcModAgentsForTests() valueForKey:@"_card"] appearance].name);
	if ([name isEqual:@"command-return"]) { // with the keyboard nowhere in particular in Arc's window
		[gWindow makeFirstResponder:nil];
		NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:gWindow.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
		extern NSEvent *ArcModAgentKeyForTests(NSEvent *event, NSWindow *window);
		return answer(ArcModAgentKeyForTests(event, gWindow) ? @NO : @YES);
	}
	if ([name isEqual:@"window"]) {
		[gWindow layoutIfNeeded];
		NSView *all = gWindow.contentView;
		NSBitmapImageRep *drawn = [all bitmapImageRepForCachingDisplayInRect:all.bounds];
		[all cacheDisplayInRect:all.bounds toBitmapImageRep:drawn];
		[[drawn representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:asked[@"text"] atomically:YES];
		return answer(nil);
	}
	if ([name isEqual:@"picture"]) {
		[Web() takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
			NSData *png = [[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
			[png writeToFile:asked[@"text"] atomically:YES];
			answer(error.localizedDescription);
		}];
		return;
	}
	if ([name isEqual:@"dark"]) {
		[ArcModAgentsForTests() performSelector:@selector(load)];
		Web().appearance = [NSAppearance appearanceNamed:[asked[@"text"] isEqual:@"yes"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
		return answer(nil);
	}
	if ([name isEqual:@"armed"]) return answer([[ArcModAgentsForTests() valueForKey:@"_keys"] valueForKey:asked[@"text"]]);
	if ([name isEqual:@"off"]) {
		ArcModSetAgentsOn(NO);
		return answer(nil);
	}
	answer(@"unknown");
}

int main(int count, const char **arguments) {
	@autoreleasepool {
		if (count < 3) return 2;
		gFolder = @(arguments[1]);
		// Never the user's own chats: tools/test-agents.ts gives it a home of its own (CFFIXED_USER_HOME).
		if (![NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject containsString:gFolder.lastPathComponent]) return 3;
		[NSUserDefaults.standardUserDefaults setObject:@{@"agents.notify": @NO, @"agents.names": @NO} forKey:@"ArcModAgentsSettings"];
		// The hard case for the chat: macOS always shows its scroll bars.
		[NSUserDefaults.standardUserDefaults setObject:@"Always" forKey:@"AppleShowScrollBars"];
		MakeFolderIcon();
		[NSApplication sharedApplication];
		NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
		class_replaceMethod(NSWindow.class, @selector(orderWindow:relativeTo:), (IMP)StayHidden, "v@:qq");
		gWaiting = [NSMutableDictionary new], gBySession = [NSMutableDictionary new];
		gWindow = [[BrowserWindow alloc] initWithContentRect:NSMakeRect(60, 60, 1300, 760) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
		gWindow.releasedWhenClosed = NO;
		gClosed = [NSMutableArray new];
		Build();
		ArcModSetAgentsOn(YES);
		ArcModInstallAgents();
		dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeMainNotification object:gWindow]; });
		gSocket = [NSURLSession.sharedSession webSocketTaskWithURL:[NSURL URLWithString:@(arguments[2])]];
		gSocket.maximumMessageSize = 64 << 20;
		[gSocket resume];
		Listen();
		Call(nil, @"Target.setDiscoverTargets", @{@"discover": @YES}, nil);
		Call(nil, @"Target.setAutoAttach", @{@"autoAttach": @YES, @"waitForDebuggerOnStart": @NO, @"flatten": @YES}, ^(__unused NSDictionary *done) { Say(@{@"ready": @YES}); });
		NSFileHandle *input = NSFileHandle.fileHandleWithStandardInput;
		__block NSMutableData *rest = [NSMutableData new];
		input.readabilityHandler = ^(NSFileHandle *handle) {
			NSData *piece = handle.availableData;
			if (!piece.length) exit(0);
			dispatch_async(dispatch_get_main_queue(), ^{
				[rest appendData:piece];
				for (;;) {
					NSRange end = [rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, rest.length)];
					if (end.location == NSNotFound) return;
					NSDictionary *asked = [NSJSONSerialization JSONObjectWithData:[rest subdataWithRange:NSMakeRange(0, end.location)] options:0 error:NULL];
					[rest replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
					if (asked) Run(asked);
				}
			});
		};
		[NSApp run];
	}
	return 0;
}
