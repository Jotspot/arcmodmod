#import "CalendarColors.h"
#import "Log.h"
#import <AppKit/AppKit.h>
#import <dlfcn.h>

// Arc's card has one color for every event (Arc.EventView, 0x10018e7a0), and its CalendarEvent has no room for another. Its decoder wants a title
// for each event (LiveCalendarClient.EventItem.summary), so one without is left out.
// Google's page, which Arc downloads anyway, has every calendar's color: ["calendar's address",[...],[null,null,null,null,"18",12163839,0,2],...].
// The link of an event names its calendar. tools/calendar-color-bridge.ts asks ArcModCalendarEventColor wherever the card takes its color.

static void Log(NSString *text) { ArcModLogLine(@"calendar colors", text); }

static NSMutableDictionary<NSString *, NSNumber *> *gCalendars, *gEvents; // {address: 0xRRGGBB} and {event: 0xRRGGBB}; locked with gLock
static NSObject *Lock(void) {
	static NSObject *lock;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ lock = [NSObject new]; gCalendars = [NSMutableDictionary new]; gEvents = [NSMutableDictionary new]; });
	return lock;
}

// Links shorten Google's own domains.
static NSString *ShortAddress(NSString *address) {
	NSDictionary<NSString *, NSString *> *domains = @{@"@group.calendar.google.com": @"@g", @"@import.calendar.google.com": @"@i", @"@group.v.calendar.google.com": @"@v", @"@gmail.com": @"@m"};
	for (NSString *domain in domains) if ([address hasSuffix:domain]) return [[address substringToIndex:address.length - domain.length] stringByAppendingString:domains[domain]];
	return address;
}

// The first string of the list around a place in the page's data.
static NSString *RecordName(NSString *html, NSUInteger place) {
	NSUInteger start = place > 30000 ? place - 30000 : 0, depth = 0;
	NSString *part = [html substringWithRange:NSMakeRange(start, place - start)];
	NSUInteger i = part.length;
	BOOL text = NO;
	while (i-- > 0) {
		unichar c = [part characterAtIndex:i];
		if (c == '"') {
			NSUInteger slashes = 0;
			while (slashes < i && [part characterAtIndex:i - 1 - slashes] == '\\') slashes++;
			if (slashes % 2 == 0) text = !text;
		} else if (text) continue;
		else if (c == ']') depth++;
		else if (c == '[' && depth > 0) depth--;
		else if (c == '[') {
			NSRange open = NSMakeRange(i, MIN((NSUInteger)2, part.length - i));
			if (![[part substringWithRange:open] isEqual:@"[\""]) return nil;
			NSRange end = [part rangeOfString:@"\"" options:0 range:NSMakeRange(i + 2, part.length - i - 2)];
			return end.location == NSNotFound ? nil : [part substringWithRange:NSMakeRange(i + 2, end.location - i - 2)];
		}
	}
	return nil;
}

// The page still names the 24 colors to choose from by their old values; Google draws them in newer ones (Peacock: #9fe1e7, drawn #039be5).
static uint32_t Drawn(uint32_t color) {
	static const uint32_t colors[][2] = {
		{0xac725e, 0x795548}, {0xd06b64, 0xe67c73}, {0xf83a22, 0xd50000}, {0xfa573c, 0xf4511e}, {0xff7537, 0xef6c00}, {0xffad46, 0xf09300},
		{0x42d692, 0x009688}, {0x16a765, 0x0b8043}, {0x7bd148, 0x7cb342}, {0xb3dc6c, 0xc0ca33}, {0xfbe983, 0xe4c441}, {0xfad165, 0xf6bf26},
		{0x92e1c0, 0x33b679}, {0x9fe1e7, 0x039be5}, {0x9fc6e7, 0x4285f4}, {0x4986e7, 0x3f51b5}, {0x9a9cff, 0x7986cb}, {0xb99aff, 0xb39ddb},
		{0xc2c2c2, 0x616161}, {0xcabdbf, 0xa79b8e}, {0xcca6ac, 0xad1457}, {0xf691b2, 0xd81b60}, {0xcd74e6, 0x8e24aa}, {0xa47ae2, 0x9e69af},
	};
	for (size_t i = 0; i < sizeof colors / sizeof *colors; i++) if (colors[i][0] == color) return colors[i][1];
	return color;
}

void ArcModReadCalendarColors(NSString *html) {
	if (!html.length) return;
	NSRegularExpression *color = [NSRegularExpression regularExpressionWithPattern:@"\\[null,null,null,null,\"\\d{1,3}\",(\\d{1,8})," options:0 error:NULL];
	NSMutableDictionary<NSString *, NSNumber *> *found = [NSMutableDictionary new];
	[color enumerateMatchesInString:html options:0 range:NSMakeRange(0, html.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, __unused BOOL *stop) {
		NSInteger value = [html substringWithRange:[match rangeAtIndex:1]].integerValue;
		NSString *address = value <= 0xffffff ? RecordName(html, match.range.location) : nil;
		if ([address containsString:@"@"]) found[ShortAddress(address)] = @(Drawn((uint32_t)value));
	}];
	if (found.count) @synchronized (Lock()) { [gCalendars addEntriesFromDictionary:found]; }
	Log([NSString stringWithFormat:@"the calendar's page has the colors of %lu calendars", (unsigned long)found.count]);
}

// An event with a color of its own: Google Calendar's eleven, by number.
static NSNumber *OwnColor(id number) {
	static const uint32_t colors[] = {0x7986cb, 0x33b679, 0x8e24aa, 0xe67c73, 0xf6bf26, 0xf4511e, 0x039be5, 0x616161, 0x3f51b5, 0x0b8043, 0xd50000};
	NSInteger i = [number isKindOfClass:NSString.class] ? [number integerValue] : 0;
	return i >= 1 && i <= 11 ? @(colors[i - 1]) : nil;
}
// ...?eid=<"event calendar" in base64>
static NSString *CalendarOf(NSDictionary *event) {
	id link = event[@"htmlLink"];
	for (NSURLQueryItem *item in [link isKindOfClass:NSString.class] ? [NSURLComponents componentsWithString:link].queryItems : nil) {
		if (![item.name isEqual:@"eid"]) continue;
		NSString *text = [[item.value stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
		while (text.length % 4) text = [text stringByAppendingString:@"="];
		NSData *data = text ? [[NSData alloc] initWithBase64EncodedString:text options:0] : nil;
		NSString *names = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
		NSRange space = [names rangeOfString:@" " options:NSBackwardsSearch];
		return names && space.location != NSNotFound ? ShortAddress([names substringFromIndex:NSMaxRange(space)]) : nil;
	}
	return nil;
}

NSString *ArcModCompletedEvents(NSString *json) {
	NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
	NSMutableDictionary *list = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL] : nil;
	NSArray *items = [list isKindOfClass:NSDictionary.class] ? list[@"items"] : nil;
	if (![items isKindOfClass:NSArray.class] || !items.count) return nil;
	NSUInteger titled = 0, colored = 0;
	for (NSMutableDictionary *event in items) {
		if (![event isKindOfClass:NSDictionary.class] || [event[@"status"] isEqual:@"cancelled"]) continue;
		if (![event[@"summary"] isKindOfClass:NSString.class] || ![event[@"summary"] length]) {
			event[@"summary"] = @"(No title)";
			titled++;
		}
		NSString *calendar = CalendarOf(event);
		id name = event[@"id"];
		if (![name isKindOfClass:NSString.class]) continue;
		@synchronized (Lock()) {
			NSNumber *color = OwnColor(event[@"colorId"]) ?: (calendar ? gCalendars[calendar] : nil);
			if (!color) continue;
			if (gEvents.count > 20000) [gEvents removeAllObjects];
			gEvents[name] = color;
			colored++;
		}
	}
	Log([NSString stringWithFormat:@"%lu events, %lu with a color, %lu had no title", (unsigned long)items.count, (unsigned long)colored, (unsigned long)titled]);
	NSData *whole = titled ? [NSJSONSerialization dataWithJSONObject:list options:0 error:NULL] : nil;
	return whole ? [[NSString alloc] initWithData:whole encoding:NSUTF8StringEncoding] : nil;
}

static CGFloat Linear(CGFloat c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
static CGFloat Encoded(CGFloat c) { return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055; }

NSColor *ArcModCalendarTint(NSString *event, NSColor *arc) {
	NSNumber *color;
	@synchronized (Lock()) { color = event ? gEvents[event] : nil; }
	NSColor *own = [arc colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	if (!color || !own) return nil;
	uint32_t value = color.unsignedIntValue;
	CGFloat c[3] = {Linear((value >> 16 & 255) / 255.0), Linear((value >> 8 & 255) / 255.0), Linear((value & 255) / 255.0)};
	const CGFloat weight[3] = {0.2126, 0.7152, 0.0722};
	CGFloat wanted = 0.2126 * Linear(own.redComponent) + 0.7152 * Linear(own.greenComponent) + 0.0722 * Linear(own.blueComponent), light = 0;
	// Arc's dark fill is nearly gray. A little more light lets colors be told apart, and white text keeps a contrast over 6:1.
	if (wanted < 0.11 && own.alphaComponent > 0.9) wanted = 0.11;
	for (int i = 0; i < 3; i++) light += weight[i] * c[i];
	// As light as Arc's color, so that the title on it reads as well: darkened, or mixed with white.
	CGFloat scale = light > wanted ? wanted / light : 1, white = light < wanted ? (wanted - light) / (1 - light) : 0;
	for (int i = 0; i < 3; i++) c[i] = Encoded(MIN(1, c[i] * scale * (1 - white) + white));
	return [NSColor colorWithSRGBRed:c[0] green:c[1] blue:c[2] alpha:own.alphaComponent];
}

// The bridge calls this with the color Arc would use, which it owns, and the event, whose first field is its Swift name (0x1022a4ea8). It gets a color back that it owns.
__attribute__((visibility("default"), used)) void *ArcModCalendarEventColor(void *color, const uintptr_t *event) {
	static void *(*string)(uintptr_t, uintptr_t);
	static dispatch_once_t once;
	dispatch_once(&once, ^{ string = (void *(*)(uintptr_t, uintptr_t))dlsym(RTLD_DEFAULT, "$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF"); });
	if (!string || !color || !event) return color;
	@autoreleasepool {
		NSString *name = CFBridgingRelease(string(event[0], event[1]));
		NSColor *tint = ArcModCalendarTint(name, (__bridge NSColor *)color);
		if (!tint) return color;
		CFRelease(color);
		return (void *)CFBridgingRetain(tint);
	}
}
