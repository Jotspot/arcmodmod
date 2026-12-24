// clang -fobjc-arc -framework Foundation -o /tmp/t mods/local/ReleaseSource.test.m && /tmp/t
#import "ReleaseSource.m"

#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "failed, line %d: %s\n", __LINE__, #__VA_ARGS__); return 1; } } while (0)

int main(void) { @autoreleasepool {
	ArcModReleaseSource *upstream = [ArcModReleaseSource sourceWithInfo:@{@"ArcModVersion": @"v0.2.5"}];
	CHECK(!upstream.addon && !upstream.localTweaks);
	CHECK([upstream.version isEqual:@"v0.2.5"] && [upstream.shownVersion isEqual:@"v0.2.5"]);
	CHECK([upstream.releasesAPI.absoluteString isEqual:@"https://api.github.com/repos/CryogenicPlanet/arc/releases?per_page=50"]);
	CHECK([upstream.installerName isEqual:@"arcmod-install"]);

	NSDictionary *info = @{@"ArcModVersion": @"v0.2.5", @"ArcModAddonVersion": @"v1.0.0", @"ArcModAddonRepository": @"some-one/tweaks", @"ArcModLocalTweaks": @YES};
	ArcModReleaseSource *addon = [ArcModReleaseSource sourceWithInfo:info];
	CHECK(addon.addon && !addon.localTweaks);
	CHECK([addon.version isEqual:@"v1.0.0"] && [addon.shownVersion isEqual:@"v1.0.0 (on ArcMod v0.2.5)"]);
	CHECK([addon.releasesAPI.absoluteString isEqual:@"https://api.github.com/repos/some-one/tweaks/releases?per_page=50"]);
	CHECK([addon.latestPage.absoluteString isEqual:@"https://github.com/some-one/tweaks/releases/latest"]);
	CHECK([addon.installerName isEqual:@"arcmod-addon-install"]);

	// Half an identity, or a bad one, isn't an add-on.
	for (NSString *repository in @[@"tweaks", @"a/b/c", @"a/b?x=1", @"a/b\n"]) {
		NSMutableDictionary *bad = [info mutableCopy];
		bad[@"ArcModAddonRepository"] = repository;
		CHECK(![ArcModReleaseSource sourceWithInfo:bad].addon);
	}
	CHECK(![ArcModReleaseSource sourceWithInfo:@{@"ArcModAddonRepository": @"a/b", @"ArcModAddonVersion": @1}].addon);
	CHECK([ArcModReleaseSource sourceWithInfo:@{@"ArcModLocalTweaks": @YES}].localTweaks);
	CHECK(![ArcModReleaseSource sourceWithInfo:@{}].version);
	puts("release source: ok");
	return 0;
} }
