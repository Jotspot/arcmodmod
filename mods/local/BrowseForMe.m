#import "BrowseForMe.h"
#import "BrowseForMePage.h"
#import "Log.h"
#import "PageRequests.h"
#import "PageText.h"
#import "TidyTabs.h"
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

// Browse for Me: a search whose results are read and written up as a page. Arc's Command Bar row, its tab and its address are its own; the work is done here.
// Arc's own way (0x100415508) covers the tab with a native view, loads the page it wrote for search.arc.net, and starts searching once that has loaded.
// ArcMod runs its own search, layers the cursors over Arc's cover, and uncovers the report after its first paint. Arc's cover is the only animation:
// the page itself has none, so there's nothing to switch between when the cover comes a moment before or after the page.

BOOL ArcModBrowseForMeOn(void) { return [NSUserDefaults.standardUserDefaults boolForKey:ArcModBrowseForMeKey]; }

static void Log(NSString *text) { ArcModLogLine(@"browse for me", text); }

static NSString *Plain(NSString *html) {
	html = ArcModWithoutEntities([html stringByReplacingOccurrencesOfString:@"<[^>]*>" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, html.length)]);
	html = [html stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, html.length)];
	return [html stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
static NSString *First(NSString *pattern, NSString *text) {
	NSTextCheckingResult *match = [[NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionDotMatchesLineSeparators error:NULL] firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
	return match && [match rangeAtIndex:1].location != NSNotFound ? [text substringWithRange:[match rangeAtIndex:1]] : nil;
}

// DuckDuckGo's page for browsers without scripts. Its ads lead through duckduckgo.com/y.js.
static NSArray<NSArray<NSString *> *> *ResultsInPage(NSString *html) {
	NSMutableArray<NSArray<NSString *> *> *results = [NSMutableArray new];
	NSArray<NSString *> *parts = [html componentsSeparatedByString:@"class=\"result__a\""];
	for (NSString *part in [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)]) {
		NSString *address = Plain(First(@"^[^>]*?href=\"([^\"]+)\"", part) ?: @""), *title = Plain(First(@"^[^>]*>(.*?)</a>", part) ?: @"");
		NSURLComponents *link = [NSURLComponents componentsWithString:[address hasPrefix:@"//"] ? [@"https:" stringByAppendingString:address] : address];
		if ([link.host hasSuffix:@"duckduckgo.com"] && [link.path isEqual:@"/l/"])
			for (NSURLQueryItem *item in link.queryItems) if ([item.name isEqual:@"uddg"] && item.value) link = [NSURLComponents componentsWithString:item.value];
		if (![@[@"https", @"http"] containsObject:link.scheme ?: @""] || !link.host.length || [link.host hasSuffix:@"duckduckgo.com"] || !title.length) continue;
		[results addObject:@[title, link.string, Plain(First(@"class=\"result__snippet\"[^>]*>(.*?)</a>", part) ?: @"")]];
		if (results.count == 10) break;
	}
	return results;
}

// No cookies: nothing about the user but the search.
static NSURLSession *Session(NSTimeInterval seconds) {
	NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	configuration.timeoutIntervalForResource = seconds;
	configuration.HTTPAdditionalHeaders = @{@"User-Agent": @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", @"Accept": @"text/html,*/*"};
	return [NSURLSession sessionWithConfiguration:configuration];
}
static NSArray<NSArray<NSString *> *> *WebResults(NSString *search) {
#ifdef ARCMOD_BROWSE_TEST
	return ArcModAgentSearch(search);
#endif
	NSURLComponents *address = [NSURLComponents componentsWithString:@"https://html.duckduckgo.com/html/"];
	address.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:search]];
	address.percentEncodedQuery = [address.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
	NSURLSession *session = Session(5);
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	__block NSString *html;
	[[session dataTaskWithURL:address.URL completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
		if ([response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200) html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
		dispatch_semaphore_signal(done);
	}] resume];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
	[session finishTasksAndInvalidate];
	NSArray<NSArray<NSString *> *> *results = html ? ResultsInPage(html) : @[];
	// It turns a search away now and then. The agents can search too, only slower.
	Log([NSString stringWithFormat:@"the web search found %lu pages%@", (unsigned long)results.count, results.count ? @"" : @"; asking an agent to search"]);
	return results.count ? results : ArcModAgentSearch(search);
}

static NSDictionary *Results(NSArray<NSArray<NSString *> *> *results) {
	NSMutableArray *pages = [NSMutableArray new];
	for (NSArray<NSString *> *result in results) [pages addObject:@{@"title": result[0], @"url": result[1]}];
	return @{@"k": @"results", @"pages": pages};
}

#pragma mark - A search

static const NSUInteger kQuestionCharacters = 2000, kTurnsKept = 6;
static const NSUInteger kPagesRead = 6, kPageCharacters = 12000, kPageBytes = 4000000;
static const NSTimeInterval kReadSeconds = 3.5, kAbandonedSeconds = 30, kCoverFadeSeconds = 0.35;

// Arc's covers, one for each window that has shown one. They come from one call site in WindowContentViewController, right after it loads the address.
static NSHashTable<NSView *> *gBrowseCovers;
static char kCoverOwner, kCoverFreshUntil; // the latter: an uptime, 0 once it has been shown
@class ArcModBrowse;
static NSHashTable<ArcModBrowse *> *gCoverSearches; // those that want one

static BOOL CoverMatchesPage(NSView *cover, NSView *page) {
	NSView *container = cover.superview;
	if (!container || !page.window || cover.window != page.window || ![page isDescendantOf:container] || page.hiddenOrHasHiddenAncestor) return NO;
	NSRect frame = [cover convertRect:cover.bounds toView:nil], rect = [page convertRect:page.bounds toView:nil];
	return !NSIsEmptyRect(rect) && NSContainsRect(NSInsetRect(frame, -4, -4), rect) && NSContainsRect(NSInsetRect(rect, -4, -4), frame);
}

@interface WKWebView (ArcModBrowseTransparency)
// WebKit's macOS transparency selector. Checked before putting the cursors over the cover.
- (void)_setDrawsBackground:(BOOL)drawsBackground;
@end
@interface ArcModBrowseCursorView : WKWebView
@end
@implementation ArcModBrowseCursorView
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
@end

/// One search, from its results to the finished page. What happens is a list of events, which the tab's page asks for (see BrowseForMePage.h). On the main thread.
@interface ArcModBrowse : NSObject <WKNavigationDelegate>
/// The search is about to run, or runs, in this page: Arc's cover belongs over it whenever both are on screen, until the report is revealed.
- (void)expectCoverForPage:(NSView *)page;
/// Puts Arc's cover over the page if they're on screen together.
- (BOOL)takeCover:(NSView *)cover;
/// Whether the page this has covered is still under its cover.
- (BOOL)stillCovers;
/// Takes the cover off at once. It comes back with the page if the search still wants it.
- (void)leaveCover;
/// The tab went elsewhere.
- (void)stopCovering;
- (void)revealReport;
/// Asks about the finished report. Its answer comes with the events. An empty question stops the one being answered.
- (void)ask:(NSString *)question;
/// Calls back with the events after the first `from`, as JSON: at once when there are some, or else when there are, or after a while with none.
- (void)eventsFrom:(NSUInteger)from then:(void (^)(NSString *json))answer;
@end
@implementation ArcModBrowse {
	NSString *_search;
	NSMutableArray<NSDictionary *> *_events;
	NSMutableArray<void (^)(void)> *_waiting;
	void (^_cancel)(void);
	CFAbsoluteTime _asked;
	NSTimeInterval _coverExpectedAt;
	__weak NSView *_nativeCover, *_page;
	ArcModBrowseCursorView *_cursorView;
	NSArray<NSDictionary *> *_cursorResults; // still to be brought in
	NSUInteger _round; // goes up when it's started over; what an earlier round still sends is dropped
	NSMutableString *_written;                                // the report
	NSMutableSet<NSString *> *_read;                          // the pages that were given to an agent
	NSMutableArray<NSDictionary<NSString *, NSString *> *> *_talk; // questions and their answers
	void (^_cancelAnswer)(void);
	NSUInteger _question;                                     // the number of the last one
	BOOL _answering;
	BOOL _running, _whole, _wantsCover, _watchingCover, _cursorReady, _cursorPlaying, _cursorsShown, _revealRequested, _triedDirectCover;
}
- (instancetype)initWithSearch:(NSString *)search {
	if ((self = [super init])) { _search = search; _events = [NSMutableArray new]; _waiting = [NSMutableArray new]; _written = [NSMutableString new]; _talk = [NSMutableArray new]; _read = [NSMutableSet new]; }
	return self;
}
- (void)removeCursorView {
	[_cursorView removeFromSuperview];
	_cursorView.navigationDelegate = nil;
	_cursorView = nil;
	_cursorResults = nil;
	_cursorReady = NO;
	_cursorPlaying = NO;
}
- (void)leaveCover {
	NSView *cover = _nativeCover;
	_nativeCover = nil;
	[self removeCursorView];
	if (cover && objc_getAssociatedObject(cover, &kCoverOwner) == self) {
		cover.hidden = YES;
		objc_setAssociatedObject(cover, &kCoverOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
}
- (void)stopCovering {
	_wantsCover = NO;
	[self leaveCover];
}
// The report is painted under the cover by now: the cover and the cursors fade together.
- (void)fadeCover {
	_wantsCover = NO;
	NSView *cover = _nativeCover, *cursors = _cursorView;
	if (!cover || cover.hidden || objc_getAssociatedObject(cover, &kCoverOwner) != self) { [self leaveCover]; return; }
	_nativeCover = nil;
	_cursorView.navigationDelegate = nil;
	_cursorView = nil;
	[self removeCursorView];
	objc_setAssociatedObject(cover, &kCoverOwner, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
		context.duration = kCoverFadeSeconds;
		cover.animator.alphaValue = 0;
		cursors.animator.alphaValue = 0;
	} completionHandler:^{
		[cursors removeFromSuperview];
		if (objc_getAssociatedObject(cover, &kCoverOwner)) return; // another search has it already
		cover.hidden = YES;
		cover.alphaValue = 1;
	}];
}
- (void)revealReport {
	_revealRequested = YES;
	if (!_cursorResults.count && !_cursorPlaying) { [self fadeCover]; return; }
	// The cursors take up to three seconds. The report doesn't wait for ones that got stuck.
	NSUInteger round = _round;
	__weak ArcModBrowse *weakSelf = self;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		ArcModBrowse *browse = weakSelf;
		if (browse && round == browse->_round && browse->_wantsCover) [browse fadeCover];
	});
}
- (void)playCursorsWhenReady {
	if (!_cursorReady || !_cursorResults.count) return;
	ArcModBrowseCursorView *view = _cursorView;
	NSArray *results = _cursorResults;
	BOOL still = _cursorsShown; // back on a tab that has shown them: only the icons they brought
	_cursorResults = nil;
	_cursorPlaying = YES;
	_cursorsShown = YES;
	__weak ArcModBrowse *weakSelf = self;
	[view callAsyncJavaScript:@"await window.arcmodAnimateResults(results, still)" arguments:@{@"results": results, @"still": @(still)}
		inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(__unused id value, NSError *error) {
		ArcModBrowse *browse = weakSelf;
		if (!browse || !view || browse->_cursorView != view) return;
		if (error) Log(@"the native cover's cursor animation could not play");
		browse->_cursorPlaying = NO;
		if (browse->_revealRequested) [browse revealReport];
	}];
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(__unused WKNavigation *)navigation {
	if (webView != _cursorView) return;
	_cursorReady = YES;
	webView.hidden = NO;
	[self playCursorsWhenReady];
}
- (void)cursorViewFailed:(WKWebView *)webView {
	if (webView != _cursorView) return;
	[self removeCursorView];
	if (_revealRequested) [self revealReport];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
	[self cursorViewFailed:webView];
}
- (void)webView:(WKWebView *)webView didFailNavigation:(__unused WKNavigation *)navigation withError:(__unused NSError *)error {
	[self cursorViewFailed:webView];
}
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(__unused WKNavigation *)navigation withError:(__unused NSError *)error {
	[self cursorViewFailed:webView];
}
- (BOOL)stillCovers {
	NSView *cover = _nativeCover;
	return cover && !cover.hidden && CoverMatchesPage(cover, _page);
}
- (BOOL)takeCover:(NSView *)cover {
	if (!_wantsCover || _nativeCover || !CoverMatchesPage(cover, _page)) return NO;
	ArcModBrowse *owner = objc_getAssociatedObject(cover, &kCoverOwner);
	if (owner == self || [owner stillCovers]) return NO;
	[owner leaveCover]; // a tab that has just gone from the screen
	objc_setAssociatedObject(cover, &kCoverOwner, self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(cover, &kCoverFreshUntil, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	_nativeCover = cover;
	// Ends a fade that's under way.
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) { context.duration = 0; cover.animator.alphaValue = 1; }];
	cover.hidden = NO;
	[self addCursorView];
	Log(@"showing Arc's cover");
	return YES;
}
- (void)addCursorView {
	NSView *cover = _nativeCover;
	if (![ArcModBrowseCursorView instancesRespondToSelector:@selector(_setDrawsBackground:)]) return;
	WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
	configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
	_cursorView = [[ArcModBrowseCursorView alloc] initWithFrame:cover.frame configuration:configuration];
	[_cursorView _setDrawsBackground:NO];
	_cursorView.hidden = YES;
	_cursorView.navigationDelegate = self;
	[cover.superview addSubview:_cursorView positioned:NSWindowAbove relativeTo:cover];
	for (NSDictionary *event in _events) if ([event[@"k"] isEqual:@"results"]) _cursorResults = event[@"pages"];
	[_cursorView loadHTMLString:kBrowseForMeCursorOverlay baseURL:nil];
}
- (void)expectCoverForPage:(NSView *)page {
	if (page) _page = page;
	if (_running || _whole) return; // covered already, or its report is there
	_coverExpectedAt = NSProcessInfo.processInfo.systemUptime;
	if (_wantsCover || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
	_wantsCover = YES;
	_revealRequested = NO;
	_cursorsShown = NO;
	_triedDirectCover = NO;
	if (!gCoverSearches) gCoverSearches = [NSHashTable weakObjectsHashTable];
	[gCoverSearches addObject:self];
	if (!_watchingCover) { _watchingCover = YES; [self watchCover]; }
}
// The cover is Arc's, one for a window, and this tab can go off the screen and come back.
- (void)watchCover {
	if (!_wantsCover) { _watchingCover = NO; return; }
	NSTimeInterval waited = NSProcessInfo.processInfo.systemUptime - _coverExpectedAt;
	if (!_running && !_events.count && waited > kAbandonedSeconds) { // the page never asked for anything
		_watchingCover = NO;
		[self stopCovering];
		return;
	}
	if (_nativeCover && ![self stillCovers]) [self leaveCover];
	if (!_nativeCover) for (NSView *cover in gBrowseCovers.allObjects) if ([self takeCover:cover]) break;
	if (!_nativeCover && !_triedDirectCover && waited >= 0.15 && _page.window && !_page.hiddenOrHasHiddenAncestor) {
		_triedDirectCover = YES;
		void EnsureCoverForPage(NSView *page);
		EnsureCoverForPage(_page);
	}
	if (_cursorView && !NSEqualRects(_cursorView.frame, _nativeCover.frame)) _cursorView.frame = _nativeCover.frame;
	__weak ArcModBrowse *weakSelf = self;
	int64_t milliseconds = waited < 2 && !_nativeCover ? 16 : 100;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, milliseconds * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [weakSelf watchCover]; });
}
- (void)eventsFrom:(NSUInteger)from then:(void (^)(NSString *))answer {
	_asked = CFAbsoluteTimeGetCurrent();
	// Reloading shows a finished page again, and starts one over that failed or was left.
	if (!_running && !_whole && (!from || !_events.count)) [self start];
	__block BOOL answered = NO;
	void (^reply)(void) = ^{
		if (answered) return;
		answered = YES;
		NSArray *news = from < self->_events.count ? [self->_events subarrayWithRange:NSMakeRange(from, self->_events.count - from)] : @[];
		answer([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:news options:0 error:NULL] encoding:NSUTF8StringEncoding]);
	};
	if (from < _events.count) { reply(); return; }
	[_waiting addObject:reply];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), reply);
}
- (void)add:(NSDictionary *)event round:(NSUInteger)round {
	dispatch_async(dispatch_get_main_queue(), ^{
		if (round != self->_round || !self->_running) return;
		if (self->_cursorView && [event[@"k"] isEqual:@"results"]) {
			self->_cursorResults = event[@"pages"];
			[self playCursorsWhenReady];
		}
		[self->_events addObject:event];
		[self note:event];
		if ([event[@"k"] isEqual:@"text"]) [self->_written appendString:event[@"t"]];
		if ([event[@"k"] isEqual:@"done"]) self->_whole = YES;
		if ([@[@"done", @"failed"] containsObject:event[@"k"]]) {
			self->_running = NO;
			self->_cancel = nil;
			if (self->_wantsCover) { // in case the page never asks for its report to be shown
				__weak ArcModBrowse *weakSelf = self;
				dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
					ArcModBrowse *browse = weakSelf;
					if (browse && round == browse->_round && browse->_wantsCover) [browse fadeCover];
				});
			}
		}
		[self tellPage];
	});
}
- (void)note:(NSDictionary *)event {
	if ([event[@"k"] isEqual:@"read"]) [_read addObject:event[@"url"]];
}
- (void)tellPage {
	NSArray<void (^)(void)> *waiting = [_waiting copy];
	[_waiting removeAllObjects];
	for (void (^reply)(void) in waiting) reply();
}

- (void)ask:(NSString *)question {
	question = [question stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (!question.length) {
		if (_cancelAnswer) _cancelAnswer();
		return;
	}
	if (!_whole || _answering) return;
	if (question.length > kQuestionCharacters) question = [question substringWithRange:[question rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, kQuestionCharacters)]];
	NSNumber *number = @(++_question);
	NSUInteger round = _round;
	_answering = YES;
	_asked = CFAbsoluteTimeGetCurrent();
	[_events addObject:@{@"k": @"asked", @"n": number, @"t": question}];
	[self tellPage];
	[self watchAnswer:number];
	NSArray *talk = _talk.count > kTurnsKept ? [_talk subarrayWithRange:NSMakeRange(_talk.count - kTurnsKept, kTurnsKept)] : _talk;
	NSArray *earlier = [@[@{@"question": _search, @"answer": [_written copy]}] arrayByAddingObjectsFromArray:talk];
	NSSet<NSString *> *known = [_read copy];
	void (^say)(NSDictionary *) = ^(NSDictionary *event) {
		NSMutableDictionary *numbered = [event mutableCopy];
		numbered[@"n"] = number;
		dispatch_async(dispatch_get_main_queue(), ^{
			if (round != self->_round) return;
			[self note:event];
			[self->_events addObject:numbered];
			[self tellPage];
		});
	};
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		__block BOOL stopped = NO;
		void (^begun)(void (^)(void)) = ^(void (^cancel)(void)) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (stopped) cancel();
				else self->_cancelAnswer = ^{ stopped = YES; cancel(); };
			});
		};
		NSMutableString *written = [NSMutableString new];
		NSString *search = ArcModFollowUpSearch(earlier, question, begun);
		BOOL whole = NO;
		NSArray<NSArray<NSString *> *> *results = @[];
		if (!stopped) {
			// Pages that weren't read before come first.
			NSPredicate *new = [NSPredicate predicateWithBlock:^BOOL(NSArray<NSString *> *result, __unused NSDictionary *bindings) { return ![known containsObject:result[1]]; }];
			NSArray *found = WebResults(search);
			results = [[found filteredArrayUsingPredicate:new] arrayByAddingObjectsFromArray:[found filteredArrayUsingPredicate:[NSCompoundPredicate notPredicateWithSubpredicate:new]]];
			say(Results(results));
		}
		NSString *pages = stopped ? @"" : [self read:results say:say];
		if (!stopped) {
			say(@{@"k": @"writing"});
			whole = ArcModWriteFollowUp(earlier, question, pages, ^(NSString *json) { [written appendString:json]; say(@{@"k": @"text", @"t": json}); }, begun);
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			self->_answering = NO;
			self->_cancelAnswer = nil;
			if (whole && round == self->_round) [self->_talk addObject:@{@"question": question, @"answer": [written copy]}];
			say(whole ? @{@"k": @"done"} : @{@"k": @"failed", @"why": stopped ? @"Stopped." : @"The agent couldn’t answer this. Check Settings → Max, then ask again."});
		});
	});
}
// As with a search: nobody waits for an answer whose tab is gone.
- (void)watchAnswer:(NSNumber *)number {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		if (!self->_answering || number.unsignedIntegerValue != self->_question) return;
		if (CFAbsoluteTimeGetCurrent() - self->_asked < kAbandonedSeconds) return [self watchAnswer:number];
		if (self->_cancelAnswer) self->_cancelAnswer();
	});
}
// The tab was closed, or shows something else by now: nobody waits for this any more.
- (void)watchRound:(NSUInteger)round {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		if (round != self->_round || !self->_running) return;
		if (CFAbsoluteTimeGetCurrent() - self->_asked < kAbandonedSeconds) { [self watchRound:round]; return; }
		Log(@"stopped a search whose tab is gone");
		if (self->_cancel) self->_cancel();
		[self add:@{@"k": @"failed", @"why": @"This was stopped while the tab was asleep. Reload to start it again."} round:round]; // for a tab that wakes up
	});
}
- (void)start {
	NSUInteger round = ++_round;
	_running = YES;
	[_events removeAllObjects];
	[_talk removeAllObjects];
	[_read removeAllObjects];
	[_written setString:@""];
	[self watchRound:round];
	NSString *search = _search;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSDate *started = NSDate.date;
		NSArray<NSArray<NSString *> *> *results = WebResults(search);
		[self add:Results(results) round:round];
		NSString *pages = [self read:results say:^(NSDictionary *event) { [self add:event round:round]; }];
		Log([NSString stringWithFormat:@"read %lu characters in %.1f s", (unsigned long)pages.length, -started.timeIntervalSinceNow]);
		[self add:@{@"k": @"writing"} round:round];
		BOOL whole = ArcModWriteReport(search, pages, ^(NSString *json) { [self add:@{@"k": @"text", @"t": json} round:round]; }, ^(void (^cancel)(void)) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (round == self->_round && self->_running) self->_cancel = cancel;
				else cancel();
			});
		});
		Log([NSString stringWithFormat:@"%@ after %.1f s", whole ? @"finished" : @"couldn't finish", -started.timeIntervalSinceNow]);
		[self add:whole ? @{@"k": @"done"} : @{@"k": @"failed", @"why": results.count ? @"The agent couldn't write this page. These are the results it had." : @"Nothing came back for this one. Check your connection and Settings → Max, then reload."} round:round];
	});
}
// The first pages' words, for the agent. Slow ones are left out.
- (NSString *)read:(NSArray<NSArray<NSString *> *> *)results say:(void (^)(NSDictionary *event))say {
	NSURLSession *session = Session(kReadSeconds);
	dispatch_group_t all = dispatch_group_create();
	NSMutableDictionary<NSNumber *, NSString *> *texts = [NSMutableDictionary new];
	NSUInteger count = MIN(kPagesRead, results.count);
	for (NSUInteger i = 0; i < count; i++) {
		NSString *address = results[i][1];
		NSURL *url = [NSURL URLWithString:address];
		if (!url) continue;
		dispatch_group_enter(all);
		[[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
			BOOL fine = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200 && data.length && data.length < kPageBytes && [response.MIMEType containsString:@"html"];
			NSString *html = fine ? ArcModDecodedPage(data, response.textEncodingName) : nil, *text = html ? ArcModPageText(html) : @"";
			if (text.length > 200) {
				if (text.length > kPageCharacters) text = [text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, kPageCharacters)]];
				@synchronized (texts) { texts[@(i)] = [NSString stringWithFormat:@"<page url='%@'>\n%@\n</page>\n", [address stringByReplacingOccurrencesOfString:@"'" withString:@"%27"], text]; }
				say(@{@"k": @"read", @"url": address, @"text": text, @"image": ArcModPagePicture(html, response.URL ?: url).absoluteString ?: @""});
			}
			dispatch_group_leave(all);
		}] resume];
	}
	dispatch_group_wait(all, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kReadSeconds + 0.5) * NSEC_PER_SEC)));
	[session invalidateAndCancel];
	NSMutableString *pages = [NSMutableString new];
	@synchronized (texts) {
		for (NSUInteger i = 0; i < results.count; i++) {
			if (texts[@(i)]) [pages appendString:texts[@(i)]];
			else if (results[i][2].length) [pages appendFormat:@"<page url='%@'>\n%@\n%@\n</page>\n", [results[i][1] stringByReplacingOccurrencesOfString:@"'" withString:@"%27"], results[i][0], results[i][2]]; // what the search said of it
		}
	}
	return pages;
}
@end

/// Arc is about to show its cover, over a page it has just told to load. Called by the patch at 0x1004171b0 in place of setHidden:NO.
__attribute__((visibility("default"), used))
void ArcModRegisterBrowseCover(NSView *cover) {
	if (!NSThread.isMainThread || !ArcModBrowseForMeOn()) { cover.hidden = YES; return; }
	if (!gBrowseCovers) gBrowseCovers = [NSHashTable weakObjectsHashTable];
	[gBrowseCovers addObject:cover];
	if (!objc_getAssociatedObject(cover, &kCoverFreshUntil)) objc_setAssociatedObject(cover, &kCoverFreshUntil, @(NSProcessInfo.processInfo.systemUptime + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	ArcModBrowse *owner = objc_getAssociatedObject(cover, &kCoverOwner);
	if (NSIsEmptyRect(cover.bounds)) [cover.superview layoutSubtreeIfNeeded]; // just made
	if ([owner stillCovers]) return;
	for (ArcModBrowse *browse in gCoverSearches.allObjects) if ([browse takeCover:cover]) return;
	// No search wants it here now, such as on going back to a finished report. One whose page is on its way to the screen takes it from watchCover.
	if (owner) [owner leaveCover];
	cover.hidden = YES;
}

// If Arc's own async cover trigger (0x100415508 -> 0x100416c24) didn't run for this load (for example on a fast local load,
// first search after launch, or reload), ask WindowContentViewController's LazyViewWithSelf directly so the native glow cover
// still appears instead of falling back to the text-only stage.
void EnsureCoverForPage(NSView *page) {
	if (!NSThread.isMainThread || !page.window || page.hiddenOrHasHiddenAncestor) return;
	NSResponder *owner = nil;
	void **kept = NULL;
	for (NSResponder *responder = page; responder && !kept; responder = responder.nextResponder) {
		Ivar field = class_getInstanceVariable(object_getClass(responder), "_browseForMeLoadingView");
		if (field) { owner = responder; kept = (void **)((char *)(__bridge void *)responder + ivar_getOffset(field)); }
	}
	if (!kept) return;
	if (!*kept) {
		static const uint8_t expected[16] = {0xff, 0x03, 0x02, 0xd1, 0xf6, 0x57, 0x05, 0xa9, 0xf4, 0x4f, 0x06, 0xa9, 0xfd, 0x7b, 0x07, 0xa9};
		const uint8_t *make = (const uint8_t *)_dyld_get_image_header(0) + (0x100423bc8 - 0x100000000);
		if (memcmp(make, expected, sizeof expected) != 0) return;
		void *(*createCover)(void *) = (void *(*)(void *))make;
		*kept = createCover((__bridge void *)owner);
		if (!*kept) return;
		Log(@"made Arc's cover directly");
	}
	ArcModRegisterBrowseCover((__bridge NSView *)*kept);
}

// Arc makes its cover once for a window and keeps it, and the cover's entrance (its glow growing in) plays only in a new one. So before Arc brings the cover
// for a new search, one that has been shown (or stayed hidden, over a finished report) is taken out of WindowContentViewController's LazyViewWithSelf, whose first field is the view or nil. Arc's own
// getter then makes the next one, as it does after launch; everything else in Arc that reads the field checks for nil.
static void RetireUsedCovers(ArcModBrowse *next) {
	if (!NSThread.isMainThread) return;
	for (NSView *cover in gBrowseCovers.allObjects) {
		ArcModBrowse *owner = objc_getAssociatedObject(cover, &kCoverOwner);
		if ((owner && owner == next) || [owner stillCovers]) continue;
		if ([objc_getAssociatedObject(cover, &kCoverFreshUntil) doubleValue] > NSProcessInfo.processInfo.systemUptime) continue;
		void **kept = NULL;
		for (NSResponder *responder = cover.superview; responder && !kept; responder = responder.nextResponder) {
			Ivar field = class_getInstanceVariable(object_getClass(responder), "_browseForMeLoadingView");
			if (field) kept = (void **)((char *)(__bridge void *)responder + ivar_getOffset(field));
		}
		if (!kept || *kept != (__bridge void *)cover) { Log(@"Arc's cover isn't where it's expected; its entrance won't play again"); continue; }
		[owner leaveCover];
		[gBrowseCovers removeObject:cover];
		[cover removeFromSuperview];
		*kept = NULL;
		CFRelease((__bridge CFTypeRef)cover); // the field's own reference; `cover` still has one
	}
}

#pragma mark - The page

// Arc loads https://search.arc.net?type=ask-arc&q=… in the tab, and knows the tab by it. That site no longer has the page, and ArcMod blocks it. So the
// address stays, and the engine's own request interception answers it with the page here: nothing is sent, and the site stays blocked. The page asks for
// what's new at /arcmod on the same address, which is answered the same way. That works in a tab nobody looks at, and needs no script run from outside.

@protocol ArcModPageTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification;
@end
@protocol ArcModPageContents <NSObject>
- (id<ArcModPageTools>)devTools;
- (NSView *)nativeView;
@end
@protocol ArcModPageNavigation
- (id<ArcModPageContents>)owner;
@end

/// A command or an event of the engine's DevTools, as Arc describes one.
@interface ArcModFetchCommand : NSObject
@property(copy, nonatomic) NSString *name, *params;
@end
@implementation ArcModFetchCommand
- (NSString *)domain { return @"Fetch"; }
@end
static ArcModFetchCommand *Fetch(NSString *name, NSDictionary *params) {
	ArcModFetchCommand *command = [ArcModFetchCommand new];
	command.name = name;
	command.params = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:params options:0 error:NULL] encoding:NSUTF8StringEncoding];
	return command;
}

static NSString *Parameter(NSURL *url, NSString *name) {
	for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) if ([item.name isEqual:name]) return item.value;
	return nil;
}
static BOOL IsSite(NSURL *url) { return [url isKindOfClass:NSURL.class] && [url.scheme isEqual:@"https"] && [url.host isEqual:@"search.arc.net"] && [Parameter(url, @"type") isEqual:@"ask-arc"]; }
static BOOL IsPage(NSURL *url) { return IsSite(url) && (url.path.length == 0 || [url.path isEqual:@"/"]); }
static NSString *SearchIn(NSURL *url) {
	NSString *search = [Parameter(url, @"q") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	return search.length > 1000 ? [search substringToIndex:1000] : search;
}

/// What a tab was sent to look for, by search. Only Arc loading such an address adds one: a website that puts one in a frame gets nothing.
@interface ArcModBrowseTab : NSObject
@property (nonatomic, readonly) NSMutableDictionary<NSString *, ArcModBrowse *> *searches;
@property (nonatomic, weak) id<ArcModPageContents> contents;
@property (nonatomic, weak) ArcModBrowse *currentSearch;
@end
@implementation ArcModBrowseTab
- (instancetype)init {
	if ((self = [super init])) _searches = [NSMutableDictionary new];
	return self;
}
@end

// Arc's own font and the artwork of its "Browsing for you" view, from this app. They're named in the page as %font% and so on; without one, the page's own style is left.
static NSString *Data(NSString *type, NSData *data) { return data.length ? [NSString stringWithFormat:@"data:%@;base64,%@", type, [data base64EncodedStringWithOptions:0]] : @""; }
static NSString *Page(void) {
	static NSString *page;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSBundle *(^bundle)(NSString *) = ^NSBundle *(NSString *name) {
			NSURL *place = [NSBundle.mainBundle URLForResource:name withExtension:@"bundle"];
			return place ? [NSBundle bundleWithURL:place] : nil;
		};
		NSData *(^file)(NSString *, NSString *, NSString *) = ^NSData *(NSString *from, NSString *name, NSString *type) {
			NSURL *place = [bundle(from) URLForResource:name withExtension:type];
			return place ? [NSData dataWithContentsOfURL:place] : nil;
		};
		NSData *(^picture)(NSString *, NSString *) = ^NSData *(NSString *from, NSString *name) {
			NSData *tiff = [bundle(from) imageForResource:name].TIFFRepresentation;
			return tiff ? [[NSBitmapImageRep imageRepWithData:tiff] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] : nil;
		};
		NSDictionary<NSString *, NSString *> *art = @{
			@"%font%": Data(@"font/otf", file(@"ARCClients_FontsManager", @"MarlinSoftSQ-ExtraBold", @"otf")),
			@"%favicon%": Data(@"image/png", picture(@"ARC_AskArc", @"AppLogo")),
			@"%logo%": Data(@"image/png", picture(@"ARC_AskArc", @"LoadingArcLogoBlur")),
		};
		NSMutableString *made = [kBrowseForMePage mutableCopy];
		for (NSString *name in art) {
			if (!art[name].length) Log([@"Arc has no " stringByAppendingString:name]);
			[made replaceOccurrencesOfString:name withString:art[name] options:0 range:NSMakeRange(0, made.length)];
		}
		page = made;
	});
	return page;
}

static NSView *PageView(id contents) { return [contents respondsToSelector:@selector(nativeView)] ? [(id<ArcModPageContents>)contents nativeView] : nil; }
static void Reply(id<ArcModPageTools> tools, NSString *request, NSString *type, NSString *body) {
	ArcModFetchCommand *answer = !body ? Fetch(@"failRequest", @{@"requestId": request, @"errorReason": @"NameNotResolved"}) : Fetch(@"fulfillRequest", @{
		@"requestId": request, @"responseCode": @200,
		@"responseHeaders": @[
			@{@"name": @"Content-Type", @"value": type}, @{@"name": @"Cache-Control", @"value": @"no-store"},
			@{@"name": @"Content-Security-Policy", @"value": @"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src https: data:; font-src data:; media-src data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"}],
		@"body": [[body dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0],
	});
	BOOL page = [type hasPrefix:@"text/html"];
	[tools execute:answer completion:^(__unused NSString *result, NSError *error) {
		// The tab can have moved on from a request for news.
		if (error && page) Log([@"the engine didn't take the page: " stringByAppendingString:error.localizedDescription]);
		else if (body && page) Log(@"the page was given to the tab");
	} error:NULL];
}
static NSString *Header(NSDictionary *request, NSString *name) {
	NSDictionary *headers = [request[@"headers"] isKindOfClass:NSDictionary.class] ? request[@"headers"] : @{};
	for (NSString *each in headers) if ([each caseInsensitiveCompare:name] == NSOrderedSame) return headers[each];
	return nil;
}
static void Answer(id<ArcModPageTools> tools, ArcModBrowseTab *tab, NSString *payload) {
	if (!NSThread.isMainThread) {
		__weak id<ArcModPageTools> weakTools = tools;
		__weak ArcModBrowseTab *weakTab = tab;
		dispatch_async(dispatch_get_main_queue(), ^{
			id<ArcModPageTools> later = weakTools;
			if (later) Answer(later, weakTab, payload);
		});
		return;
	}
	id paused = payload ? [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
	if (![paused isKindOfClass:NSDictionary.class] || ![paused[@"requestId"] isKindOfClass:NSString.class]) return;
	NSString *request = paused[@"requestId"];
	id address = [paused[@"request"] isKindOfClass:NSDictionary.class] ? paused[@"request"][@"url"] : nil;
	NSURL *url = [address isKindOfClass:NSString.class] ? [NSURL URLWithString:address] : nil;
	if (url && ![url.host isEqual:@"search.arc.net"]) return; // answered in Notes.m or LowData.m
	ArcModBrowse *browse = IsSite(url) ? tab.searches[SearchIn(url) ?: @""] : nil;
	if (browse && IsPage(url) && [paused[@"resourceType"] isEqual:@"Document"]) {
		if (browse == tab.currentSearch) [browse expectCoverForPage:PageView(tab.contents)];
		Reply(tools, request, @"text/html; charset=utf-8", Page());
	}
	// The engine calls a page's fetch() "XHR".
	else if (browse && [url.path isEqual:@"/arcmod/reveal"] && ![paused[@"resourceType"] isEqual:@"Document"] && [paused[@"request"][@"method"] isEqual:@"POST"]) {
		[browse revealReport];
		Reply(tools, request, @"application/json", @"[]");
	}
	// The header is one that another site's page couldn't send here: the browser would ask first, and that is refused.
	else if (browse && browse == tab.currentSearch && [url.path isEqual:@"/arcmod/ask"] && ![paused[@"resourceType"] isEqual:@"Document"] && [paused[@"request"][@"method"] isEqual:@"POST"]
		&& [Header(paused[@"request"], @"X-ArcMod") isEqual:@"ask"]) {
		id question = paused[@"request"][@"postData"];
		[browse ask:[question isKindOfClass:NSString.class] ? [question stringByRemovingPercentEncoding] : @""];
		Reply(tools, request, @"application/json", @"[]");
	}
	else if (browse && [url.path isEqual:@"/arcmod"] && ![paused[@"resourceType"] isEqual:@"Document"]) {
		__weak id<ArcModPageTools> weakTools = tools;
		[browse eventsFrom:(NSUInteger)MAX(0, Parameter(url, @"from").integerValue) then:^(NSString *json) {
			id<ArcModPageTools> later = weakTools;
			if (later) Reply(later, request, @"application/json", json);
		}];
	} else Reply(tools, request, @"", nil);
}
// From here on, the tab's requests to that site are answered here. It stays that way for reloading and going back.
static char kTab, kNavigationTab;
static void Prepare(id navigation, NSURL *url) {
	NSString *search = IsPage(url) ? SearchIn(url) : nil;
	if (!search.length) {
		ArcModBrowseTab *tab = objc_getAssociatedObject(navigation, &kNavigationTab);
		[tab.currentSearch stopCovering];
		tab.currentSearch = nil;
		return;
	}
	id contents = [navigation respondsToSelector:@selector(owner)] ? [(id<ArcModPageNavigation>)navigation owner] : nil;
	id<ArcModPageTools> tools = [contents respondsToSelector:@selector(devTools)] ? [(id<ArcModPageContents>)contents devTools] : nil;
	if (!tools) { Log(@"the tab has no DevTools; its page can't load"); return; }
	ArcModBrowseTab *tab = objc_getAssociatedObject(tools, &kTab);
	if (tab) {
		if (!tab.searches[search]) tab.searches[search] = [[ArcModBrowse alloc] initWithSearch:search];
		if (tab.currentSearch != tab.searches[search]) [tab.currentSearch stopCovering];
		tab.currentSearch = tab.searches[search];
		RetireUsedCovers(tab.currentSearch);
		[tab.currentSearch expectCoverForPage:PageView(contents)];
		objc_setAssociatedObject(navigation, &kNavigationTab, tab, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		return;
	}
	tab = [ArcModBrowseTab new];
	tab.contents = contents;
	tab.searches[search] = [[ArcModBrowse alloc] initWithSearch:search];
	tab.currentSearch = tab.searches[search];
	__weak id<ArcModPageTools> weakTools = tools;
	__weak ArcModBrowseTab *weakTab = tab;
	NSNumber *identifier = [tools subscribe:Fetch(@"requestPaused", @{}) autoEnable:NO notification:^(__unused NSNumber *subscription, NSString *payload, __unused NSError *error) {
		id<ArcModPageTools> later = weakTools;
		if (later) Answer(later, weakTab, payload);
	}];
	NSError *error;
	BOOL on = identifier && [tools execute:Fetch(@"enable", @{@"patterns": ArcModRequestPatterns(tools, @"https://search.arc.net/*")}) completion:^(__unused NSString *result, NSError *failure) {
		if (failure) Log([@"the engine can't answer for the page: " stringByAppendingString:failure.localizedDescription]);
	} error:&error];
	if (on) {
		objc_setAssociatedObject(tools, &kTab, tab, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		RetireUsedCovers(tab.currentSearch);
		[tab.currentSearch expectCoverForPage:PageView(contents)]; // before Arc brings its cover, so that nothing is seen before it
		objc_setAssociatedObject(navigation, &kNavigationTab, tab, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	else Log([@"the engine can't answer for the page: " stringByAppendingString:error.localizedDescription ?: @"no subscription"]);
}

static id (*gLoad)(id, SEL, NSURL *, id);
static id Load(id self, SEL command, NSURL *url, id origin) {
	Prepare(self, url);
	return gLoad(self, command, url, origin);
}
static id (*gLoadTyped)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL);
static id LoadTyped(id self, SEL command, NSURL *url, id origin, NSInteger transition, BOOL fromAddressBar, BOOL typed) {
	Prepare(self, url);
	return gLoadTyped(self, command, url, origin, transition, fromAddressBar, typed);
}

void ArcModInstallBrowseForMe(void) {
	if (!ArcModBrowseForMeOn()) return; // Arc's flag is read once too
	Class navigation = NSClassFromString(@"ArcWebContentsNavigationController"), tools = NSClassFromString(@"ArcWebContentsDevTools");
	Method load = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:")),
		typed = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"));
	if (!load || !typed || ![navigation instancesRespondToSelector:@selector(owner)] || ![tools instancesRespondToSelector:@selector(execute:completion:error:)]
		|| ![tools instancesRespondToSelector:@selector(subscribe:autoEnable:notification:)]) {
		Log(@"the engine isn't the expected one; its page can't load");
		return;
	}
	gLoad = (id (*)(id, SEL, NSURL *, id))method_setImplementation(load, (IMP)Load);
	gLoadTyped = (id (*)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL))method_setImplementation(typed, (IMP)LoadTyped);
	Log(@"on");
}
