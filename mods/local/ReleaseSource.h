#import <Foundation/Foundation.h>

/// Where this copy's updates come from, and which version of what it has. An add-on build is upstream's ArcMod with these
/// tweaks on top, released from a GitHub repository of its own. Its Info.plist then has two versions:
///   ArcModVersion       the ArcMod it's built on (upstream's release)
///   ArcModAddonVersion  the tweaks' own release, with ArcModAddonRepository ("owner/name")
/// Updates of an add-on build are compared by the second and never come from upstream, whose app would replace the tweaks.
@interface ArcModReleaseSource : NSObject
+ (instancetype)sourceWithInfo:(NSDictionary *)info;
@property (nonatomic, readonly) BOOL addon;
/// Built here with tools/update-dylib.ts: an upstream update takes the tweaks out until it's run again.
@property (nonatomic, readonly) BOOL localTweaks;
/// What releases are compared with. nil if the build has no version.
@property (nonatomic, readonly) NSString *version;
/// For the user: "v1.0.0 (on ArcMod v0.2.5)", or just ArcMod's.
@property (nonatomic, readonly) NSString *shownVersion;
@property (nonatomic, readonly) NSURL *releasesAPI, *latestPage;
/// The installer in the app's Resources, without ".sh". An add-on has its own, as upstream's installs upstream's app.
@property (nonatomic, readonly) NSString *installerName;
@end
