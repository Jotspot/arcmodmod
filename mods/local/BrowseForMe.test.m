// Runs BrowseForMe.m as it is for tools/test-browse-for-me.ts, which has headless Chrome in the engine's place: what the engine's DevTools would be
// asked goes out as JSON lines, and requests Chrome paused come in the same way. The agent's answers are made up here.
#import "BrowseForMe.h"
#import "TidyTabs.h"
#import <AppKit/AppKit.h>

NSString *const ArcModBrowseForMeKey = @"ArcModBrowseForMe";
static void Say(NSDictionary *what) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:what options:0 error:NULL];
	fwrite(data.bytes, 1, data.length, stdout), fputc('\n', stdout), fflush(stdout);
}
static NSString *gSite;
NSArray<NSArray<NSString *> *> *ArcModAgentSearch(NSString *search) {
	Say(@{@"searched": search});
	NSArray *otters = @[@"Otters", [gSite stringByAppendingString:@"/otters"], @""];
	return [search hasPrefix:@"rafts"] ? @[otters, @[@"Rafts", [gSite stringByAppendingString:@"/rafts"], @""]] : @[otters];
}
BOOL ArcModWriteReport(__unused NSString *search, NSString *pages, void (^piece)(NSString *), __unused void (^begun)(void (^)(void))) {
	if (![pages containsString:@"hold hands"]) return NO;
	piece(@"{\"overview\":\"They hold hands\",\"title\":\"Otters hold hands\",\"prohibited\":false,");
	piece(@"\"answer\":{\"sectionId\":\"a1b2c3\",\"title\":\"Why\",\"emojiBullets\":[\"🦦 Sleep: They don't drift apart.\"],\"citedSubstring\":null,\"properEntitiesWithContext\":[]},\"sections\":[]}");
	return YES;
}
NSString *ArcModFollowUpSearch(__unused NSArray *earlier, NSString *question, __unused void (^begun)(void (^)(void))) { return [@"rafts: " stringByAppendingString:question]; }
BOOL ArcModWriteFollowUp(NSArray<NSDictionary<NSString *, NSString *> *> *earlier, NSString *question, NSString *pages, void (^piece)(NSString *), void (^begun)(void (^)(void))) {
	__block BOOL stopped = NO;
	begun(^{ stopped = YES; });
	Say(@{@"followUp": @{@"pages": pages, @"earlier": earlier, @"question": question}});
	if ([question isEqual:@"fail"]) return NO;
	if ([question isEqual:@"slow"]) {
		for (int i = 0; i < 100 && !stopped; i++) [NSThread sleepForTimeInterval:0.05];
		if (stopped) return NO;
	}
	NSString *whole = @"{\"overview\":\"Up to an hour\",\"title\":\"Up to <b>an hour</b> at a time\",\"prohibited\":false,\"answer\":{\"sectionId\":\"a1b2c3\",\"title\":\"How long\",\"emojiBullets\":[\"🌊 In kelp: Wrapped in it.\",\"🛟 In rafts: Up to a hundred.\"],"
		@"\"citedSubstring\":\"A raft of otters can hold a hundred of them.\",\"properEntitiesWithContext\":[]},\"sections\":[{\"sectionId\":\"a1b2c4\",\"title\":\"Rafts\",\"emojiBullets\":[\"🦦 Size: Often ten.\"],\"citedSubstring\":null,\"properEntitiesWithContext\":[]}]}";
	piece([whole substringToIndex:60]);
	[NSThread sleepForTimeInterval:0.1];
	piece([whole substringFromIndex:60]);
	return YES;
}

static void (^gPaused)(NSNumber *, NSString *, NSError *);
@interface ArcWebContentsDevTools : NSObject
@end
@implementation ArcWebContentsDevTools
- (BOOL)execute:(id)command completion:(void (^)(NSString *, NSError *))completion error:(__unused NSError **)error {
	Say(@{@"method": [@"Fetch." stringByAppendingString:[command valueForKey:@"name"]], @"params": [NSJSONSerialization JSONObjectWithData:[[command valueForKey:@"params"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]});
	completion(@"{}", nil);
	return YES;
}
- (NSNumber *)subscribe:(__unused id)event autoEnable:(__unused BOOL)enable notification:(void (^)(NSNumber *, NSString *, NSError *))notification { gPaused = notification; return @1; }
@end
@interface TestContents : NSObject
@property (nonatomic) ArcWebContentsDevTools *devTools;
@end
@implementation TestContents
- (NSView *)nativeView { return nil; }
@end
@interface ArcWebContentsNavigationController : NSObject
@property (nonatomic) TestContents *owner;
@end
@implementation ArcWebContentsNavigationController
- (id)load:(__unused NSURL *)url initiatorOrigin:(__unused id)origin { return nil; }
- (id)load:(__unused NSURL *)url initiatorOrigin:(__unused id)origin transition:(__unused NSInteger)transition fromAddressBar:(__unused BOOL)bar typedWithHttpScheme:(__unused BOOL)typed { return nil; }
@end

int main(int count, const char **arguments) {
	@autoreleasepool {
		if (count < 3) return 2;
		gSite = @(arguments[1]);
		[NSUserDefaults.standardUserDefaults setVolatileDomain:@{ArcModBrowseForMeKey: @YES} forName:NSArgumentDomain];
		ArcModInstallBrowseForMe();
		ArcWebContentsNavigationController *navigation = [ArcWebContentsNavigationController new];
		navigation.owner = [TestContents new];
		navigation.owner.devTools = [ArcWebContentsDevTools new];
		NSURL *url = [NSURL URLWithString:@(arguments[2])];
		dispatch_async(dispatch_get_main_queue(), ^{
			[navigation load:url initiatorOrigin:nil];
			Say(@{@"ready": @YES});
		});
		dispatch_async(dispatch_get_global_queue(0, 0), ^{
			char *line = NULL;
			size_t size = 0;
			while (getline(&line, &size, stdin) > 0) {
				NSString *payload = @(line);
				dispatch_async(dispatch_get_main_queue(), ^{ gPaused(@1, payload, nil); });
			}
			exit(0);
		});
		[NSRunLoop.mainRunLoop run];
		(void)navigation;
	}
	return 0;
}
