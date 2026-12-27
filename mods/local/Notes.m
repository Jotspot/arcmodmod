#import "Notes.h"
#import "Easels.h"
#import "Log.h"
#import "PageRequests.h"
#import <AppKit/AppKit.h>

// Notes and Easels are Arc's own, in its window, sidebar and Library, on files on this Mac: tools/documents-bridge.ts and LocalLibrary.swift.
//
// Before that, both were pages of ArcMod's in a tab, at an address that can't exist, which the engine's request interception answers from here. Such a
// tab still opens: an Easel has Arc's editor over its page (Easels.m), and the notes' page says where they are. Nothing is sent.

static NSString *const kHost = @"notes.arcmod.invalid";
static void Log(NSString *text) { ArcModLogLine(@"notes", text); }
@interface ArcModLocalLibrary : NSObject // LocalLibrary.swift
+ (NSInteger)adoptNotes;
@end
static id Kind(id value, Class kind) { return [value isKindOfClass:kind] ? value : nil; }
static NSDictionary *Dict(id value) { return Kind(value, NSDictionary.class); }
static NSString *Text(id value) { return Kind(value, NSString.class); }

#pragma mark - The page

@protocol ArcModNotesTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(NSError **)error;
- (NSNumber *)subscribe:(id)event autoEnable:(BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification;
@end
@protocol ArcModNotesContents
- (id<ArcModNotesTools>)devTools;
@end
@protocol ArcModNotesNavigation
- (id<ArcModNotesContents>)owner;
@end
@interface ArcModNotesCommand : NSObject
@property(copy, nonatomic) NSString *name, *params;
@end
@implementation ArcModNotesCommand
- (NSString *)domain { return @"Fetch"; }
@end
static NSString *JSON(id value) { return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] encoding:NSUTF8StringEncoding]; }
static ArcModNotesCommand *Fetch(NSString *name, NSDictionary *params) {
	ArcModNotesCommand *command = [ArcModNotesCommand new];
	command.name = name, command.params = JSON(params);
	return command;
}
static BOOL IsNotes(NSURL *url) { return [url isKindOfClass:NSURL.class] && [url.scheme isEqual:@"https"] && [url.host isEqual:kHost]; }

// Only seen for a moment: Arc's editor lies over it (Easels.m), which also gives it its title.
static NSString *const kEaselPage = @"<!doctype html><html lang=en><meta charset=utf-8><meta name=color-scheme content='light dark'><title>Easel</title></html>";

static NSString *const kMovedPage = @"<!doctype html><html lang=en><meta charset=utf-8><meta name=color-scheme content='light dark'><title>Notes</title>"
	"<body style='font:15px -apple-system;display:grid;place-items:center;height:90vh;margin:0'><p>Your notes are in Arc’s own Library now, under Easels &amp; Notes.</p></body></html>";

static void Answer(id<ArcModNotesTools> tools, NSString *request, NSString *type, NSString *body) {
	[tools execute:!body ? Fetch(@"failRequest", @{@"requestId": request, @"errorReason": @"NameNotResolved"}) : Fetch(@"fulfillRequest", @{
		@"requestId": request, @"responseCode": @200,
		@"responseHeaders": @[
			@{@"name": @"Content-Type", @"value": type}, @{@"name": @"Cache-Control", @"value": @"no-store"}, @{@"name": @"Referrer-Policy", @"value": @"no-referrer"},
			@{@"name": @"Cross-Origin-Opener-Policy", @"value": @"same-origin"}, @{@"name": @"Cross-Origin-Resource-Policy", @"value": @"same-origin"},
			@{@"name": @"Content-Security-Policy", @"value": @"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"}],
		@"body": [[body dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0],
	}) completion:^(__unused NSString *result, NSError *error) {
		if (error && [type hasPrefix:@"text/html"]) Log([@"the engine didn't take the page: " stringByAppendingString:error.localizedDescription]);
	} error:NULL];
}

static void Paused(id<ArcModNotesTools> tools, NSString *payload) {
	NSDictionary *paused = Dict(payload ? [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil), *request = Dict(paused[@"request"]);
	NSString *name = Text(paused[@"requestId"]), *address = Text(request[@"url"]);
	NSURL *url = address ? [NSURL URLWithString:address] : nil;
	if (!name || !IsNotes(url)) return; // another feature's
	BOOL page = [paused[@"resourceType"] isEqual:@"Document"] && [request[@"method"] isEqual:@"GET"];
	Answer(tools, name, @"text/html; charset=utf-8", !page ? nil : ArcModEaselInAddress(url) ? kEaselPage : kMovedPage);
}

static char kAnswers;
static void Prepare(id navigation, NSURL *url) {
	if (!IsNotes(url)) return;
	id contents = [navigation respondsToSelector:@selector(owner)] ? [(id<ArcModNotesNavigation>)navigation owner] : nil;
	id<ArcModNotesTools> tools = [contents respondsToSelector:@selector(devTools)] ? [(id<ArcModNotesContents>)contents devTools] : nil;
	if (!tools) return Log(@"the tab has no DevTools; its page can't load");
	if (objc_getAssociatedObject(tools, &kAnswers)) return;
	__weak id<ArcModNotesTools> weakTools = tools;
	NSNumber *subscription = [tools subscribe:Fetch(@"requestPaused", @{}) autoEnable:NO notification:^(__unused NSNumber *number, NSString *payload, __unused NSError *error) {
		void (^answer)(void) = ^{ id<ArcModNotesTools> later = weakTools; if (later) Paused(later, payload); };
		if (NSThread.isMainThread) answer(); else dispatch_async(dispatch_get_main_queue(), answer);
	}];
	NSError *error;
	BOOL on = subscription && [tools execute:Fetch(@"enable", @{@"patterns": ArcModRequestPatterns(tools, [NSString stringWithFormat:@"https://%@/*", kHost])}) completion:^(__unused NSString *result, NSError *failure) {
		if (failure) Log([@"the engine can't answer for the page: " stringByAppendingString:failure.localizedDescription]);
	} error:&error];
	if (on) objc_setAssociatedObject(tools, &kAnswers, subscription, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	else Log([@"the engine can't answer for the page: " stringByAppendingString:error.localizedDescription ?: @"no subscription"]);
}
static id (*gLoad)(id, SEL, NSURL *, id);
static id LoadPage(id self, SEL command, NSURL *url, id origin) {
	Prepare(self, url);
	return gLoad(self, command, url, origin);
}
static id (*gLoadTyped)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL);
static id LoadTyped(id self, SEL command, NSURL *url, id origin, NSInteger transition, BOOL fromAddressBar, BOOL typed) {
	Prepare(self, url);
	return gLoadTyped(self, command, url, origin, transition, fromAddressBar, typed);
}

#pragma mark - Opening it

// As AppleScript's "make new tab" does, with Arc's own code for it (0x1004523a4), in the window in front.
void ArcModOpenInTab(NSString *address) {
	dispatch_async(dispatch_get_main_queue(), ^{
		@try {
			id found = nil;
			for (id window in [NSApp valueForKey:@"appleScriptWindows"]) {
				if (!found || ([[found valueForKey:@"incognito"] boolValue] && ![[window valueForKey:@"incognito"] boolValue])) found = window;
			}
			Class tab = NSClassFromString(@"AppleScriptTabWrapper");
			SEL make = @selector(newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:);
			id made = tab && [found respondsToSelector:make] ? [found newScriptingObjectOfClass:tab forValueForKey:@"appleScriptTabs" withContentsValue:nil properties:@{@"URL": address}] : nil;
			if (made) return;
			Log(found ? @"Arc didn't open a tab" : @"there's no window to open a tab in");
		} @catch (NSException *problem) { Log([@"Arc didn't open a tab: " stringByAppendingString:problem.name]); }
		NSBeep();
	});
}
void ArcModInstallNotes(void) {
	NSInteger adopted = [NSClassFromString(@"ArcModLocalLibrary") adoptNotes];
	if (adopted) Log([NSString stringWithFormat:@"%ld notes were put with Arc's own", (long)adopted]);
	ArcModInstallEasels();
	Class navigation = NSClassFromString(@"ArcWebContentsNavigationController"), tools = NSClassFromString(@"ArcWebContentsDevTools");
	Method load = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:")),
		typed = class_getInstanceMethod(navigation, NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"));
	if (!load || !typed || ![navigation instancesRespondToSelector:@selector(owner)] || ![tools instancesRespondToSelector:@selector(execute:completion:error:)]
		|| ![tools instancesRespondToSelector:@selector(subscribe:autoEnable:notification:)]) return Log(@"the engine isn't the expected one; older tabs of notes and Easels can't open");
	gLoad = (id (*)(id, SEL, NSURL *, id))method_setImplementation(load, (IMP)LoadPage);
	gLoadTyped = (id (*)(id, SEL, NSURL *, id, NSInteger, BOOL, BOOL))method_setImplementation(typed, (IMP)LoadTyped);
}
