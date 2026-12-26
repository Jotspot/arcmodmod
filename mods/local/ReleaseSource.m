#import "ReleaseSource.h"

static NSString *Matching(id value, NSString *pattern) {
	return [value isKindOfClass:NSString.class] && [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound ? value : nil;
}

// Releases are tags vX.Y.Z. A build's own version can be `git describe`'s, such as v0.1.0-3-g1a2b3c4 or v0.1.0-dirty; one without
// a version counts as 0.0.0.
static NSArray<NSNumber *> *Parts(id version, BOOL exact) {
	NSString *pattern = exact ? @"\\Av\\d+\\.\\d+\\.\\d+\\z" : @"\\Av\\d+\\.\\d+\\.\\d+(-\\d+-g[0-9a-f]+)?(-dirty)?\\z";
	if (!Matching(version, pattern)) return exact ? nil : @[@0, @0, @0];
	NSArray<NSString *> *parts = [[[version substringFromIndex:1] componentsSeparatedByString:@"-"].firstObject componentsSeparatedByString:@"."];
	return @[@(parts[0].integerValue), @(parts[1].integerValue), @(parts[2].integerValue)];
}
static BOOL Newer(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {
	for (NSUInteger i = 0; i < 3; i++) if (![a[i] isEqual:b[i]]) return a[i].integerValue > b[i].integerValue;
	return NO;
}

// GitHub's Markdown without its marks, for a plain text view.
static NSString *PlainNotes(id body) {
	if (![body isKindOfClass:NSString.class]) return nil;
	NSString *text = [body stringByReplacingOccurrencesOfString:@"\r" withString:@""];
	for (NSArray<NSString *> *rule in @[@[@"(?s)```.*?```", @""], @[@"!\\[[^\\]]*\\]\\([^)]*\\)", @""], @[@"\\[([^\\]]*)\\]\\([^)]*\\)", @"$1"], @[@"(?m)^#+ *", @""], @[@"(?m)^[-*] +", @"\u2022 "], @[@"\\*\\*|`", @""], @[@"\n{3,}", @"\n\n"]])
		text = [text stringByReplacingOccurrencesOfString:rule[0] withString:rule[1] options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
	text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	return text.length > 8000 ? [[text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:8000].location] stringByAppendingString:@"\u2026"] : text.length ? text : nil;
}

@implementation ArcModReleaseSource {
	NSString *_repository;
}
+ (NSArray<ArcModReleaseSource *> *)sourcesWithInfo:(NSDictionary *)info {
	NSString *repository = Matching(info[@"ArcModAddonRepository"], @"\\A[A-Za-z0-9-]+/[A-Za-z0-9._-]+\\z");
	NSString *version = Matching(info[@"ArcModAddonVersion"], @"\\Av\\d+\\.\\d+\\.\\d+\\z");
	BOOL tweaked = repository && version, local = [info[@"ArcModLocalTweaks"] isEqual:@YES];

	ArcModReleaseSource *base = [self new];
	base->_name = @"ArcMod";
	base->_version = Matching(info[@"ArcModVersion"], @".");
	base->_repository = @"CryogenicPlanet/arc";
	base->_installerName = @"arcmod-install";
	base->_localTweaks = local;
	base->_way = tweaked && !local ? ArcModUpdateWaits : ArcModUpdateInstalls;
	if (!tweaked) return @[base];

	ArcModReleaseSource *tweaks = [self new];
	tweaks->_name = @"Arc Mod Mod";
	tweaks->_version = version;
	tweaks->_repository = repository;
	tweaks->_installerName = @"arcmod-addon-install";
	tweaks->_localTweaks = local;
	tweaks->_way = local ? ArcModUpdateOnPage : ArcModUpdateInstalls;
	return @[tweaks, base];
}
- (NSURL *)releasesAPI { return [NSURL URLWithString:[NSString stringWithFormat:@"https://api.github.com/repos/%@/releases?per_page=50", _repository]]; }
- (NSURL *)latestPage { return [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/releases/latest", _repository]]; }
- (NSString *)action {
	if (!_available) return [NSString stringWithFormat:@"Check for %@ Updates\u2026", _name];
	return [NSString stringWithFormat:_way == ArcModUpdateInstalls ? @"Update %@ to %@\u2026" : @"%@ %@ Is Out\u2026", _name, _available];
}
- (BOOL)readReleases:(id)releases {
	if (![releases isKindOfClass:NSArray.class]) return NO;
	NSArray<NSNumber *> *newest = Parts(_version, NO);
	NSString *available, *notes;
	NSURL *page;
	for (NSDictionary *release in releases) {
		if (![release isKindOfClass:NSDictionary.class] || [release[@"draft"] isEqual:@YES] || [release[@"prerelease"] isEqual:@YES]) continue;
		NSArray<NSNumber *> *parts = Parts(release[@"tag_name"], YES);
		if (!parts || !Newer(parts, newest)) continue;
		newest = parts;
		available = release[@"tag_name"];
		notes = PlainNotes(release[@"body"]);
		page = Matching(release[@"html_url"], @"\\Ahttps://github\\.com/") ? [NSURL URLWithString:release[@"html_url"]] : nil;
	}
	self.available = available;
	self.availablePage = page;
	self.notes = notes;
	return YES;
}
@end
