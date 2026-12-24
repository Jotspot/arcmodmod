#import "ReleaseSource.h"

static NSString *const kUpstream = @"CryogenicPlanet/arc";

static NSString *Matching(id value, NSString *pattern) {
	return [value isKindOfClass:NSString.class] && [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound ? value : nil;
}

@implementation ArcModReleaseSource {
	NSString *_repository;
}
+ (instancetype)sourceWithInfo:(NSDictionary *)info {
	ArcModReleaseSource *source = [self new];
	NSString *base = Matching(info[@"ArcModVersion"], @".");
	NSString *repository = Matching(info[@"ArcModAddonRepository"], @"\\A[A-Za-z0-9-]+/[A-Za-z0-9._-]+\\z");
	NSString *version = Matching(info[@"ArcModAddonVersion"], @"\\Av\\d+\\.\\d+\\.\\d+\\z");
	source->_addon = repository && version;
	source->_localTweaks = !source->_addon && [info[@"ArcModLocalTweaks"] isEqual:@YES];
	source->_repository = source->_addon ? repository : kUpstream;
	source->_version = source->_addon ? version : base;
	source->_shownVersion = source->_addon && base ? [NSString stringWithFormat:@"%@ (on ArcMod %@)", version, base] : source->_version;
	return source;
}
- (NSURL *)releasesAPI { return [NSURL URLWithString:[NSString stringWithFormat:@"https://api.github.com/repos/%@/releases?per_page=50", _repository]]; }
- (NSURL *)latestPage { return [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/releases/latest", _repository]]; }
- (NSString *)installerName { return _addon ? @"arcmod-addon-install" : @"arcmod-install"; }
@end
