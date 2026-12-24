#import <Foundation/Foundation.h>

/// The switch in Settings → Max. Arc reads its own flag for this at launch, so turning it on takes a restart.
BOOL ArcModBrowseForMeOn(void);
void ArcModSetBrowseForMeOn(BOOL on);
/// Answers for Browse for Me's tabs: the page, and what's written in it. Call at launch.
void ArcModInstallBrowseForMe(void);
