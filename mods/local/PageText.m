#import "PageText.h"

static const NSUInteger kLongestTag = 20000;

NSString *ArcModDecodedPage(NSData *data, NSString *encodingName) {
	NSStringEncoding encoding = NSUTF8StringEncoding;
	if (!encodingName.length) {
		NSString *start = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, 2048))] encoding:NSISOLatin1StringEncoding];
		NSRange named = [start rangeOfString:@"(?<=charset=)[\"']?[\\w-]+" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
		if (named.location != NSNotFound) encodingName = [[start substringWithRange:named] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
	}
	CFStringEncoding known = encodingName.length ? CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)encodingName) : kCFStringEncodingInvalidId;
	if (known != kCFStringEncodingInvalidId) encoding = CFStringConvertEncodingToNSStringEncoding(known);
	return [[NSString alloc] initWithData:data encoding:encoding] ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
}

NSString *ArcModWithoutEntities(NSString *text) {
	if ([text rangeOfString:@"&"].location == NSNotFound) return text;
	static NSDictionary<NSString *, NSString *> *names;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		names = @{@"amp": @"&", @"lt": @"<", @"gt": @">", @"quot": @"\"", @"apos": @"'", @"nbsp": @" ", @"rsquo": @"’", @"lsquo": @"‘", @"rdquo": @"”", @"ldquo": @"“", @"mdash": @"—", @"ndash": @"–",
			@"hellip": @"…", @"bull": @"•", @"middot": @"·", @"copy": @"©", @"reg": @"®", @"trade": @"™", @"deg": @"°", @"euro": @"€", @"pound": @"£", @"times": @"×", @"eacute": @"é", @"egrave": @"è", @"uuml": @"ü", @"ouml": @"ö", @"auml": @"ä", @"ccedil": @"ç", @"ntilde": @"ñ"};
	});
	NSMutableString *plain = [NSMutableString stringWithCapacity:text.length];
	NSUInteger from = 0;
	for (NSRange mark; (mark = [text rangeOfString:@"&" options:NSLiteralSearch range:NSMakeRange(from, text.length - from)]).location != NSNotFound;) {
		[plain appendString:[text substringWithRange:NSMakeRange(from, mark.location - from)]];
		NSRange end = [text rangeOfString:@";" options:NSLiteralSearch range:NSMakeRange(mark.location, MIN((NSUInteger)12, text.length - mark.location))];
		NSString *name = end.location == NSNotFound ? nil : [text substringWithRange:NSMakeRange(mark.location + 1, end.location - mark.location - 1)], *with = names[name ?: @""];
		if (!with && [name hasPrefix:@"#"] && name.length > 1) {
			unsigned value = 0;
			NSString *digits = [name substringFromIndex:1].lowercaseString;
			if ([digits hasPrefix:@"x"]) [[NSScanner scannerWithString:[digits substringFromIndex:1]] scanHexInt:&value];
			else value = (unsigned)MAX(0, digits.integerValue);
			if (value >= 32 && value < 0x110000 && (value < 0xD800 || value > 0xDFFF)) {
				uint32_t scalar = CFSwapInt32HostToLittle(value);
				with = [[NSString alloc] initWithBytes:&scalar length:4 encoding:NSUTF32LittleEndianStringEncoding];
			}
		}
		[plain appendString:with ?: @"&"];
		from = with ? NSMaxRange(end) : mark.location + 1;
	}
	[plain appendString:[text substringFromIndex:from]];
	return plain;
}
static NSString *OneSpace(NSString *text) {
	text = ArcModWithoutEntities(text);
	text = [text stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
	return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// The next tag from `from` on, with its brackets.
static NSRange NextTag(NSString *html, NSString *opening, NSUInteger from) {
	NSRange start = [html rangeOfString:opening options:NSCaseInsensitiveSearch | NSLiteralSearch range:NSMakeRange(from, html.length - from)];
	if (start.location == NSNotFound) return start;
	NSRange end = [html rangeOfString:@">" options:NSLiteralSearch range:NSMakeRange(start.location, MIN(kLongestTag, html.length - start.location))];
	return end.location == NSNotFound ? end : NSMakeRange(start.location, NSMaxRange(end) - start.location);
}
static NSString *Attribute(NSString *tag, NSString *name) {
	NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"[\\s\"']%@\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))", name] options:NSRegularExpressionCaseInsensitive error:NULL];
	NSTextCheckingResult *match = [pattern firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
	for (NSUInteger i = 1; match && i <= 3; i++) if ([match rangeAtIndex:i].location != NSNotFound) return ArcModWithoutEntities([tag substringWithRange:[match rangeAtIndex:i]]);
	return nil;
}

NSString *ArcModPageMeta(NSString *html, NSArray<NSString *> *names) {
	NSMutableDictionary<NSString *, NSString *> *found = [NSMutableDictionary new];
	NSUInteger count = 0;
	for (NSRange tag = NextTag(html, @"<meta", 0); tag.location != NSNotFound && count++ < 400; tag = NextTag(html, @"<meta", NSMaxRange(tag))) {
		NSString *text = [html substringWithRange:tag], *value = OneSpace(Attribute(text, @"content") ?: @"");
		if (!value.length) continue;
		for (NSString *key in @[@"property", @"name", @"itemprop"]) {
			NSString *name = Attribute(text, key).lowercaseString;
			if (name.length && !found[name]) found[name] = value;
		}
	}
	for (NSString *name in names) if (found[name]) return found[name];
	return nil;
}
NSString *ArcModPageTitle(NSString *html) {
	NSRange tag = NextTag(html, @"<title", 0);
	if (tag.location == NSNotFound) return nil;
	NSRange end = [html rangeOfString:@"</title" options:NSCaseInsensitiveSearch range:NSMakeRange(NSMaxRange(tag), html.length - NSMaxRange(tag))];
	return end.location == NSNotFound ? nil : OneSpace([html substringWithRange:NSMakeRange(NSMaxRange(tag), MIN(end.location - NSMaxRange(tag), (NSUInteger)1000))]);
}

static NSURL *WebAddress(NSString *text, NSURL *page) {
	text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (!text.length || [text hasPrefix:@"data:"]) return nil;
	NSURL *url = [NSURL URLWithString:text relativeToURL:page].absoluteURL;
	return [@[@"https", @"http"] containsObject:url.scheme.lowercaseString ?: @""] && url.host.length ? url : nil;
}
// Not a logo, an icon or a counter.
static BOOL LooksLikePicture(NSURL *url) {
	return url && [url.absoluteString rangeOfString:@"\\.(svg|gif|ico)([?#]|$)|logo|icon|sprite|avatar|pixel|badge|placeholder|spacer|blank|1x1" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location == NSNotFound;
}
NSURL *ArcModPagePicture(NSString *html, NSURL *address) {
	NSURL *named = WebAddress(ArcModPageMeta(html, @[@"og:image", @"og:image:secure_url", @"og:image:url", @"twitter:image", @"twitter:image:src", @"thumbnail", @"thumbnailurl", @"image"]), address);
	if (named) return named;
	// Search engines' own description of the page: "image": "…", or a list, or {"url": "…"}.
	for (NSRange tag = NextTag(html, @"<script", 0); tag.location != NSNotFound; tag = NextTag(html, @"<script", NSMaxRange(tag))) {
		if ([html rangeOfString:@"ld+json" options:NSCaseInsensitiveSearch range:tag].location == NSNotFound) continue;
		NSRange end = [html rangeOfString:@"</script" options:NSCaseInsensitiveSearch range:NSMakeRange(NSMaxRange(tag), html.length - NSMaxRange(tag))];
		if (end.location == NSNotFound) break;
		NSString *json = [html substringWithRange:NSMakeRange(NSMaxRange(tag), end.location - NSMaxRange(tag))];
		NSRegularExpression *image = [NSRegularExpression regularExpressionWithPattern:@"\"(?:image|thumbnailUrl)\"\\s*:\\s*\\[?\\s*(?:\\{[^{}]{0,400}?\"url\"\\s*:\\s*)?\"([^\"]+)\"" options:0 error:NULL];
		for (NSTextCheckingResult *match in [image matchesInString:json options:0 range:NSMakeRange(0, json.length)]) {
			NSURL *url = WebAddress([[json substringWithRange:[match rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"], address);
			if (LooksLikePicture(url)) return url;
		}
	}
	// The first <img> that says it's large. Many load late and keep their address elsewhere until then.
	NSUInteger count = 0;
	for (NSRange tag = NextTag(html, @"<img", 0); tag.location != NSNotFound && count++ < 60; tag = NextTag(html, @"<img", NSMaxRange(tag))) {
		NSString *text = [html substringWithRange:tag], *set = Attribute(text, @"srcset") ?: Attribute(text, @"data-srcset");
		NSString *width = Attribute(text, @"width"), *height = Attribute(text, @"height");
		if (width ? width.integerValue < 200 : !set) continue;
		if (height && height.integerValue && height.integerValue < 100) continue;
		for (NSString *source in @[Attribute(text, @"data-src") ?: @"", Attribute(text, @"src") ?: @"", [set componentsSeparatedByString:@" "].firstObject ?: @""]) {
			NSURL *url = WebAddress(source, address);
			if (LooksLikePicture(url)) return url;
		}
	}
	return nil;
}

NSString *ArcModPageText(NSString *html) {
	static NSSet<NSString *> *left, *blocks;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		left = [NSSet setWithArray:@[@"script", @"style", @"svg", @"noscript", @"template", @"nav", @"header", @"footer", @"head", @"iframe", @"select", @"button"]];
		blocks = [NSSet setWithArray:@[@"p", @"div", @"li", @"br", @"tr", @"h1", @"h2", @"h3", @"h4", @"h5", @"h6", @"section", @"article", @"td", @"th", @"dt", @"dd", @"blockquote", @"pre", @"figcaption"]];
	});
	NSMutableString *text = [NSMutableString new];
	NSUInteger at = 0, length = html.length;
	while (at < length) {
		NSRange open = [html rangeOfString:@"<" options:NSLiteralSearch range:NSMakeRange(at, length - at)];
		NSUInteger until = open.location == NSNotFound ? length : open.location;
		[text appendString:[html substringWithRange:NSMakeRange(at, until - at)]];
		if (until == length) break;
		if (until + 4 <= length && [[html substringWithRange:NSMakeRange(until, 4)] isEqual:@"<!--"]) {
			NSRange end = [html rangeOfString:@"-->" options:NSLiteralSearch range:NSMakeRange(until, length - until)];
			if (end.location == NSNotFound) break;
			at = NSMaxRange(end);
			continue;
		}
		NSUInteger name = until + 1;
		BOOL closing = name < length && [html characterAtIndex:name] == '/';
		if (closing) name++;
		NSUInteger stop = name;
		while (stop < length && stop - name < 12 && isalnum([html characterAtIndex:stop] < 128 ? [html characterAtIndex:stop] : ' ')) stop++;
		if (stop == name && !(name < length && [html characterAtIndex:name] == '!')) { [text appendString:@"<"]; at = until + 1; continue; } // a "<" in the text
		NSString *element = [html substringWithRange:NSMakeRange(name, stop - name)].lowercaseString;
		NSRange close = [html rangeOfString:@">" options:NSLiteralSearch range:NSMakeRange(stop, length - stop)];
		if (close.location == NSNotFound) break;
		at = NSMaxRange(close);
		if (!closing && [left containsObject:element] && [html characterAtIndex:close.location - 1] != '/') {
			NSRange end = [html rangeOfString:[@"</" stringByAppendingString:element] options:NSCaseInsensitiveSearch | NSLiteralSearch range:NSMakeRange(at, length - at)];
			if (end.location != NSNotFound) at = end.location;
		} else if ([blocks containsObject:element]) [text appendString:@"\n"];
	}
	NSString *plain = ArcModWithoutEntities(text);
	plain = [plain stringByReplacingOccurrencesOfString:@"[ \\t\\r\\u00a0]+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, plain.length)];
	plain = [plain stringByReplacingOccurrencesOfString:@"\\s*\\n\\s*" withString:@"\n" options:NSRegularExpressionSearch range:NSMakeRange(0, plain.length)];
	return [plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
