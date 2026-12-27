#import "AddressRoutes.h"
#import "Log.h"
#import <objc/runtime.h>

static NSString *const kAccounts = @"ArcModGoogleAccounts";
static NSString *const kHome = @"https://github.com/Jotspot/arcmodmod";
static void Log(NSString *text) { ArcModLogLine(@"address routes", text); }

#pragma mark - Arc's help

static BOOL Under(NSString *path, NSString *start) { return [path isEqual:start] || [path hasPrefix:[start stringByAppendingString:@"/"]]; }

NSURL *ArcModHelpRoute(NSURL *url) {
	if (![@[@"https", @"http"] containsObject:url.scheme.lowercaseString ?: @""]) return nil;
	NSString *host = url.host.lowercaseString, *path = url.path;
	BOOL site = [host isEqual:@"arc.net"] || [host isEqual:@"www.arc.net"], start = [host isEqual:@"start.arc.net"], help = [host isEqual:@"resources.arc.net"];
	if ((site || start) && Under(path, @"/release-notes")) return [NSURL URLWithString:[kHome stringByAppendingString:@"/releases"]];
	if (help && [path hasSuffix:@"/requests/new"]) return [NSURL URLWithString:[kHome stringByAppendingString:@"/issues"]];
	// The rest of arc.net is Arc's own: easels, notes and so on are answered in the app.
	BOOL page = NO;
	if (site) for (NSString *each in @[@"/privacy", @"/max/tutorial", @"/get-started-with-arc", @"/welcome-to-arc", @"/wemightnotmakeit"]) page |= Under(path, each);
	// The archive's own redirect takes it to the copy that's nearest to that year.
	return help || start || page ? [NSURL URLWithString:[@"https://web.archive.org/web/2026/" stringByAppendingString:url.absoluteString]] : nil;
}

#pragma mark - Google's accounts

/// {key, name, host, paths under which the account goes, what a bare address opens, and Google's own icon}. Without such paths, it's "authuser" in the query.
static NSArray<NSDictionary *> *Apps(void) {
	return @[
		@{@"key": @"gemini", @"name": @"Gemini", @"host": @"gemini.google.com", @"under": @[@""], @"icon": @"https://www.google.com/s2/favicons?sz=64&domain=gemini.google.com"},
		@{@"key": @"gmail", @"name": @"Gmail", @"host": @"mail.google.com", @"under": @[@"/mail"], @"home": @"/mail/", @"icon": @"https://ssl.gstatic.com/ui/v1/icons/mail/rfr/gmail.ico"},
		@{@"key": @"calendar", @"name": @"Calendar", @"host": @"calendar.google.com", @"under": @[@"/calendar"], @"home": @"/calendar/r", @"icon": @"https://calendar.google.com/googlecalendar/images/favicons_2020q4/calendar_27.ico"},
		@{@"key": @"drive", @"name": @"Drive", @"host": @"drive.google.com", @"under": @[@"/drive"], @"home": @"/drive/", @"icon": @"https://ssl.gstatic.com/images/branding/product/1x/drive_2020q4_32dp.png"},
		@{@"key": @"docs", @"name": @"Docs, Sheets, Slides", @"host": @"docs.google.com", @"under": @[@"/document", @"/spreadsheets", @"/presentation"], @"icon": @"https://ssl.gstatic.com/docs/documents/images/kix-favicon-2023q4.ico"},
		@{@"key": @"notebooklm", @"name": @"NotebookLM", @"host": @"notebooklm.google.com", @"icon": @"https://www.google.com/s2/favicons?sz=64&domain=notebooklm.google.com"},
		@{@"key": @"meet", @"name": @"Meet", @"host": @"meet.google.com", @"icon": @"https://fonts.gstatic.com/s/i/productlogos/meet_2020q4/v1/web-96dp/logo_meet_2020q4_color_2x_web_96dp.png"},
		@{@"key": @"photos", @"name": @"Photos", @"host": @"photos.google.com", @"under": @[@""], @"icon": @"https://ssl.gstatic.com/images/branding/product/1x/photos_96dp.png"},
		@{@"key": @"keep", @"name": @"Keep", @"host": @"keep.google.com", @"under": @[@""], @"icon": @"https://ssl.gstatic.com/images/branding/product/1x/keep_2020q4_96dp.png"},
	];
}
static NSDictionary<NSString *, NSNumber *> *Accounts(void) { return [NSUserDefaults.standardUserDefaults dictionaryForKey:kAccounts] ?: @{}; }

NSURL *ArcModGoogleRoute(NSURL *url, NSDictionary<NSString *, NSNumber *> *accounts) {
	if (![url.scheme.lowercaseString isEqual:@"https"]) return nil;
	NSString *host = url.host.lowercaseString;
	NSDictionary *app = nil;
	for (NSDictionary *each in Apps()) if ([each[@"host"] isEqual:host]) app = each;
	NSNumber *number = app ? accounts[app[@"key"]] : nil;
	if (![number isKindOfClass:NSNumber.class] || number.integerValue < 0 || number.integerValue > 9) return nil;
	NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
	NSString *path = parts.percentEncodedPath, *account = [NSString stringWithFormat:@"/u/%@", number];
	// Shared and published pages have no account.
	if (!path || [path hasPrefix:@"/share"] || [path containsString:@"/d/e/"]) return nil;
	if (path.length < 2 && app[@"home"]) path = app[@"home"];
	BOOL placed = NO;
	for (NSString *under in app[@"under"]) {
		if (under.length && !Under(path, under)) continue;
		NSString *rest = [path substringFromIndex:under.length];
		NSRange old = [rest rangeOfString:@"^/u/[0-9]+(?=/|$)" options:NSRegularExpressionSearch];
		if (old.location == 0) rest = [rest substringFromIndex:old.length];
		// Calendar's other pages, such as an invitation, don't take an account in the path.
		if ([app[@"key"] isEqual:@"calendar"] && rest.length > 1 && !Under(rest, @"/r")) break;
		if ([rest isEqual:@"/"] || !rest.length) rest = [app[@"key"] isEqual:@"calendar"] ? @"/r" : @"/";
		parts.percentEncodedPath = [NSString stringWithFormat:@"%@%@%@", under, account, rest];
		placed = YES;
		break;
	}
	NSMutableArray<NSURLQueryItem *> *query = [parts.percentEncodedQueryItems mutableCopy] ?: [NSMutableArray new];
	NSUInteger old = [query indexOfObjectPassingTest:^BOOL(NSURLQueryItem *item, __unused NSUInteger i, __unused BOOL *stop) { return [item.name isEqual:@"authuser"]; }];
	NSURLQueryItem *mine = [NSURLQueryItem queryItemWithName:@"authuser" value:number.stringValue];
	if (old != NSNotFound) query[old] = mine; else if (!placed) [query addObject:mine];
	if (old != NSNotFound || !placed) parts.percentEncodedQueryItems = query;
	NSURL *routed = parts.URL;
	return !routed || [routed.absoluteString isEqual:url.absoluteString] ? nil : routed;
}

#pragma mark - Opening

static NSURL *Route(NSURL *url) {
	if (![url isKindOfClass:NSURL.class]) return url;
	NSURL *help = ArcModHelpRoute(url);
	if (help) { Log(@"a page of Arc's went to its copy"); return help; }
	NSURL *google = ArcModGoogleRoute(url, Accounts());
	if (google) Log(@"a Google app got its account");
	return google ?: url;
}
static id (*gLoad)(id, SEL, NSURL *, id);
static id Load(id self, SEL command, NSURL *url, id origin) { return gLoad(self, command, Route(url), origin); }
static id (*gLoadTyped)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL);
static id LoadTyped(id self, SEL command, NSURL *url, id origin, NSInteger transition, BOOL fromAddressBar, BOOL typed) {
	return gLoadTyped(self, command, Route(url), origin, transition, fromAddressBar, typed);
}
void ArcModInstallAddressRoutes(void) {
	Class navigation = NSClassFromString(@"ArcWebContentsNavigationController");
	Method load = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:")),
		typed = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"));
	if (!load || !typed) return Log(@"the engine isn't the expected one; addresses stay as they are");
	gLoad = (id (*)(id, SEL, NSURL *, id))method_setImplementation(load, (IMP)Load);
	gLoadTyped = (id (*)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL))method_setImplementation(typed, (IMP)LoadTyped);
}

#pragma mark - Choosing

// Each app's own icon, asked of Google the first time the choices are shown, and kept. None are part of ArcMod.
static NSString *IconFolder(void) {
	NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
	return [[caches stringByAppendingPathComponent:NSBundle.mainBundle.bundleIdentifier ?: @"ArcMod"] stringByAppendingPathComponent:@"ArcMod Google Icons"];
}
static NSImageView *Icon(NSDictionary *app) {
	NSImageView *view = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil]];
	view.contentTintColor = NSColor.tertiaryLabelColor;
	view.imageScaling = NSImageScaleProportionallyUpOrDown;
	view.translatesAutoresizingMaskIntoConstraints = NO;
	[NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:16], [view.heightAnchor constraintEqualToConstant:16]]];
	NSString *file = [IconFolder() stringByAppendingPathComponent:app[@"key"]];
	NSImage *kept = [[NSImage alloc] initWithContentsOfFile:file];
	if (kept) { view.image = kept; return view; }
	NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
	__weak NSImageView *weak = view;
	[[session dataTaskWithURL:[NSURL URLWithString:app[@"icon"]] completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
		BOOL good = data.length < 500000 && [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200;
		NSImage *image = good && data ? [[NSImage alloc] initWithData:data] : nil;
		if (!image.valid) return;
		[NSFileManager.defaultManager createDirectoryAtPath:IconFolder() withIntermediateDirectories:YES attributes:nil error:NULL];
		[data writeToFile:file atomically:YES];
		dispatch_async(dispatch_get_main_queue(), ^{ weak.image = image; });
	}] resume];
	[session finishTasksAndInvalidate];
	return view;
}

/// Saves a choice as soon as it's made.
@interface ArcModGoogleMenu : NSPopUpButton
@property (nonatomic, copy) NSString *key;
@end
@implementation ArcModGoogleMenu
- (instancetype)initWithApp:(NSDictionary *)app {
	if (!(self = [super initWithFrame:NSZeroRect pullsDown:NO])) return nil;
	self.key = app[@"key"];
	[self addItemsWithTitles:@[@"Don\u2019t change", @"1st (u/0)", @"2nd (u/1)", @"3rd (u/2)", @"4th (u/3)", @"5th (u/4)"]];
	self.accessibilityLabel = [app[@"name"] stringByAppendingString:@" account"];
	self.target = self;
	self.action = @selector(choose:);
	[self show];
	return self;
}
- (void)show {
	NSNumber *chosen = Accounts()[self.key];
	[self selectItemAtIndex:[chosen isKindOfClass:NSNumber.class] && chosen.integerValue >= 0 && chosen.integerValue < 5 ? chosen.integerValue + 1 : 0];
}
- (void)choose:(__unused id)sender {
	NSMutableDictionary *accounts = [Accounts() mutableCopy];
	accounts[self.key] = self.indexOfSelectedItem > 0 ? @(self.indexOfSelectedItem - 1) : nil;
	[NSUserDefaults.standardUserDefaults setObject:accounts forKey:kAccounts];
}
@end

// The services, down one column and then the other.
static NSGridView *Services(CGFloat width) {
	NSMutableArray<NSView *> *cells = [NSMutableArray new];
	for (NSDictionary *app in Apps()) {
		NSTextField *name = [NSTextField labelWithString:app[@"name"]];
		ArcModGoogleMenu *menu = [[ArcModGoogleMenu alloc] initWithApp:app];
		menu.controlSize = NSControlSizeSmall;
		menu.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		NSView *cell = [NSView new];
		for (NSView *view in @[Icon(app), name, menu]) {
			view.translatesAutoresizingMaskIntoConstraints = NO;
			[cell addSubview:view];
			[view.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
		}
		[NSLayoutConstraint activateConstraints:@[[cell.heightAnchor constraintEqualToConstant:22], [cell.widthAnchor constraintEqualToConstant:(width - 24) / 2],
			[cell.subviews[0].leadingAnchor constraintEqualToAnchor:cell.leadingAnchor], [name.leadingAnchor constraintEqualToAnchor:cell.subviews[0].trailingAnchor constant:6],
			[menu.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor], [menu.widthAnchor constraintEqualToConstant:100]]];
		[cells addObject:cell];
	}
	NSUInteger rows = (cells.count + 1) / 2;
	NSMutableArray *grid = [NSMutableArray new];
	for (NSUInteger i = 0; i < rows; i++) [grid addObject:@[cells[i], i + rows < cells.count ? cells[i + rows] : NSGridCell.emptyContentView]];
	NSGridView *view = [NSGridView gridViewWithViews:grid];
	view.rowSpacing = 6, view.columnSpacing = 24;
	return view;
}

static NSString *const kAbout = @"Google numbers the accounts you\u2019re signed in to: gemini.google.com/u/1 is your 2nd. ArcMod puts the number you pick into links and pinned tabs as they open. "
	@"You can still switch on the page itself. The numbers can differ between profiles.";
static const CGFloat kWidth = 556, kRowHeight = 44, kRoom = 12, kInset = 10; // measured from Arc's own row for Air Traffic Control

/// Arc's box around the rows of its settings.
@interface ArcModLinksBox : NSView
@end
@implementation ArcModLinksBox
- (void)drawRect:(__unused NSRect)dirty {
	[NSColor.separatorColor setStroke];
	[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:5 yRadius:5] stroke];
}
@end

@interface ArcModGoogleSheet : NSWindow
@end
@implementation ArcModGoogleSheet
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)done:(__unused id)sender { if (self.sheetParent) [self.sheetParent endSheet:self]; else { [NSApp stopModal]; [self orderOut:nil]; } }
- (void)cancelOperation:(id)sender { [self done:sender]; }
@end

static NSWindow *GoogleSheet(void) {
	ArcModGoogleSheet *sheet = [[ArcModGoogleSheet alloc] initWithContentRect:NSMakeRect(0, 0, kWidth + 40, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	sheet.releasedWhenClosed = NO;
	sheet.title = @"Google Accounts";
	NSTextField *title = [NSTextField labelWithString:@"Google Accounts"], *about = [NSTextField wrappingLabelWithString:kAbout];
	title.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
	about.textColor = NSColor.secondaryLabelColor;
	about.selectable = NO;
	ArcModLinksBox *box = [ArcModLinksBox new];
	NSGridView *services = Services(kWidth - 2 * 14);
	NSButton *done = [NSButton buttonWithTitle:@"Done" target:sheet action:@selector(done:)];
	done.keyEquivalent = @"\r";
	NSView *content = sheet.contentView;
	for (NSView *view in @[title, about, box, done]) { view.translatesAutoresizingMaskIntoConstraints = NO; [content addSubview:view]; }
	services.translatesAutoresizingMaskIntoConstraints = NO;
	[box addSubview:services];
	[NSLayoutConstraint activateConstraints:@[
		[title.topAnchor constraintEqualToAnchor:content.topAnchor constant:20], [title.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
		[about.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:6], [about.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [about.widthAnchor constraintEqualToConstant:kWidth],
		[box.topAnchor constraintEqualToAnchor:about.bottomAnchor constant:16], [box.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [box.widthAnchor constraintEqualToConstant:kWidth],
		[box.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
		[services.topAnchor constraintEqualToAnchor:box.topAnchor constant:14], [services.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-14], [services.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:14],
		[done.topAnchor constraintEqualToAnchor:box.bottomAnchor constant:16], [done.trailingAnchor constraintEqualToAnchor:box.trailingAnchor], [done.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
		[done.widthAnchor constraintGreaterThanOrEqualToConstant:72],
	]];
	[sheet setContentSize:content.fittingSize];
	return sheet;
}
void ArcModChooseGoogleAccounts(NSWindow *window) {
	if (window.attachedSheet) return;
	NSWindow *sheet = GoogleSheet();
	if (window) [window beginSheet:sheet completionHandler:nil]; else { [sheet center]; [NSApp runModalForWindow:sheet]; }
}

#pragma mark - The row in Settings → Links

/// Like Arc's row for Air Traffic Control: what it's for, and a button.
@interface ArcModGoogleRow : ArcModLinksBox
@end
@implementation ArcModGoogleRow
- (instancetype)initWithFrame:(NSRect)frame {
	if (!(self = [super initWithFrame:frame])) return nil;
	NSTextField *label = [NSTextField labelWithString:@"Choose which account Google\u2019s apps open with."];
	label.font = [NSFont systemFontOfSize:13];
	label.alphaValue = 0.85; // SwiftUI's text beside it is that much fainter
	label.toolTip = kAbout;
	NSButton *button = [NSButton buttonWithTitle:@"Google Accounts\u2026" target:self action:@selector(choose:)];
	for (NSView *view in @[label, button]) { view.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:view]; [view.centerYAnchor constraintEqualToAnchor:self.centerYAnchor].active = YES; }
	[NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kInset], [button.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kInset]]];
	return self;
}
- (void)choose:(__unused id)sender { ArcModChooseGoogleAccounts(self.window); }
@end

static __weak ArcModGoogleRow *gRow;
// SwiftUI's own view for the tab, under the window's tab controller, which is the toolbar's delegate.
static NSView *Hosting(NSWindow *window) {
	NSViewController *tabs = (NSViewController *)window.toolbar.delegate;
	NSView *found = nil;
	if ([tabs isKindOfClass:NSViewController.class]) for (NSView *view in tabs.view.subviews) if (!view.hidden && view.alphaValue > 0.99) found = view;
	for (int deep = 0; found && deep < 4 && ![NSStringFromClass(found.class) containsString:@"HostingView"]; deep++) found = found.subviews.count == 1 ? found.subviews.firstObject : nil;
	return found;
}
static NSScrollView *Scroll(NSView *view) {
	NSScrollView *best = [view isKindOfClass:NSScrollView.class] ? (NSScrollView *)view : nil;
	for (NSView *child in best ? @[] : view.subviews) { NSScrollView *found = Scroll(child); if (NSHeight(found.frame) > NSHeight(best.frame)) best = found; }
	return best;
}
static CGFloat Down(NSView *in, NSRect rect) { return in.flipped ? NSMidY(rect) : NSHeight(in.bounds) - NSMidY(rect); }
// The middle of the lowest thing that can have the keyboard, from the top of `in`: Air Traffic Control's button. SwiftUI draws it without a control, but leaves this in its place.
static CGFloat LowestButton(NSView *view, NSView *in) {
	CGFloat lowest = 0;
	for (NSView *child in view.subviews) {
		if ([child isKindOfClass:ArcModGoogleRow.class]) continue;
		if ([NSStringFromClass(child.class) containsString:@"KeyViewProxy"] && !NSIsEmptyRect(child.frame)) lowest = MAX(lowest, Down(in, [in convertRect:child.bounds fromView:child]));
		lowest = MAX(lowest, LowestButton(child, in));
	}
	return lowest;
}
// Arc's tab is SwiftUI and scrolls when the screen is too short for it. The row goes beside the page in the part that scrolls, and so moves with it. For its room, the tab
// gets that much more of a safe area at its bottom, which lets it scroll further, and the window grows if the screen has the space. What's Arc's stays where it was.
static void PlaceRow(NSWindow *window, NSRect before, int tries) {
	if (!window.visible || ![window.toolbar.selectedItemIdentifier isEqual:@"links"]) return;
	NSView *hosting = Hosting(window);
	NSScrollView *scroll = Scroll(hosting);
	NSView *page = scroll ? scroll.documentView : hosting, *in = scroll ? scroll.contentView : hosting;
	CGFloat button = page ? LowestButton(in, page) : 0, tall = NSHeight(page.bounds);
	// Arc animates the change of tabs, so it has to have stood still.
	if (!page || button < 100 || button + kRowHeight / 2 > tall + 1 || !NSEqualRects(window.frame, before) || window.inLiveResize) {
		NSRect now = window.frame;
		if (tries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ PlaceRow(window, now, tries - 1); });
		else Log([NSString stringWithFormat:@"Links isn't the expected tab (%.0f of %.0f); Google's accounts are only in the ArcMod tab", button, tall]);
		return;
	}
	if (NSWidth(page.bounds) < kWidth) return Log(@"no room in Links; Google's accounts are only in the ArcMod tab");
	ArcModGoogleRow *row = gRow.superview == in ? gRow : nil;
	BOOL fresh = !row;
	if (fresh) {
		[gRow removeFromSuperview];
		row = [ArcModGoogleRow new];
		row.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin;
		[in addSubview:row];
		gRow = row;
		NSEdgeInsets insets = hosting.additionalSafeAreaInsets;
		insets.bottom += kRowHeight + kRoom;
		hosting.additionalSafeAreaInsets = insets;
	}
	void (^put)(void) = ^{
		CGFloat top = round(LowestButton(in, page) + kRowHeight / 2 + kRoom);
		NSRect place = NSMakeRect((NSWidth(page.bounds) - kWidth) / 2, page.flipped ? top : NSHeight(page.bounds) - top - kRowHeight, kWidth, kRowHeight);
		row.frame = in == page ? place : [in convertRect:place fromView:page];
	};
	NSRect frame = window.frame, screen = window.screen ? window.screen.visibleFrame : NSInsetRect(frame, 0, -1000);
	// SwiftUI may have sized the window for its new safe area by itself.
	CGFloat hidden = scroll ? NSHeight(page.frame) + scroll.contentInsets.top + scroll.contentInsets.bottom - NSHeight(in.frame) : fresh ? kRowHeight + kRoom : 0, room = NSMinY(frame) - NSMinY(screen), more = MIN(hidden, MIN(room, kRowHeight + kRoom));
	if (more > 0.5) {
		frame.size.height += more, frame.origin.y -= more;
		[window setFrame:frame display:YES animate:NO];
	}
	[window.contentView layoutSubtreeIfNeeded];
	put();
	// Arc's page is measured again after its safe area has changed.
	dispatch_async(dispatch_get_main_queue(), ^{ if (row.superview == in) put(); });
}
void ArcModExtendLinksPane(NSWindow *settings) {
	if ([settings.toolbar.selectedItemIdentifier isEqual:@"links"]) PlaceRow(settings, NSZeroRect, 20);
}
