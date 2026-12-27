// clang -fobjc-arc -framework AppKit mods/local/AddressRoutes.m mods/local/AddressRoutes.test.m
#import "AddressRoutes.h"

static int failures;
static void Goes(NSString *from, NSString *to, NSURL *(^route)(NSURL *)) {
	NSString *got = route([NSURL URLWithString:from]).absoluteString;
	BOOL ok = got == to || [got isEqual:to];
	printf("%s  %s -> %s\n", ok ? "ok" : "FAILED", from.UTF8String, got.UTF8String ?: "as it is");
	failures += !ok;
}
int main(void) { @autoreleasepool {
	NSURL *(^google)(NSURL *) = ^(NSURL *url) {
		return ArcModGoogleRoute(url, @{@"gemini": @1, @"gmail": @1, @"calendar": @2, @"drive": @1, @"docs": @1, @"meet": @1, @"keep": @0});
	};
	Goes(@"https://gemini.google.com/", @"https://gemini.google.com/u/1/", google);
	Goes(@"https://gemini.google.com", @"https://gemini.google.com/u/1/", google);
	Goes(@"https://gemini.google.com/u/2/app/abc?hl=en#x", @"https://gemini.google.com/u/1/app/abc?hl=en#x", google);
	Goes(@"https://gemini.google.com/app?q=a%26b%20c", @"https://gemini.google.com/u/1/app?q=a%26b%20c", google);
	Goes(@"https://gemini.google.com/u/1/app", nil, google);
	Goes(@"https://gemini.google.com/share/abc", nil, google);
	Goes(@"https://mail.google.com/", @"https://mail.google.com/mail/u/1/", google);
	Goes(@"https://mail.google.com/mail/u/0/#inbox/F1", @"https://mail.google.com/mail/u/1/#inbox/F1", google);
	Goes(@"https://mail.google.com/chat/u/0/", @"https://mail.google.com/chat/u/0/?authuser=1", google);
	Goes(@"https://calendar.google.com/", @"https://calendar.google.com/calendar/u/2/r", google);
	Goes(@"https://calendar.google.com/calendar/u/0/r/week", @"https://calendar.google.com/calendar/u/2/r/week", google);
	Goes(@"https://calendar.google.com/calendar/event?eid=1", @"https://calendar.google.com/calendar/event?eid=1&authuser=2", google);
	Goes(@"https://drive.google.com/drive/folders/1", @"https://drive.google.com/drive/u/1/folders/1", google);
	Goes(@"https://docs.google.com/document/d/ID/edit?authuser=3", @"https://docs.google.com/document/u/1/d/ID/edit?authuser=1", google);
	Goes(@"https://docs.google.com/document/d/e/ID/pub", nil, google);
	Goes(@"https://meet.google.com/abc-defg-hij", @"https://meet.google.com/abc-defg-hij?authuser=1", google);
	Goes(@"https://keep.google.com/", @"https://keep.google.com/u/0/", google);
	Goes(@"https://photos.google.com/", nil, google);
	Goes(@"https://gemini.google.com.example.com/", nil, google);
	Goes(@"http://gemini.google.com/", nil, google);
	NSURL *(^help)(NSURL *) = ^(NSURL *url) { return ArcModHelpRoute(url); };
	Goes(@"https://resources.arc.net/hc/en-us/articles/1-Spaces#a", @"https://web.archive.org/web/2026/https://resources.arc.net/hc/en-us/articles/1-Spaces#a", help);
	Goes(@"https://resources.arc.net", @"https://web.archive.org/web/2026/https://resources.arc.net", help);
	Goes(@"https://resources.arc.net/hc/en-us/requests/new", @"https://github.com/Jotspot/arcmodmod/issues", help);
	Goes(@"https://arc.net/release-notes", @"https://github.com/Jotspot/arcmodmod/releases", help);
	Goes(@"https://arc.net/max/tutorial", @"https://web.archive.org/web/2026/https://arc.net/max/tutorial", help);
	for (NSString *own in @[@"https://arc.net/easel", @"https://arc.net/note", @"https://search.arc.net/?q=a", @"https://example.com/resources.arc.net", @"https://web.archive.org/web/2026/https://resources.arc.net"]) Goes(own, nil, help);
	return failures ? 1 : 0;
} }
