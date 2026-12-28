#import <Foundation/Foundation.h>

// The feature flags ArcMod always sets.
NSDictionary<NSString *, NSString *> *ArcModFlagOverrides(void);
// Saves those flags, and only those. Flags given with -transientFeatureFlagOverrides count for this launch only, and
// ArcMod's own win where both set one.
void ArcModApplyFlagOverrides(NSUserDefaults *defaults);

// When a launch that brings no window needs one opened. Arc opens the windows it restores once the engine has connected.
typedef struct {
	BOOL launched;  // the app has finished launching
	BOOL plain;     // macOS says nothing else opens a window: no saved windows, no link or file (NSApplicationLaunchIsDefaultLaunchKey)
	BOOL restored;  // AppKit is done restoring windows; with none, it says so before the launch ends
	BOOL connected; // the engine told Arc it's ready
} ArcModLaunchState;
// YES when it's certain that no window is coming. Every other launch waits for the clock.
BOOL ArcModLaunchNeedsWindowNow(ArcModLaunchState state);

// Whether a launch opens the welcome, and whether there's data already that it must leave as it is.
typedef enum { ArcModWelcomeNone, ArcModWelcomeNew, ArcModWelcomeOverData } ArcModWelcome;
// `noted`: this copy, or upstream's ArcMod before it, already had its offer. `fresh`: there's no data yet. `firstTweaks`: Arc Mod Mod's first launch here.
ArcModWelcome ArcModWelcomeFor(BOOL noted, BOOL fresh, BOOL firstTweaks);
