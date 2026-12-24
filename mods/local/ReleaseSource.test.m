// clang -fobjc-arc -framework Foundation -o /tmp/t mods/local/ReleaseSource.test.m && /tmp/t
#import "ReleaseSource.m"

#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "failed, line %d: %s\n", __LINE__, #__VA_ARGS__); return 1; } } while (0)

static NSDictionary *Release(id tag, BOOL draft, BOOL pre) {
	return @{@"tag_name": tag, @"draft": @(draft), @"prerelease": @(pre), @"html_url": [NSString stringWithFormat:@"https://github.com/a/b/releases/tag/%@", tag]};
}

int main(void) { @autoreleasepool {
	NSArray<ArcModReleaseSource *> *plain = [ArcModReleaseSource sourcesWithInfo:@{@"ArcModVersion": @"v0.2.5"}];
	CHECK(plain.count == 1 && [plain[0].name isEqual:@"ArcMod"] && plain[0].way == ArcModUpdateInstalls && !plain[0].localTweaks);
	CHECK([plain[0].releasesAPI.absoluteString isEqual:@"https://api.github.com/repos/CryogenicPlanet/arc/releases?per_page=50"]);
	CHECK([plain[0].installerName isEqual:@"arcmod-install"]);

	// A shared copy: ours installs, upstream's is only told about.
	NSMutableDictionary *info = [@{@"ArcModVersion": @"v0.2.5", @"ArcModAddonVersion": @"v1.0.0", @"ArcModAddonRepository": @"some-one/tweaks"} mutableCopy];
	NSArray<ArcModReleaseSource *> *shared = [ArcModReleaseSource sourcesWithInfo:info];
	CHECK(shared.count == 2 && [shared[0].name isEqual:@"Arc Mod Mod"] && [shared[0].version isEqual:@"v1.0.0"] && [shared[1].version isEqual:@"v0.2.5"]);
	CHECK(shared[0].way == ArcModUpdateInstalls && shared[1].way == ArcModUpdateWaits);
	CHECK([shared[0].releasesAPI.absoluteString isEqual:@"https://api.github.com/repos/some-one/tweaks/releases?per_page=50"]);
	CHECK([shared[0].latestPage.absoluteString isEqual:@"https://github.com/some-one/tweaks/releases/latest"]);
	CHECK([shared[0].installerName isEqual:@"arcmod-addon-install"]);

	// One built here: upstream's installs, with a warning, and ours is only shown, as it would replace the user's own build.
	info[@"ArcModLocalTweaks"] = @YES;
	NSArray<ArcModReleaseSource *> *local = [ArcModReleaseSource sourcesWithInfo:info];
	CHECK(local.count == 2 && local[0].way == ArcModUpdateOnPage && local[1].way == ArcModUpdateInstalls && local[1].localTweaks);

	// Half an identity, or a bad one, is just ArcMod.
	for (NSString *repository in @[@"tweaks", @"a/b/c", @"a/b?x=1", @"a/b\n"]) {
		info[@"ArcModAddonRepository"] = repository;
		CHECK([ArcModReleaseSource sourcesWithInfo:info].count == 1);
	}
	CHECK(![ArcModReleaseSource sourcesWithInfo:@{}][0].version);

	// What a check finds.
	ArcModReleaseSource *mod = shared[0], *base = shared[1];
	CHECK([mod.action isEqual:@"Check for Arc Mod Mod Updates\u2026"]);
	CHECK(![mod readReleases:@{@"message": @"rate limited"}] && ![mod readReleases:nil]);
	CHECK([mod readReleases:@[]] && !mod.available);
	NSArray *list = @[Release(@"v1.0.9", NO, NO), Release(@"v1.0.10", NO, NO), Release(@"v9.0.0", YES, NO), Release(@"v8.0.0", NO, YES), Release(@"v7.0", NO, NO), @"junk", @{@"tag_name": @3}];
	CHECK([mod readReleases:list] && [mod.available isEqual:@"v1.0.10"] && [mod.availablePage.absoluteString hasSuffix:@"/v1.0.10"]);
	CHECK([mod.action isEqual:@"Update Arc Mod Mod to v1.0.10\u2026"]);
	CHECK([base readReleases:@[Release(@"v0.2.6", NO, NO)]] && [base.action isEqual:@"ArcMod v0.2.6 Is Out\u2026"]);
	CHECK([base readReleases:@[Release(@"v0.2.5", NO, NO), Release(@"v0.2.4", NO, NO)]] && !base.available && !base.availablePage);
	ArcModReleaseSource *ahead = [ArcModReleaseSource sourcesWithInfo:@{@"ArcModVersion": @"v0.2.5-3-g1a2b3c4-dirty"}][0];
	CHECK([ahead readReleases:@[Release(@"v0.2.5", NO, NO)]] && !ahead.available);
	puts("release sources: ok");
	return 0;
} }
