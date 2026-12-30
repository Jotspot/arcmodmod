#import "AskPage.h"
#import "Log.h"
#import <objc/runtime.h>

// Arc gives Ask on Page the page's whole HTML, which can hold text nobody sees: closed menus, or every message a status page could show.
// Quotes from it can't be found on the page ("Quote not found"), and answers from it can be wrong. So the copy Arc reads gets
// marks around such text. The page itself isn't touched. This exact script is only used by Ask on Page (0x102127688).
static NSString *const kArcScript = @"document.documentElement.outerHTML";
static NSString *const kHidden = @"⟦hidden⟧", *const kHiddenEnd = @"⟦/hidden⟧";
static NSString *const kScript =
	@"(()=>{const root=document.documentElement;if(!root)return '';try{"
	@"const copy=document.implementation.createHTMLDocument('').importNode(root,true),until=performance.now()+400,skip=/^(script|style|noscript|template|svg)$/i;"
	@"const mark=c=>{const w=copy.ownerDocument.createTreeWalker(c,4);let t,first,last;while(t=w.nextNode())if(t.data.trim()&&!t.parentElement.closest('script,style,noscript,template')){first=first||t;last=t}"
	@"if(first){last.data+='⟦/hidden⟧';first.data='⟦hidden⟧'+first.data}};"
	@"const shows=e=>getComputedStyle(e).visibility==='visible',left=[[document.body,copy.querySelector('body')]];let count=0;"
	@"while(left.length){const [a,b]=left.pop();for(let i=0;i<a.children.length;i++){const e=a.children[i];if(skip.test(e.tagName))continue;"
	@"if(++count%256===0&&performance.now()>until)return copy.outerHTML;"
	@"if(getComputedStyle(e).display==='none'||(!shows(e)&&![...e.querySelectorAll('*')].some(shows)))mark(b.children[i]);else left.push([e,b.children[i]])}}"
	@"return copy.outerHTML}catch(e){return root.outerHTML}})()";

typedef void (^ArcModScriptResult)(NSString *json, BOOL ran);
static void (*gOriginalExecute)(id, SEL, NSString *, NSString *, id);
static void Log(NSString *text) { ArcModLogLine(@"ask on page", text); }
// What Arc gets when the page gives nothing, as JSON like any result. TidyTabs.m then says so, without asking an agent.
#define UNREAD @"The browser could not read this page: it did not answer, or is still loading."
static NSString *const kUnread = UNREAD, *const kNothing = @"\"<html><body>" UNREAD @"</body></html>\"";
NSString *const ArcModPageUnread = @"ArcMod couldn\u2019t read this page. Reload it, wait until it\u2019s done, and ask again.";
NSString *const ArcModNotOnPage = @"I couldn\u2019t find that on this page.";

// Arc waits for the page for as long as it takes, and does nothing at all with an empty result (0x1021277d0). Either way its panel stays empty for good.
// So a page that gives nothing is asked once more, for its plain HTML, and then Arc is told.
static void Execute(id self, SEL command, NSString *script, NSString *reason, ArcModScriptResult completion) {
	if (!completion || ![script isKindOfClass:NSString.class] || ![script isEqualToString:kArcScript]) { gOriginalExecute(self, command, script, reason, completion); return; }
	NSDate *started = NSDate.date;
	__block BOOL done = NO, again = NO; // on the main thread, like the engine's own calls
	__block ArcModScriptResult ask;
	void (^finish)(NSString *, BOOL) = ^(NSString *json, BOOL ran) {
		if (done) return;
		done = YES;
		ask = nil;
		completion(json, ran);
	};
	void (^retry)(void) = ^{
		if (done || again) return;
		again = YES;
		gOriginalExecute(self, command, script, reason, ask);
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			if (!done) Log(@"the page didn't give its text; told Arc so");
			finish(kNothing, YES);
		});
	};
	ask = ^(NSString *json, BOOL ran) {
		if (done) return;
		if (ran && json.length > 2) {
			Log([NSString stringWithFormat:@"read a page of %lu characters in %.1f s%@", (unsigned long)json.length, -started.timeIntervalSinceNow, again ? @", asked twice" : @""]);
			finish(json, ran);
		} else retry();
	};
	gOriginalExecute(self, command, kScript, reason, ask);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), retry);
}

void ArcModInstallAskPage(void) {
	Method execute = class_getInstanceMethod(NSClassFromString(@"ArcWebContents"), NSSelectorFromString(@"executeJavascript:reason:completion:"));
	if (!execute || method_getNumberOfArguments(execute) != 5) {
		Log(@"the engine's script method isn't the expected one; hidden text isn't marked");
		return;
	}
	gOriginalExecute = (void (*)(id, SEL, NSString *, NSString *, id))method_setImplementation(execute, (IMP)Execute);
}

#pragma mark - Quotes

static NSString *Replaced(NSString *text, NSString *pattern, NSString *with) {
	return [text stringByReplacingOccurrencesOfString:pattern withString:with options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
}
/// A text as it reads on the page, and the same for comparing: there without marks that may be Markdown's, in small letters, and with quote marks, dashes and
/// spaces of one kind. "\n" is where a paragraph, item or cell ends; a quote can't run over it.
@interface ArcModReadText : NSObject {
	@public
	NSString *_shown, *_plain;
	NSData *_places; // where each letter of `_plain` is in `_shown`
}
@end
@implementation ArcModReadText
- (instancetype)initWithText:(NSString *)text {
	if (!(self = [super init])) return nil;
	text = Replaced(text, @"!\\[[^\\]\\n]*\\]\\([^)\\n]*\\)", @"\u2029"); // a picture's description isn't on screen
	text = Replaced(text, @"\\[([^\\]\\n]*)\\]\\([^)\\n]*\\)", @"$1");
	text = Replaced(text, @"\\n[ \\t]*(?=\\n|[-*+#>|]|\\d+[.)] )|\\|", @"\u2029");
	text = Replaced(text, @"\\*\\*|__|~~|`|(?<=^|[\\n\u2029])[ \\t]*(?:#+|>|[-*+]) +|\\\\(?=[!-/:-@\\[-`{-~])", @"");
	text = Replaced(text, @"(?<![\\p{L}\\p{N}])[*_](?=[\\p{L}\\p{N}\"\u201c])|(?<=[\\p{L}\\p{N}.,!?\"\u201d])[*_](?![\\p{L}\\p{N}])", @"");
	NSDictionary *entities = @{@"&nbsp;": @" ", @"&quot;": @"\"", @"&#39;": @"'", @"&lt;": @"<", @"&gt;": @">"};
	for (NSString *entity in entities) text = [text stringByReplacingOccurrencesOfString:entity withString:entities[entity]];
	text = [text stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
	text = Replaced(text, @"[ \\t\\n\\r\u00a0\u200b\u202f]+", @" ");
	_shown = [Replaced(text, @" ?\u2029[ \u2029]*", @"\n") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	NSString *small = _shown.lowercaseString;
	if (small.length != _shown.length) small = _shown; // a few letters become two
	NSMutableData *plain = [NSMutableData dataWithLength:small.length * sizeof(unichar)], *places = [NSMutableData dataWithLength:small.length * sizeof(uint32_t)];
	unichar *letters = plain.mutableBytes;
	uint32_t *place = places.mutableBytes;
	[small getCharacters:letters range:NSMakeRange(0, small.length)];
	NSUInteger count = 0;
	for (NSUInteger at = 0; at < small.length; at++) {
		unichar c = letters[at];
		if (c < 128 && c && strchr("*_`~#>\\", c)) continue;
		if (c == 0x201c || c == 0x201d || c == 0x201e || c == 0xab || c == 0xbb) c = '"';
		else if (c == 0x2018 || c == 0x2019 || c == 0x201a) c = '\'';
		else if ((c >= 0x2010 && c <= 0x2015) || c == 0x2212) c = '-';
		if (c == ' ' && (!count || letters[count - 1] == ' ' || letters[count - 1] == '\n')) continue;
		letters[count] = c, place[count++] = (uint32_t)at;
	}
	while (count && letters[count - 1] == ' ') count--;
	_plain = [NSString stringWithCharacters:letters length:count];
	_places = places;
	return self;
}
/// The page's own letters where it says `quote`: what the reader is taken to is looked up letter by letter.
- (NSString *)find:(NSString *)quote {
	NSString *plain = [[ArcModReadText alloc] initWithText:quote]->_plain;
	NSRange found = plain.length ? [_plain rangeOfString:plain options:NSLiteralSearch] : NSMakeRange(NSNotFound, 0);
	if (found.location == NSNotFound) return nil;
	const uint32_t *place = _places.bytes;
	return [_shown substringWithRange:NSMakeRange(place[found.location], place[NSMaxRange(found) - 1] + 1 - place[found.location])];
}
@end
static NSString *QuoteOnPage(NSString *quote, ArcModReadText *page) {
	quote = [quote stringByReplacingOccurrencesOfString:@"**" withString:@""];
	quote = Replaced(quote, @"^[\\s\"\u201c]*(?:[-*+>] +)?|[\\s\"\u201d]*$", @"");
	NSString *whole = [page find:quote];
	if (whole) return whole;
	// Its longest run of words that is on the page.
	NSMutableArray<NSString *> *words = [[quote componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] mutableCopy];
	[words removeObject:@""];
	if (words.count > 200) return nil;
	NSRange best = NSMakeRange(0, 0);
	NSString *(^run)(NSRange) = ^(NSRange range) { return [page find:[[words subarrayWithRange:range] componentsJoinedByString:@" "]]; };
	for (NSUInteger start = 0, end = 1; end <= words.count; end++) {
		while (start < end && !run(NSMakeRange(start, end - start))) start++;
		if (end - start > best.length) best = NSMakeRange(start, end - start);
	}
	return best.length >= 4 ? run(best) : nil;
}

static ArcModReadText *Visible(NSString *page) {
	// An answer that comes in pieces is checked a few times against the same page.
	static char kVisible;
	ArcModReadText *visible = objc_getAssociatedObject(page, &kVisible);
	if (!visible) objc_setAssociatedObject(page, &kVisible, visible = [[ArcModReadText alloc] initWithText:Replaced(page, [NSString stringWithFormat:@"%@[\\s\\S]*?%@", kHidden, kHiddenEnd], @"\n\n")], OBJC_ASSOCIATION_RETAIN);
	return visible;
}
BOOL ArcModPageWasRead(NSString *page) {
	return [Visible(page)->_plain rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound && [page rangeOfString:kUnread].location == NSNotFound;
}

NSString *ArcModCheckedAnswer(NSString *answer, NSString *page) {
	answer = [[answer stringByReplacingOccurrencesOfString:kHiddenEnd withString:@""] stringByReplacingOccurrencesOfString:kHidden withString:@""];
	answer = Replaced(answer, @"(?:\\s*</(?:invoke|parameter|answer|function_calls)>)+\\s*$", @""); // Haiku sometimes ends with one
	NSRegularExpression *excerpt = [NSRegularExpression regularExpressionWithPattern:@"<excerpt>([\\s\\S]*?)</excerpt>" options:0 error:NULL];
	NSArray<NSTextCheckingResult *> *quotes = [excerpt matchesInString:answer options:0 range:NSMakeRange(0, answer.length)];
	if (!quotes.count) return answer;
	ArcModReadText *visible = Visible(page);
	NSMutableString *checked = [answer mutableCopy];
	for (NSTextCheckingResult *match in quotes.reverseObjectEnumerator) {
		NSString *found = QuoteOnPage([answer substringWithRange:[match rangeAtIndex:1]], visible);
		NSRange range = match.range;
		if (!found) { // and the "According to the page:" before it
			NSRange lead = [answer rangeOfString:@"(?:^|\\n)[^\\n]{1,100}:\\s*$" options:NSRegularExpressionSearch range:NSMakeRange(0, range.location)];
			if (lead.location != NSNotFound) range = NSMakeRange(lead.location, NSMaxRange(range) - lead.location);
		}
		[checked replaceCharactersInRange:range withString:found ? [NSString stringWithFormat:@"<excerpt>%@</excerpt>", found] : @""];
	}
	NSString *result = [Replaced(checked, @"\\n{3,}", @"\n\n") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	return result.length ? result : ArcModNotOnPage; // it was only a quote, and the page doesn't say that
}
