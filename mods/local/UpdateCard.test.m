// clang -fobjc-arc -framework Foundation mods/local/UpdateCard.m mods/local/UpdateCard.test.m, then: ARCMOD_SPARKLE=/Applications/ArcMod.app/Contents/Frameworks/Sparkle.framework/Sparkle a.out
#import "UpdateCard.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// A made-up updater and Arc-like delegate. SUAppcastItem is Sparkle's own if ARCMOD_SPARKLE names its framework.
static NSMutableArray<NSString *> *gTold;
static dispatch_block_t gInstall;
@interface SPUUpdater : NSObject
@end
@implementation SPUUpdater
- (instancetype)initWithHostBundle:(__unused NSBundle *)host applicationBundle:(__unused NSBundle *)application userDriver:(__unused id)driver delegate:(__unused id)delegate { return [super init]; }
@end
@interface Manager : NSObject
@end
@implementation Manager
- (void)tell:(NSString *)what item:(id)item { [gTold addObject:[NSString stringWithFormat:@"%@ %@", what, [item valueForKey:@"displayVersionString"]]]; }
- (void)updater:(__unused id)updater didFindValidUpdate:(id)item { [self tell:@"found" item:item]; }
- (void)updater:(__unused id)updater didDownloadUpdate:(id)item { [self tell:@"downloaded" item:item]; }
- (BOOL)updater:(__unused id)updater willInstallUpdateOnQuit:(id)item immediateInstallationBlock:(dispatch_block_t)install { [self tell:@"ready" item:item]; gInstall = install; return YES; }
@end

static int failures;
static void Check(NSString *what, BOOL ok) { printf("%s  %s\n", ok ? "ok" : "FAILED", what.UTF8String); failures += !ok; }

int main(void) { @autoreleasepool {
	NSString *suite = [@"arcmod-update-card-test-" stringByAppendingString:NSUUID.UUID.UUIDString], *key = @"softwareUpdaterWillRelaunchApp";
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
	NSDictionary *(^copy)(NSString *) = ^(NSString *version) { return @{@"ArcModAddonVersion": version}; };
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.2"));
	Check(@"no card on a new install", ![defaults boolForKey:key]);
	[defaults setBool:YES forKey:@"hasLaunchedBefore"];
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.2"));
	Check(@"no card when nothing changed", ![defaults boolForKey:key]);
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.10"));
	Check(@"a card after an update", [defaults boolForKey:key]);
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.10"));
	Check(@"once", ![defaults boolForKey:key]);
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.9"));
	Check(@"no card for an older version", ![defaults boolForKey:key]);
	[defaults removeObjectForKey:@"ArcModSeenVersion"];
	ArcModSettleUpdateCard(defaults, copy(@"v1.1.11"));
	Check(@"a card on the first version that has it", [defaults boolForKey:key]);
	ArcModSettleUpdateCard(defaults, @{});
	Check(@"none for ArcMod without the tweaks", ![defaults boolForKey:key]);
	[defaults removePersistentDomainForName:suite];

	const char *sparkle = getenv("ARCMOD_SPARKLE");
	if (sparkle && dlopen(sparkle, RTLD_NOW)) {
		gTold = [NSMutableArray new];
		Method init = class_getInstanceMethod(SPUUpdater.class, @selector(initWithHostBundle:applicationBundle:userDriver:delegate:));
		IMP before = method_getImplementation(init);
		Check(@"no banner before Arc has an updater", !ArcModShowUpdateReady(@"v1.2.0", ^{}));
		ArcModInstallUpdateCard();
		Check(@"Arc's updater is noticed", method_getImplementation(init) != before);
		Manager *manager = [Manager new];
		SPUUpdater *updater = [[SPUUpdater alloc] initWithHostBundle:NSBundle.mainBundle applicationBundle:NSBundle.mainBundle userDriver:nil delegate:manager];
		__block BOOL restarted = NO;
		Check(@"Arc is told, as Sparkle tells it", updater && ArcModShowUpdateReady(@"v1.2.0", ^{ restarted = YES; }) && [gTold isEqual:@[@"found 1.2.0", @"downloaded 1.2.0", @"ready 1.2.0"]]);
		if (gInstall) gInstall();
		Check(@"its button restarts with the update", restarted);
	}
	return failures ? 1 : 0;
} }
