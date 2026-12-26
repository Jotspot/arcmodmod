#import <Foundation/Foundation.h>

/// How an update to something in this copy gets here.
typedef NS_ENUM(NSInteger, ArcModUpdateWay) {
	ArcModUpdateInstalls, // the installer in the app does it
	ArcModUpdateOnPage,   // the user gets it from the release page
	ArcModUpdateWaits,    // it comes with an update of Arc Mod Mod
};

/// Something this copy is made of that has releases of its own, and what the last check found.
/// With our tweaks in it, a copy is two things: Arc Mod Mod (ArcModAddonVersion, ArcModAddonRepository) and the ArcMod it's
/// built on (ArcModVersion). Both are checked, but a shared copy never installs upstream's app, which would replace the tweaks.
@interface ArcModReleaseSource : NSObject
/// Arc Mod Mod first, if it's in there.
+ (NSArray<ArcModReleaseSource *> *)sourcesWithInfo:(NSDictionary *)info;
@property (nonatomic, readonly) NSString *name;
/// nil if the build has none.
@property (nonatomic, readonly) NSString *version;
@property (nonatomic, readonly) ArcModUpdateWay way;
/// Built on this Mac with tools/update-dylib.ts: upstream's update takes the tweaks out until it's run again.
@property (nonatomic, readonly) BOOL localTweaks;
@property (nonatomic, readonly) NSURL *releasesAPI, *latestPage;
/// The installer in the app's Resources, without ".sh". A shared copy has its own, as upstream's installs upstream's app.
@property (nonatomic, readonly) NSString *installerName;

/// The newer release, or nil.
@property (nonatomic, copy) NSString *available;
@property (nonatomic, copy) NSURL *availablePage;
/// What its release page says is new, as plain text.
@property (nonatomic, copy) NSString *notes;
/// For a menu item or button: "Update ArcMod to v0.2.6…", "ArcMod v0.2.6 Is Out…" or "Check for ArcMod Updates…".
@property (nonatomic, readonly) NSString *action;
/// Takes the newest release out of GitHub's list. NO if that isn't a list.
- (BOOL)readReleases:(id)releases;
@end
