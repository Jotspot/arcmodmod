#import "UpdateCard.h"
#import "Log.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const ArcModSeenVersionKey = @"ArcModSeenVersion";
static NSString *const PendingKey = @"ArcModUpdateCardPending"; // we set Arc's setting, so we take it back
static NSString *const ArcKey = @"softwareUpdaterWillRelaunchApp";

BOOL ArcModWasUpdated(NSString *seen, NSString *version, BOOL ranBefore) {
	if (!version.length) return NO;
	if (!seen.length) return ranBefore;
	return [seen compare:version options:NSNumericSearch] == NSOrderedAscending;
}

void ArcModSettleUpdateCard(NSUserDefaults *defaults, NSDictionary *info) {
	// Arc also brings the windows back while its setting is on, so it stays for one launch.
	if ([defaults boolForKey:PendingKey]) {
		[defaults removeObjectForKey:ArcKey];
		[defaults removeObjectForKey:PendingKey];
	}
	NSString *version = info[@"ArcModAddonVersion"];
	if (![version isKindOfClass:NSString.class]) return; // the page it opens is Arc Mod Mod's
	id seen = [defaults objectForKey:ArcModSeenVersionKey];
	if (ArcModWasUpdated([seen isKindOfClass:NSString.class] ? seen : nil, version, [defaults boolForKey:@"hasLaunchedBefore"])) {
		[defaults setBool:YES forKey:ArcKey];
		[defaults setBool:YES forKey:PendingKey];
		ArcModLogLine(@"update card", @"this copy was updated");
	}
	[defaults setObject:version forKey:ArcModSeenVersionKey];
}

#pragma mark - Arc's "An update is ready!"

typedef id (*UpdaterInitIMP)(__attribute__((ns_consumed)) id, SEL, NSBundle *, NSBundle *, id, id) __attribute__((ns_returns_retained));
static UpdaterInitIMP gUpdaterInit;
static __weak id gUpdater, gManager;
__attribute__((ns_returns_retained)) static id UpdaterInit(__attribute__((ns_consumed)) id self, SEL command, NSBundle *host, NSBundle *application, id driver, id manager) {
	id updater = gUpdaterInit(self, command, host, application, driver, manager);
	gUpdater = updater;
	gManager = manager;
	return updater;
}

BOOL ArcModShowUpdateReady(NSString *version, dispatch_block_t restart) {
	id updater = gUpdater, manager = gManager;
	SEL found = NSSelectorFromString(@"updater:didFindValidUpdate:"), downloaded = NSSelectorFromString(@"updater:didDownloadUpdate:"),
		ready = NSSelectorFromString(@"updater:willInstallUpdateOnQuit:immediateInstallationBlock:"), make = NSSelectorFromString(@"initWithDictionary:");
	Class item = NSClassFromString(@"SUAppcastItem");
	if (!updater || !version.length || ![item instancesRespondToSelector:make]) return NO;
	for (NSValue *each in @[[NSValue valueWithPointer:found], [NSValue valueWithPointer:downloaded], [NSValue valueWithPointer:ready]]) if (![manager respondsToSelector:each.pointerValue]) return NO;
	NSString *number = [version hasPrefix:@"v"] ? [version substringFromIndex:1] : version;
	id update = ((__attribute__((ns_returns_retained)) id (*)(__attribute__((ns_consumed)) id, SEL, NSDictionary *))objc_msgSend)([item alloc], make, @{
		@"title": [@"Arc Mod Mod " stringByAppendingString:number], @"sparkle:version": number, @"sparkle:shortVersionString": number,
		@"enclosure": @{@"url": @"https://github.com/Jotspot/arcmodmod/releases", @"sparkle:version": number, @"sparkle:shortVersionString": number, @"length": @"1", @"type": @"application/octet-stream"}});
	if (!update) return NO;
	((void (*)(id, SEL, id, id))objc_msgSend)(manager, found, updater, update);
	((void (*)(id, SEL, id, id))objc_msgSend)(manager, downloaded, updater, update);
	((BOOL (*)(id, SEL, id, id, id))objc_msgSend)(manager, ready, updater, update, restart);
	ArcModLogLine(@"update card", @"Arc was told that an update is ready");
	return YES;
}

void ArcModInstallUpdateCard(void) {
	Method init = class_getInstanceMethod(NSClassFromString(@"SPUUpdater"), NSSelectorFromString(@"initWithHostBundle:applicationBundle:userDriver:delegate:"));
	if (init) gUpdaterInit = (UpdaterInitIMP)method_setImplementation(init, (IMP)UpdaterInit);
	ArcModSettleUpdateCard(NSUserDefaults.standardUserDefaults, NSBundle.mainBundle.infoDictionary);
}
