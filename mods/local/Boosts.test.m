// What Boosts.m does with a file it can't use, with a stand-in for BoostStore.swift. Run by tools/boosts-bridge.test.ts, in a home folder of its own.
#import "Boosts.m"

static int32_t gAnswer;
static int gFailed;
int32_t ArcModBoostStoreFill(__unused void *store, __unused const char *path) { return gAnswer; }
void *ArcModBoostStoreCopy(__unused const void *store) { return (void *)CFBridgingRetain([@"new" dataUsingEncoding:NSUTF8StringEncoding]); }
static void Check(BOOL ok, const char *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what); gFailed += !ok; }
static NSString *Text(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]; }
static void Save(void) { ArcModSaveBoosts(NULL); ArcModFinishSavingBoosts(); }

int main(int count, char **words) {
	@autoreleasepool {
		NSString *path = ArcModBoostsFile(), *folder = path.stringByDeletingLastPathComponent;
		if (count < 2 || ![path containsString:[@(words[1]) lastPathComponent]]) return puts("FAIL: not in the test's own folder"), 1;
		NSFileManager *files = NSFileManager.defaultManager;
		[files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
		[@"old" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
		gAnswer = -2; ArcModLoadBoosts(NULL); Save();
		Check([Text(path) isEqual:@"old"], "a file that can't be opened is left alone, and not written over");
		gAnswer = -1; ArcModLoadBoosts(NULL);
		NSArray<NSString *> *kept = [files contentsOfDirectoryAtPath:folder error:nil];
		Check(kept.count == 1 && [kept[0] hasPrefix:@"Boosts (damaged, "] && [Text([folder stringByAppendingPathComponent:kept[0]]) isEqual:@"old"], "a damaged one is kept under another name");
		Save();
		Check([Text(path) isEqual:@"new"], "and Boosts are saved again");
		[files setAttributes:@{NSFilePosixPermissions: @0500} ofItemAtPath:folder error:nil];
		ArcModLoadBoosts(NULL);
		[files setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:folder error:nil];
		[@"old" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
		Save();
		Check([Text(path) isEqual:@"old"], "unless it couldn't be put aside");
	}
	return gFailed > 0;
}
