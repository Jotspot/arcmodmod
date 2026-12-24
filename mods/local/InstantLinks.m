#import "InstantLinks.h"
#import "ServicePolicy.h"
#import "TidyTabs.h"
#import <objc/runtime.h>

// For each of an Instant Link's searches (TidyTabs.m), Arc downloads Google's result page and takes the first links from it
// (WebSearch.GoogleSearchEngine, 0x102b8e3e0). Google now builds that page with scripts, so Arc finds nothing in it and says "Oops,
// something went wrong". Give it a page made here instead, with one link: the page's own address when an agent knew it (TidyTabs.m), or else
// Google's "I'm Feeling Lucky", which leads to the first result from the tab it opens in. Nothing is downloaded. (Arc's other reader, a hidden web view, needs a flag from its servers.)
// Google stops on the way at a "Redirect Notice". This goes on from there, once for each tab.

static int gOwed; // links made whose notice may still come. On the main thread.
static CFAbsoluteTime gMadeAt;
static const CFTimeInterval kNoticeSeconds = 60;

static BOOL IsGoogle(NSURL *url) {
	return [url.scheme isEqual:@"https"] && [url.host rangeOfString:@"^www\\.google\\.[a-z]{2,3}(\\.[a-z]{2})?$" options:NSRegularExpressionSearch].location != NSNotFound;
}
static NSString *Parameter(NSURL *url, NSString *name) {
	for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) if ([item.name isEqual:name] && item.value.length) return item.value;
	return nil;
}

static NSString *Escaped(NSString *text) {
	for (NSArray<NSString *> *pair in @[@[@"&", @"&amp;"], @[@"<", @"&lt;"], @[@">", @"&gt;"], @[@"\"", @"&quot;"]]) text = [text stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
	return text;
}
static NSMutableDictionary<NSString *, NSString *> *gAddresses; // by search, for links being made: the page's address, or empty. Guarded by NSURLProtocol's class.
static NSString *PageWithLink(NSString *search, NSString *address) {
	return [NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><title>%1$@</title><div id=\"main\"><div><a href=\"%2$@\"><h3>%1$@</h3></a></div></div>", Escaped(search), Escaped(address)];
}
static NSString *PageForSearch(NSString *search) {
	NSString *address;
	@synchronized (NSURLProtocol.class) { address = gAddresses[search]; }
	if (address.length) return PageWithLink(search, address);
	NSURLComponents *lucky = [NSURLComponents componentsWithString:@"https://www.google.com/search"];
	lucky.queryItems = @[[NSURLQueryItem queryItemWithName:@"btnI" value:@"1"], [NSURLQueryItem queryItemWithName:@"q" value:search]];
	// "+" is a space to Google, and NSURLComponents leaves it as it is.
	lucky.percentEncodedQuery = [lucky.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
	return PageWithLink(search, lucky.string);
}

@interface ArcModSearchPage : NSURLProtocol
@end
@implementation ArcModSearchPage {
	BOOL _stopped;
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
	// Arc's reader says it's this old Chrome, and nothing else does.
	return IsGoogle(request.URL) && [request.URL.path isEqual:@"/search"] && Parameter(request.URL, @"q")
		&& [[request valueForHTTPHeaderField:@"User-Agent"] containsString:@"Mac OS X 13_4) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0"];
}
+ (BOOL)canInitWithTask:(NSURLSessionTask *)task { return [self canInitWithRequest:task.currentRequest]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
	// Finding results takes a while, and this thread has other loads to run. What the client hears has to come from it, though.
	NSThread *thread = NSThread.currentThread;
	NSString *search = Parameter(self.request.URL, @"q");
	BOOL pictures = Parameter(self.request.URL, @"tbm") || Parameter(self.request.URL, @"udm");
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString *page = pictures ? @"<!doctype html><title></title>" : PageForSearch(search);
		[self performSelector:@selector(answerWith:) onThread:thread withObject:page waitUntilDone:NO modes:@[NSDefaultRunLoopMode, NSRunLoopCommonModes]];
	});
}
- (void)answerWith:(NSString *)page {
	if (_stopped) return;
	NSURL *url = self.request.URL;
	[self.client URLProtocol:self didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1"
		headerFields:@{@"Content-Type": @"text/html; charset=utf-8"}] cacheStoragePolicy:NSURLCacheStorageNotAllowed];
	[self.client URLProtocol:self didLoadData:[page dataUsingEncoding:NSUTF8StringEncoding]];
	[self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading { _stopped = YES; }
@end

@protocol ArcModLinkNavigation
- (id)load:(NSURL *)url initiatorOrigin:(id)origin;
@end
// Goes on to the page the notice names, as if its address had been typed. A script on the notice would do it as a link: Arc opens
// links that leave a folder's tab in a new Today tab, and the notice stays. So this loads it from outside the page, once per tab.
static char kWentOn;
static void GoOn(id contents, NSURL *notice) {
	NSURL *target = [NSURL URLWithString:Parameter(notice, @"q") ?: Parameter(notice, @"url") ?: @""];
	id navigation = [contents valueForKey:@"navigationController"];
	if (![@[@"https", @"http"] containsObject:target.scheme.lowercaseString ?: @""] || !target.host.length || ![navigation respondsToSelector:@selector(load:initiatorOrigin:)]) return;
	[(id<ArcModLinkNavigation>)navigation load:target initiatorOrigin:nil];
}
static void (*gOriginalSetUrl)(id, SEL, NSURL *);
static void SetUrl(id self, SEL command, NSURL *url) {
	gOriginalSetUrl(self, command, url);
	if (gOwed <= 0 || ![url isKindOfClass:NSURL.class] || ![url.path isEqual:@"/url"] || !IsGoogle(url) || objc_getAssociatedObject(self, &kWentOn)) return;
	if (CFAbsoluteTimeGetCurrent() - gMadeAt > kNoticeSeconds) { gOwed = 0; return; }
	gOwed--;
	objc_setAssociatedObject(self, &kWentOn, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	__weak id weakSelf = self;
	dispatch_async(dispatch_get_main_queue(), ^{ id contents = weakSelf; if (contents) GoOn(contents, url); });
}
static void Made(NSArray<NSString *> *searches, NSDictionary<NSString *, NSString *> *addresses) {
	@synchronized (NSURLProtocol.class) {
		if (!gAddresses || gAddresses.count > 100) gAddresses = [NSMutableDictionary new];
		for (NSString *search in searches) gAddresses[search] = addresses[search] ?: @""; // an older one may be gone by now
	}
	NSUInteger count = searches.count - addresses.count;
	dispatch_async(dispatch_get_main_queue(), ^{
		BOOL recent = CFAbsoluteTimeGetCurrent() - gMadeAt <= kNoticeSeconds;
		gOwed = (int)MIN((recent ? MAX(gOwed, 0) : 0) + count, 16u);
		gMadeAt = CFAbsoluteTimeGetCurrent();
	});
}

void ArcModInstallInstantLinks(void) {
	Class contents = NSClassFromString(@"ArcWebContents");
	Method setUrl = class_getInstanceMethod(contents, NSSelectorFromString(@"setUrl:"));
	if (!setUrl || ![contents instancesRespondToSelector:NSSelectorFromString(@"navigationController")]) {
		fprintf(stderr, "[ArcMod] instant links: the engine isn't the expected one; Arc's own way is left as it is\n");
		return;
	}
	ArcModAnswerRequests(ArcModSearchPage.class);
	gOriginalSetUrl = (void (*)(id, SEL, NSURL *))method_setImplementation(setUrl, (IMP)SetUrl);
	ArcModInstantLinksMade = Made;
}
