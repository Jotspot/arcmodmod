#import <AppKit/AppKit.h>

/// Low data mode, for slow or metered connections. Each page is held to it through the engine's own DevTools, as in BrowseForMe.m.
typedef NS_ENUM(NSInteger, ArcModDataLevel) {
	ArcModDataNormal,
	ArcModDataLow,   // ads, trackers and web fonts stay out, sites are asked for lighter pages, and videos don't start by themselves in new tabs
	ArcModDataUltra, // and no pictures, video or sound
};

/// Called once, from ArcModInit.
void ArcModInstallLowData(void);
BOOL ArcModLowDataAvailable(void);
ArcModDataLevel ArcModCurrentDataLevel(void);
/// Whether what ArcMod downloads by itself, such as updates and previews, should wait.
BOOL ArcModSavesData(void);
void ArcModSetDataLevel(ArcModDataLevel level);
/// The levels, and "Load Everything" for the site in front. For the menu bar and for the bars on the address bar.
NSMenu *ArcModLowDataMenu(void);
/// Calls `changed` on the main thread after the level changes.
void ArcModWatchDataLevel(void (^changed)(void));
