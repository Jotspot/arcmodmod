#import "HoverPages.h"
#import "Log.h"
#import "PageText.h"
#import "TidyTabs.h"
#import <objc/runtime.h>

// For a preview, Arc downloads the page through the engine, with the profile's cookies (0x1020715b8), and reads it itself (LLM.WebPageSnapshot, 0x101e0f108).
// It takes a picture only from <meta property="og:image">, reads only UTF-8, and asks for no summary when it finds under 50 characters of text, as on pages
// that scripts fill in. So a page that lacks these gets them, from what else it says about itself, before Arc reads it. Nothing more is downloaded,
// and a page that refuses, or wants to know whether you're a robot, stays as it is.

static const NSUInteger kLargestPage = 8000000, kLittleText = 200;

static void Log(NSString *text) { ArcModLogLine(@"previews", text); }

static NSString *Escaped(NSString *text) {
	for (NSArray<NSString *> *pair in @[@[@"&", @"&amp;"], @[@"<", @"&lt;"], @[@">", @"&gt;"], @[@"\"", @"&quot;"]]) text = [text stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
	return text;
}
static void InsertAfter(NSMutableString *html, NSString *tag, NSString *text) {
	NSRange found = [html rangeOfString:[NSString stringWithFormat:@"<%@(\\s[^>]*)?>", tag] options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
	[html insertString:text atIndex:found.location == NSNotFound ? 0 : NSMaxRange(found)];
}
static NSData *Repaired(NSData *data, NSString *encodingName, NSURL *address) {
	NSString *page = ArcModDecodedPage(data, encodingName);
	if (!page.length) return data;
	NSMutableString *html = [page mutableCopy];
	NSMutableArray<NSString *> *added = [NSMutableArray new];
	if (ArcModPageText(page).length < kLittleText) {
		NSMutableString *about = [NSMutableString new];
		NSString *title = ArcModPageMeta(page, @[@"og:title", @"twitter:title"]) ?: ArcModPageTitle(page), *description = ArcModPageMeta(page, @[@"og:description", @"description", @"twitter:description"]);
		for (NSString *line in @[title ?: @"", ArcModPageMeta(page, @[@"og:site_name", @"author"]) ?: @"", description ?: @""]) if (line.length) [about appendFormat:@"<p>%@</p>", Escaped(line)];
		// A title alone says nothing that the card doesn't show already.
		if (description.length) { InsertAfter(html, @"body", [NSString stringWithFormat:@"<article>%@</article>", about]); [added addObject:@"text"]; }
	}
	NSRegularExpression *named = [NSRegularExpression regularExpressionWithPattern:@"<meta\\s[^>]*property\\s*=\\s*[\"']?og:image[\"'\\s]" options:NSRegularExpressionCaseInsensitive error:NULL];
	if (![named firstMatchInString:page options:0 range:NSMakeRange(0, page.length)]) {
		NSURL *picture = ArcModPagePicture(page, address);
		if (picture) { InsertAfter(html, @"head", [NSString stringWithFormat:@"<meta property=\"og:image\" content=\"%@\">", Escaped(picture.absoluteString)]); [added addObject:@"a picture"]; }
	}
	if (![[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]) [added addObject:@"its encoding"];
	if (!added.count) return data;
	Log([NSString stringWithFormat:@"a page lacked %@; filled in", [added componentsJoinedByString:@" and "]]);
	return [html dataUsingEncoding:NSUTF8StringEncoding] ?: data;
}

@protocol ArcModPageLoadDelegate <NSObject>
- (void)didReceiveHeaders:(NSString *)token withFinalURL:(NSString *)url withCode:(int)code withHeaders:(NSDictionary *)headers;
- (void)didReceiveData:(NSString *)token withData:(NSData *)data;
- (void)didFinish:(NSString *)token;
@end

/// Stands between the engine and Arc for one download, and passes everything on: a web page once it's whole, the rest as it comes.
@interface ArcModPageReader : NSObject
@property (nonatomic, strong) id<ArcModPageLoadDelegate> delegate;
@end
@implementation ArcModPageReader {
	NSURL *_page; // of HTML that came as it should
	NSString *_encodingName;
	NSMutableData *_body;
}
- (BOOL)respondsToSelector:(SEL)selector { return [self.delegate respondsToSelector:selector]; }
- (id)forwardingTargetForSelector:(__unused SEL)selector { return self.delegate; }
- (void)didReceiveHeaders:(NSString *)token withFinalURL:(NSString *)url withCode:(int)code withHeaders:(NSDictionary *)headers {
	for (NSString *name in headers) {
		if ([name caseInsensitiveCompare:@"content-type"] != NSOrderedSame || code != 200) continue;
		NSString *type = [headers[name] description].lowercaseString;
		NSRange charset = [type rangeOfString:@"(?<=charset=)[\"']?[\\w-]+" options:NSRegularExpressionSearch];
		if ([type containsString:@"html"]) _page = [NSURL URLWithString:url];
		if (charset.location != NSNotFound) _encodingName = [[type substringWithRange:charset] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
	}
	[self.delegate didReceiveHeaders:token withFinalURL:url withCode:code withHeaders:headers];
}
- (void)didReceiveData:(NSString *)token withData:(NSData *)data {
	if (!_page) { [self.delegate didReceiveData:token withData:data]; return; }
	if (!_body) _body = [NSMutableData new];
	[_body appendData:data];
	if (_body.length <= kLargestPage) return;
	_page = nil; // too large to look through
	[self giveBody:_body token:token];
}
- (void)didFinish:(NSString *)token {
	if (_page && _body) [self giveBody:Repaired(_body, _encodingName, _page) token:token];
	[self.delegate didFinish:token];
}
- (void)giveBody:(NSData *)body token:(NSString *)token {
	_body = nil;
	[self.delegate didReceiveData:token withData:body];
}
@end

static id (*gLoad)(id, SEL, id, id);
static id Load(id self, SEL command, id configuration, id delegate) {
	BOOL page = delegate && [NSUserDefaults.standardUserDefaults boolForKey:ArcModPreviewsKey] && [[configuration valueForKey:@"method"] integerValue] == 0
		&& [delegate respondsToSelector:@selector(didReceiveHeaders:withFinalURL:withCode:withHeaders:)] && [delegate respondsToSelector:@selector(didReceiveData:withData:)] && [delegate respondsToSelector:@selector(didFinish:)];
	if (page) {
		ArcModPageReader *reader = [ArcModPageReader new];
		reader.delegate = delegate;
		delegate = reader;
	}
	return gLoad(self, command, configuration, delegate);
}

void ArcModInstallHoverPages(void) {
	Class context = NSClassFromString(@"ArcBrowserContext"), configuration = NSClassFromString(@"ArcURLLoadConfiguration");
	Method load = class_getInstanceMethod(context, NSSelectorFromString(@"loadUrl:withDelegate:"));
	if (!load || ![configuration instancesRespondToSelector:NSSelectorFromString(@"method")]) {
		Log(@"the engine isn't the expected one; pages are read as they are");
		return;
	}
	gLoad = (id (*)(id, SEL, id, id))method_setImplementation(load, (IMP)Load);
}
