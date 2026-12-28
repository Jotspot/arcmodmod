// Google's own links in previews (HoverShift.m), with stand-ins for the engine's page and for Google. Nothing is shown or downloaded.
// clang -fobjc-arc -framework AppKit -o /tmp/t mods/local/HoverShift.test.m && /tmp/t
#import "HoverShift.m"

static int failures, asked;
static void Check(BOOL right, NSString *what) { printf("%s  %s\n", right ? "ok" : "FAILED", what.UTF8String); failures += !right; }

@interface Google : NSURLProtocol
@end
@implementation Google
+ (BOOL)canInitWithRequest:(__unused NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
	asked++;
	NSURL *url = self.request.URL;
	NSString *place = [url.query containsString:@"CAESgood"] ? @"https://shop.example/lights?a=1&b=2" : [url.query containsString:@"CAESfile"] ? @"file:///etc/passwd" : [url.query containsString:@"CAESloop"] ? url.absoluteString : nil;
	NSHTTPURLResponse *answer = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:place ? 302 : 400 HTTPVersion:@"HTTP/1.1" headerFields:place ? @{@"Location": place} : @{}];
	if (place) [self.client URLProtocol:self wasRedirectedToRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:place]] redirectResponse:answer];
	[self.client URLProtocol:self didReceiveResponse:answer cacheStoragePolicy:NSURLCacheStorageNotAllowed];
	[self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

static NSURL *Follow(NSString *address) {
	NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	configuration.protocolClasses = @[Google.class];
	__block NSURL *page;
	__block int times = 0;
	ArcModFollowGoto([NSURL URLWithString:address], configuration, ^(NSURL *found) { page = found; times++; });
	for (int i = 0; i < 100 && !times; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
	if (times != 1) Check(NO, @"it's told exactly once");
	return page;
}

static NSString *gJSON;
static void Answer(__unused id self, __unused SEL command, __unused NSString *script, __unused NSString *reason, id completion) { ((void (^)(NSString *, BOOL))completion)(gJSON, YES); }

int main(void) { @autoreleasepool {
	for (NSString *yes in @[@"https://www.google.com/goto?url=CAES", @"https://www.google.co.uk/goto?url=CAES&gsessionid=1", @"https://www.google.com.sg/goto?url=CAES", @"https://google.de/goto?url=CAES"])
		Check(ArcModIsGoogleGoto([NSURL URLWithString:yes]), yes);
	for (NSString *no in @[@"https://www.google.com/url?q=https://a.example/", @"https://www.google.com/goto", @"https://www.google.com/goto/x?url=CAES", @"https://google.com.example/goto?url=CAES", @"https://evil.example/goto?url=CAES", @"https://www.google.evil/goto?url=CAES", @"ftp://www.google.com/goto?url=CAES"])
		Check(!ArcModIsGoogleGoto([NSURL URLWithString:no]), [@"not " stringByAppendingString:no]);
	NSString *good = @"https://www.google.com/goto?url=CAESgood";
	Check([Follow(good).absoluteString isEqual:@"https://shop.example/lights?a=1&b=2"], @"a link is followed to its page, which isn't downloaded");
	int before = asked;
	Check([Follow(good).host isEqual:@"shop.example"] && asked == before, @"the same link again isn't asked for");
	Check(!Follow(@"https://www.google.com/goto?url=CAESbad"), @"a link Google refuses has no page");
	Check(!Follow(@"https://www.google.com/goto?url=CAESfile"), @"only web pages count");
	Check(!Follow(@"https://www.google.com/goto?url=CAESloop"), @"a link to itself isn't a page");

	// What Arc hears, for both kinds of preview. The link is known from above, so nothing is asked.
	gOriginalExecute = Answer;
	gJSON = @"{\"matches\":true,\"url\":\"https://www.google.com/goto?url=CAESgood\",\"x\":1.5,\"y\":2,\"width\":300,\"height\":20}";
	for (NSString *script in @[[kLookup stringByAppendingString:kByShift], [kLookup stringByAppendingString:@"const selectors = ['h3 a'];"]]) {
		__block NSDictionary *heard;
		Execute(nil, NULL, script, @"", ^(NSString *json, BOOL ran) { heard = ran ? [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil; });
		Check([heard[@"url"] isEqual:@"https://shop.example/lights?a=1&b=2"] && [heard[@"matches"] isEqual:@YES] && [heard[@"x"] isEqual:@1.5] && heard.count == 6, @"Arc gets the page's own address, and the rest as it was");
	}
	NSString *plain = gJSON = @"{\"url\":\"https://a.example/goto?url=1\"}";
	__block NSString *same;
	Execute(nil, NULL, kLookup, @"", ^(NSString *json, __unused BOOL ran) { same = json; });
	Check(same == plain, @"any other link stays as it is");
	Execute(nil, NULL, @"something else", @"", ^(NSString *json, __unused BOOL ran) { same = json; });
	Check(same == plain, @"other scripts aren't touched");
	return failures ? 1 : 0;
} }
