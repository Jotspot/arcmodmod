#import "Boosts.h"
#import "Log.h"
#import <AppKit/AppKit.h>

// BoostStore.swift
extern int32_t ArcModBoostStoreFill(void *store, const char *path);
extern void *ArcModBoostStoreCopy(const void *store);

static BOOL gUnreadable; // the file is there but couldn't be read or put aside, so it isn't written over
static BOOL gToldOfSaving;

NSString *ArcModBoostsFile(void) {
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *data = [support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"] ?: @"ArcMod"];
	return [[data stringByAppendingPathComponent:@"ArcMod Boosts"] stringByAppendingPathComponent:@"Boosts.json"];
}

static dispatch_queue_t ArcModBoostsQueue(void) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("arcmod.boosts", DISPATCH_QUEUE_SERIAL); });
	return queue;
}

// On the browser window, once there is one: the store is made while Arc is still opening.
static void Tell(NSString *title, NSString *text, NSString *file, int tries) {
	dispatch_async(dispatch_get_main_queue(), ^{
		NSWindow *window = NSApp.mainWindow;
		if (!window.visible || window.attachedSheet) {
			if (tries > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Tell(title, text, file, tries - 1); });
			return;
		}
		NSAlert *alert = [NSAlert new];
		alert.messageText = title, alert.informativeText = text;
		[alert addButtonWithTitle:@"OK"];
		if (file) [alert addButtonWithTitle:@"Show in Finder"];
		[alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse answer) {
			if (answer == NSAlertSecondButtonReturn) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:file]]];
		}];
	});
}
static const int kTries = 600;

// Keeps a damaged file under another name, so that new Boosts can be saved. Its new path, or nil.
static NSString *PutAside(NSString *path) {
	NSDateFormatter *format = [NSDateFormatter new];
	format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"], format.dateFormat = @"yyyy-MM-dd HH.mm.ss";
	NSString *aside = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:[NSString stringWithFormat:@"Boosts (damaged, %@).json", [format stringFromDate:NSDate.date]]];
	return [NSFileManager.defaultManager moveItemAtPath:path toPath:aside error:nil] ? aside : nil; // never over another file
}

__attribute__((visibility("default"), used)) void ArcModLoadBoosts(void *store) {
	@autoreleasepool {
		NSString *path = ArcModBoostsFile();
		int32_t result = ArcModBoostStoreFill(store, path.fileSystemRepresentation);
		NSString *aside = result == -1 ? PutAside(path) : nil;
		gUnreadable = result < 0 && !aside;
		if (result >= 0) return ArcModLogLine(@"boosts", result ? @"loaded" : @"none saved yet");
		ArcModLogLine(@"boosts", aside ? @"the saved file is damaged, so it was put aside" : @"the saved file can't be read, so it's left as it is and changes aren't saved");
		if (aside) Tell(@"Your saved Boosts couldn’t be read.", @"The file they’re kept in is damaged. ArcMod kept it under another name and started a new one, so Boosts you make from now on are saved.", aside, kTries);
		else Tell(@"Your saved Boosts can’t be opened.", @"ArcMod left the file as it is, so your Boosts are missing and changes to them won’t be saved. Check that you can open the file, then reopen ArcMod.", path, kTries);
	}
}

// Copied at once, on the main thread, where Arc changes the store. Written in the background, in order.
__attribute__((visibility("default"), used)) void ArcModSaveBoosts(void *store) {
	@autoreleasepool {
		if (gUnreadable) return;
		void *copied = ArcModBoostStoreCopy(store);
		if (!copied) return ArcModLogLine(@"boosts", @"couldn't be copied for saving");
		NSData *data = (__bridge_transfer NSData *)copied;
		NSString *path = ArcModBoostsFile();
		dispatch_async(ArcModBoostsQueue(), ^{
			NSError *error;
			[NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES
				attributes:@{NSFilePosixPermissions: @0700} error:nil];
			if ([data writeToFile:path options:NSDataWritingAtomic error:&error]) return (void)(gToldOfSaving = NO);
			ArcModLogLine(@"boosts", [NSString stringWithFormat:@"couldn't be saved (%@ %ld)", error.domain, (long)error.code]);
			if (gToldOfSaving) return;
			gToldOfSaving = YES;
			Tell(@"Your Boosts couldn’t be saved.", [error.localizedDescription stringByAppendingString:@" It will be tried again when a Boost changes."], nil, kTries);
		});
	}
}

void ArcModFinishSavingBoosts(void) { dispatch_sync(ArcModBoostsQueue(), ^{}); }
