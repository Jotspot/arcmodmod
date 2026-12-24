#import <Foundation/Foundation.h>

// Netflix and Spotify in Safari's engine, inside the tab (SafariStreaming.m).
extern NSString *const ArcModChromiumStreamingKey, *const ArcModSafariStreamingSitesKey;
NSArray<NSString *> *ArcModSafariStreamingSites(void);
// Saves the sites in the text and returns the entries that aren't sites.
NSArray<NSString *> *ArcModSetSafariStreamingSites(NSString *text);
NSString *ArcModStreamingSiteFrom(NSString *text);
void ArcModResetSafariStreamingSites(void);
void ArcModInstallSafariStreaming(void);
BOOL ArcModSafariStreamingAvailable(void);
BOOL ArcModSafariStreamingOn(void);
void ArcModSetSafariStreamingOn(BOOL on);

// Swapping the site in front between the two engines (the ArcMod and View menus).
@class NSWindow;
typedef NS_ENUM(NSInteger, ArcModEngineChoice) { ArcModEngineNone, ArcModEngineChromium, ArcModEngineWebKit };
/// The engine that shows the page in front in a window. None without a web page there, or with the swap turned off in Settings.
ArcModEngineChoice ArcModEngineInFront(NSWindow *window);
/// Opens that page in the other engine, here and in the site's other tabs, and remembers it for the site.
void ArcModSwapEngine(NSWindow *window);
