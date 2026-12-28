#import <Foundation/Foundation.h>

/// Arc's own "Update Complete!" card in the sidebar, after an update of this copy. Arc shows it when its updater left a setting before it
/// restarted Arc; ours never does, so this sets it when the version isn't the one that ran last. "See What's New" opens our releases on
/// GitHub (tools/update-card-patch.ts). Called from ArcModInit, before Arc reads the setting.
void ArcModInstallUpdateCard(void);

/// Arc's own "An update is ready!" banner in the sidebar, for an update that waits until ArcMod is quit. `restart` is what its click runs. NO if this Arc
/// can't show it. Arc's updater is only told that its update is ready, as Sparkle would tell it; it downloads and installs nothing.
BOOL ArcModShowUpdateReady(NSString *version, dispatch_block_t restart);

/// The setting with the Arc Mod Mod version that ran last. Missing before its first launch.
extern NSString *const ArcModSeenVersionKey;
/// Whether `version` is newer than `seen`. Without a `seen`, it's an update only for a copy that has run before.
BOOL ArcModWasUpdated(NSString *seen, NSString *version, BOOL ranBefore);
/// The setting, for `defaults` and the app's `info`.
void ArcModSettleUpdateCard(NSUserDefaults *defaults, NSDictionary *info);
