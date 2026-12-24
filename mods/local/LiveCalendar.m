#import "LiveCalendar.h"
#import "CalendarColors.h"
#import "Log.h"
#import <objc/runtime.h>

static void Log(NSString *text) { ArcModLogLine(@"live calendar", text); }

// Arc opens Google Calendar in a hidden window, listens to its requests, and reads the reply with the events (LiveCalendarClient,
// 0x1022b0000). Two things made that fail every time ("Error executing command: Network.getResponseBody"), and the card stay empty:
// - Arc stops listening once it has seen the reply. ArcMod's engine then turns the whole Network domain off, and the replies it kept are gone.
//   So the domain stays on a while longer, by listening for the same event with nobody to tell.
// - A reply can be asked for before all of it is there. Then ask again shortly.
// Before that, Arc downloads the calendar's page with -[ArcBrowserContext loadUrl:withDelegate:] and takes the account's address from it (#xUserEmail, 0x1022adbbc).
// The engine names no site for such a download, so Chromium holds back every cookie that isn't marked for use across sites, and Google sees nobody signed in.
// Arc then has an empty address, reads the list of calendars all the same, and stops without a word (0x1022ab910). So when the page that comes has no address in it,
// it's downloaded once more with the cookies that a visit to it would send.

@protocol ArcModProtocolCommand
- (NSString *)domain;
- (NSString *)name;
@end
typedef void (^Answer)(NSString *, NSError *);
typedef void (^Notification)(NSNumber *, NSString *, NSError *);
@protocol ArcModDevTools
- (BOOL)execute:(id)command completion:(Answer)completion error:(NSError **)error;
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(Notification)notification;
- (BOOL)unsubscribe:(NSNumber *)identifier;
@end

#ifdef ARCMOD_LIVE_CALENDAR_TEST
static const NSTimeInterval kHold = 0.6, kPause = 0.05, kCookieWait = 2;
#else
static const NSTimeInterval kHold = 15, kPause = 0.15, kCookieWait = 8;
#endif
static const int kTries = 40;

static BOOL (*gExecute)(id, SEL, id, Answer, NSError **);
static NSNumber *(*gSubscribe)(id, SEL, id, BOOL, Notification);
static BOOL (*gUnsubscribe)(id, SEL, NSNumber *);
static char kListener; // what an event's listener heard
static char kListening; // {subscription: event} for the Network domain. All of this is on the main thread.

// What Arc sees on the way, so that the log shows where a preview stops. Only kinds, counts and sizes: never an address, a name or an event's text.
static NSDictionary *Object(NSString *json) {
	NSData *data = [json isKindOfClass:NSString.class] ? [json dataUsingEncoding:NSUTF8StringEncoding] : nil;
	id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
	return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSDictionary *Inside(NSDictionary *object, NSString *key) {
	id value = object[key];
	return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSString *Text(NSDictionary *object, NSString *key) {
	id value = object[key];
	return [value isKindOfClass:NSString.class] ? value : nil;
}
static void NoteEvent(NSString *name, NSString *json) {
	if (![json isKindOfClass:NSString.class] || ![json containsString:@"google.com"]) return;
	NSDictionary *whole = Object(json), *event = Inside(whole, @"params") ?: whole, *response = Inside(event, @"response");
	NSURL *address = [NSURL URLWithString:Text(response ?: Inside(event, @"request"), @"url") ?: @""];
	NSString *type = Text(event, @"type") ?: @"no type", *last = address.lastPathComponent, *what = nil;
	if ([address.host hasSuffix:@"google.com"] && ([last isEqual:@"events"] || [last isEqual:@"secondarycalendars"])) what = last;
	else if ([type isEqual:@"Document"] && [address.host isEqual:@"accounts.google.com"]) what = @"Google's sign-in page";
	else if ([type isEqual:@"Document"] && [address.host isEqual:@"calendar.google.com"]) what = [last isEqual:@"embed"] ? @"the agenda page" : @"the calendar page";
	if (what) Log([NSString stringWithFormat:@"%@: %@ (%@, status %@)", name, what, type, response[@"status"] ?: @"none yet"]);
}
static void NoteReply(NSString *result) {
	NSDictionary *reply = Object(result);
	NSString *body = Text(reply, @"body");
	id encoded = reply[@"base64Encoded"];
	if (body && [encoded isKindOfClass:NSNumber.class] && [encoded boolValue]) {
		NSData *data = [[NSData alloc] initWithBase64EncodedString:body options:0];
		body = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
	}
	if ([body containsString:@"[[\"secondarycalendarsaction"]) { Log([NSString stringWithFormat:@"read the list of calendars, %lu characters", (unsigned long)body.length]); return; }
	id items = Object(body)[@"items"];
	if (![items isKindOfClass:NSArray.class]) { Log([NSString stringWithFormat:@"read a reply without events, %lu characters", (unsigned long)body.length]); return; }
	NSCountedSet *missing = [NSCountedSet new];
	for (NSDictionary *item in items)
		for (NSString *key in @[@"id", @"status", @"summary", @"htmlLink", @"start", @"end", @"creator", @"organizer"])
			if (![item isKindOfClass:NSDictionary.class] || !item[key]) [missing addObject:key];
	NSMutableArray<NSString *> *lacking = [NSMutableArray new];
	for (NSString *key in missing) [lacking addObject:[NSString stringWithFormat:@"%@ %lu", key, (unsigned long)[missing countForObject:key]]];
	Log([NSString stringWithFormat:@"read %lu events; fields missing: %@", (unsigned long)[items count], lacking.count ? [[lacking sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "] : @"none"]);
}

// What one of Arc's listeners heard, written down when it stops. Only once a calendar page was among it, so other pages' listeners stay out of the log.
@interface ArcModCalendarListener : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSCountedSet<NSString *> *types;
@property (nonatomic) NSDate *started;
@end
@implementation ArcModCalendarListener
@end
static NSDate *gCalendarLoaded; // when Arc last opened a calendar page
static BOOL CalendarIsLoading(void) { return gCalendarLoaded && -gCalendarLoaded.timeIntervalSinceNow < 30; }

static BOOL NoteLoad(id address) {
	NSURLComponents *parts = [address isKindOfClass:NSURL.class] ? [NSURLComponents componentsWithURL:address resolvingAgainstBaseURL:YES] : nil;
	if (![parts.host isEqual:@"calendar.google.com"]) return NO;
	gCalendarLoaded = [NSDate date];
	NSUInteger sources = 0;
	for (NSURLQueryItem *item in parts.queryItems) sources += [item.name isEqual:@"src"];
	Log([NSString stringWithFormat:@"Arc opens %@: %lu calendars, agenda %@, cut short by a # %@", [parts.path hasSuffix:@"/embed"] ? @"the agenda page" : @"a calendar page",
		(unsigned long)sources, [parts.query containsString:@"mode=AGENDA"] ? @"yes" : @"no", parts.fragment ? @"yes" : @"no"]);
	return YES;
}
static id (*gLoadTyped)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL);
static id LoadTyped(id self, SEL command, NSURL *address, id origin, NSInteger transition, BOOL fromAddressBar, BOOL typed) {
	BOOL calendar = NoteLoad(address);
	id navigation = gLoadTyped(self, command, address, origin, transition, fromAddressBar, typed);
	if (calendar && !navigation) Log(@"the engine started nothing for that address");
	return navigation;
}

static void After(NSTimeInterval seconds, dispatch_block_t block) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block); }

static NSNumber *Subscribe(id self, SEL command, id<ArcModProtocolCommand> event, BOOL enable, Notification notification) {
	BOOL network = [event.domain isEqual:@"Network"];
	Notification passed = notification;
	ArcModCalendarListener *listener = nil;
	if (network && notification) {
		NSString *name = [event.name copy];
		listener = [ArcModCalendarListener new];
		listener.name = name;
		listener.types = [NSCountedSet new];
		listener.started = [NSDate date];
		passed = ^(NSNumber *subscription, NSString *json, NSError *error) {
			if (error) [listener.types addObject:@"error"];
			else if (CalendarIsLoading()) [listener.types addObject:Text(Object(json), @"type") ?: @"no type"];
			NoteEvent(name, json);
			notification(subscription, json, error);
		};
	}
	NSNumber *identifier = gSubscribe(self, command, event, enable, passed);
	if (network && !identifier) Log(@"the engine refused a listener");
	if (identifier && listener) {
		objc_setAssociatedObject(event, &kListener, listener, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		if (CalendarIsLoading()) Log([NSString stringWithFormat:@"Arc listens for %@", listener.name]);
	}
	if (identifier && network) {
		NSMutableDictionary *listening = objc_getAssociatedObject(self, &kListening);
		if (!listening) objc_setAssociatedObject(self, &kListening, listening = [NSMutableDictionary new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		listening[identifier] = event;
	}
	return identifier;
}
// Ends once nobody listens to the domain any more: ending sooner would turn it off for them too.
static void EndHold(__weak id weakTools, NSNumber *hold) {
	After(kHold, ^{
		id tools = weakTools;
		if (!tools) return;
		if ([objc_getAssociatedObject(tools, &kListening) count]) EndHold(weakTools, hold);
		else gUnsubscribe(tools, @selector(unsubscribe:), hold);
	});
}
static BOOL Unsubscribe(id self, SEL command, NSNumber *identifier) {
	NSMutableDictionary *listening = objc_getAssociatedObject(self, &kListening);
	id event = identifier ? listening[identifier] : nil;
	if (event) {
		ArcModCalendarListener *listener = objc_getAssociatedObject(event, &kListener);
		if (listener && CalendarIsLoading()) {
			NSMutableArray<NSString *> *heard = [NSMutableArray new];
			for (NSString *type in listener.types) [heard addObject:[NSString stringWithFormat:@"%@ %lu", type, (unsigned long)[listener.types countForObject:type]]];
			Log([NSString stringWithFormat:@"Arc stops listening for %@ after %.1f s; it heard: %@", listener.name, -listener.started.timeIntervalSinceNow, heard.count ? [[heard sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "] : @"nothing"]);
		}
		[listening removeObjectForKey:identifier];
		NSNumber *hold = gSubscribe(self, @selector(subscribe:autoEnable:notification:), event, NO, nil);
		if (hold) EndHold(self, hold);
	}
	return gUnsubscribe(self, command, identifier);
}

// The same reply, with a title for each event.
static NSString *Completed(NSString *result) {
	NSMutableDictionary *reply = [Object(result) mutableCopy];
	NSString *body = Text(reply, @"body");
	id encoded = reply[@"base64Encoded"];
	if (!body || ([encoded isKindOfClass:NSNumber.class] && [encoded boolValue])) return result;
	NSString *events = ArcModCompletedEvents(body);
	if (!events) return result;
	reply[@"body"] = events;
	NSData *data = [NSJSONSerialization dataWithJSONObject:reply options:0 error:NULL];
	return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : result;
}

static BOOL Ask(id self, id request, Answer answer, NSError **error, int triesLeft) {
	__weak id weakSelf = self;
	return gExecute(self, @selector(execute:completion:error:), request, ^(NSString *result, NSError *failure) {
		id tools = weakSelf;
		if (failure && tools && triesLeft > 0 && [failure.localizedDescription containsString:@"No data found for resource"]) {
			After(kPause, ^{
				id later = weakSelf;
				if (later && Ask(later, request, answer, NULL, triesLeft - 1)) return;
				Log(later ? @"a page's reply couldn't be asked for again" : @"Arc closed its page before a reply could be read");
				answer(nil, failure);
			});
			return;
		}
		if (failure) Log([@"a page's reply couldn't be read: " stringByAppendingString:failure.localizedDescription]);
		else {
			NoteReply(result);
			result = Completed(result);
		}
		answer(result, failure);
	}, error);
}
static BOOL Execute(id self, SEL command, id<ArcModProtocolCommand> request, Answer answer, NSError **error) {
	if (!answer || ![request.domain isEqual:@"Network"] || ![request.name isEqual:@"getResponseBody"]) return gExecute(self, command, request, answer, error);
	return Ask(self, request, [answer copy], error, kTries);
}

@protocol ArcModCalendarPageDelegate <NSObject>
- (void)didReceiveHeaders:(NSString *)token withFinalURL:(NSString *)url withCode:(int)code withHeaders:(NSDictionary *)headers;
- (void)didReceiveData:(NSString *)token withData:(NSData *)data;
- (void)didFinish:(NSString *)token;
@end
@protocol ArcModCookies
- (void)getAllCookies:(NSURL *)url completion:(void (^)(NSArray *))completion;
@end

static BOOL HasAccount(NSData *page) {
	NSString *html = page ? [[NSString alloc] initWithData:page encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:page encoding:NSISOLatin1StringEncoding] : nil;
	return html && [html rangeOfString:@"\\sid\\s*=\\s*[\"']?xUserEmail[\"']?[^>]*>\\s*[^<\\s]" options:NSRegularExpressionSearch].location != NSNotFound;
}

/// Stands between the engine and Arc while the calendar's page is downloaded. Arc gets one page and one ending, whichever download they came from.
@interface ArcModCalendarPage : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, strong) id<ArcModCalendarPageDelegate> delegate;
@property (nonatomic, strong) id<ArcModCookies> context;
@property (nonatomic, copy) NSURL *address;
@end
@implementation ArcModCalendarPage {
	NSMutableData *_body;
	NSString *_url;
	NSDictionary *_headers;
	int _code;
	BOOL _done;
}
- (BOOL)respondsToSelector:(SEL)selector { return [super respondsToSelector:selector] || [self.delegate respondsToSelector:selector]; }
- (id)forwardingTargetForSelector:(__unused SEL)selector { return self.delegate; }
- (void)didReceiveHeaders:(__unused NSString *)token withFinalURL:(NSString *)url withCode:(int)code withHeaders:(NSDictionary *)headers {
	_url = [url copy];
	_code = code;
	_headers = [headers copy];
}
- (void)didReceiveData:(__unused NSString *)token withData:(NSData *)data {
	if (!_body) _body = [NSMutableData new];
	[_body appendData:data];
}
- (void)didFinish:(NSString *)token {
	if (HasAccount(_body)) { [self give:token]; return; }
	Log(@"the calendar's page came without an account; asking again with the profile's cookies");
	After(kCookieWait, ^{ [self give:token]; }); // in case the profile is gone and never answers
	[self.context getAllCookies:self.address completion:^(NSArray *cookies) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self askWithCookies:cookies token:token]; });
	}];
}
- (void)askWithCookies:(NSArray *)cookies token:(NSString *)token {
	NSMutableArray<NSString *> *pairs = [NSMutableArray new];
	for (id cookie in cookies) {
		// A partitioned cookie belongs to an embed on another site.
		if ([cookie respondsToSelector:NSSelectorFromString(@"arcmodPartitioned")] && [[cookie valueForKey:@"arcmodPartitioned"] boolValue]) continue;
		NSString *name = [cookie valueForKey:@"name"], *value = [cookie valueForKey:@"value"];
		[pairs addObject:name.length ? [NSString stringWithFormat:@"%@=%@", name, value ?: @""] : value ?: @""];
	}
	if (!pairs.count) Log(@"the profile has no cookies for the calendar");
	if (_done || !pairs.count) { [self give:token]; return; }
	NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
	configuration.HTTPShouldSetCookies = NO;
	configuration.timeoutIntervalForResource = kCookieWait - 1;
	NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:NSOperationQueue.mainQueue];
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:self.address];
	[request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36" forHTTPHeaderField:@"User-Agent"];
	[request setValue:@"text/html,*/*" forHTTPHeaderField:@"Accept"];
	[request setValue:[pairs componentsJoinedByString:@"; "] forHTTPHeaderField:@"Cookie"];
	[[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		NSHTTPURLResponse *reply = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
		BOOL found = !error && reply.statusCode == 200 && HasAccount(data);
		Log([NSString stringWithFormat:@"the calendar's page with cookies: status %ld, account %@", (long)reply.statusCode, found ? @"found" : @"missing"]);
		if (found && !self->_done) {
			self->_body = [data mutableCopy];
			self->_url = self.address.absoluteString;
			self->_code = 200;
			self->_headers = @{@"content-type": @"text/html; charset=utf-8"};
		}
		[self give:token];
	}] resume];
	[session finishTasksAndInvalidate];
}
// The cookies are for this address only, so they don't follow it elsewhere.
- (void)URLSession:(__unused NSURLSession *)session task:(__unused NSURLSessionTask *)task willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)response
	newRequest:(__unused NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler { completionHandler(nil); }
- (void)give:(NSString *)token {
	if (_done) return;
	_done = YES;
	if (HasAccount(_body)) ArcModReadCalendarColors([[NSString alloc] initWithData:_body encoding:NSUTF8StringEncoding]);
	if (_url) [self.delegate didReceiveHeaders:token withFinalURL:_url withCode:_code withHeaders:_headers];
	if (_body) [self.delegate didReceiveData:token withData:_body];
	[self.delegate didFinish:token];
}
@end

static id (*gDownload)(id, SEL, id, id);
static id Download(id self, SEL command, id configuration, id delegate) {
	NSURL *address = [configuration valueForKey:@"url"];
	if (delegate && [address.scheme isEqual:@"https"] && [address.host isEqual:@"calendar.google.com"] && [address.path hasPrefix:@"/calendar"] && [[configuration valueForKey:@"method"] integerValue] == 0
		&& [delegate respondsToSelector:@selector(didReceiveHeaders:withFinalURL:withCode:withHeaders:)] && [delegate respondsToSelector:@selector(didReceiveData:withData:)] && [delegate respondsToSelector:@selector(didFinish:)]) {
		ArcModCalendarPage *page = [ArcModCalendarPage new];
		page.delegate = delegate;
		page.context = self;
		page.address = address;
		delegate = page;
	}
	return gDownload(self, command, configuration, delegate);
}

void ArcModInstallLiveCalendar(void) {
	Class context = NSClassFromString(@"ArcBrowserContext"), configuration = NSClassFromString(@"ArcURLLoadConfiguration");
	Method download = class_getInstanceMethod(context, NSSelectorFromString(@"loadUrl:withDelegate:"));
	if (download && [context instancesRespondToSelector:@selector(getAllCookies:completion:)] && [configuration instancesRespondToSelector:NSSelectorFromString(@"url")] && [configuration instancesRespondToSelector:NSSelectorFromString(@"method")])
		gDownload = (id (*)(id, SEL, id, id))method_setImplementation(download, (IMP)Download);
	else Log(@"the engine isn't the expected one; the calendar's page is read as it is");
	Class tools = NSClassFromString(@"ArcWebContentsDevTools");
	Method execute = class_getInstanceMethod(tools, @selector(execute:completion:error:)), subscribe = class_getInstanceMethod(tools, @selector(subscribe:autoEnable:notification:)),
		unsubscribe = class_getInstanceMethod(tools, @selector(unsubscribe:));
	if (!execute || !subscribe || !unsubscribe) {
		Log(@"the engine isn't the expected one; it's left as it is");
		return;
	}
	gExecute = (BOOL (*)(id, SEL, id, Answer, NSError **))method_setImplementation(execute, (IMP)Execute);
	gSubscribe = (NSNumber *(*)(id, SEL, id, BOOL, Notification))method_setImplementation(subscribe, (IMP)Subscribe);
	gUnsubscribe = (BOOL (*)(id, SEL, NSNumber *))method_setImplementation(unsubscribe, (IMP)Unsubscribe);
	Class navigation = NSClassFromString(@"ArcWebContentsNavigationController");
	Method typed = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"));
	if (typed) gLoadTyped = (id (*)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL))method_setImplementation(typed, (IMP)LoadTyped);
}
