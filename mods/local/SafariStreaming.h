#import "StreamingLayers.h"

// Netflix and Spotify in Safari's engine, inside the tab (SafariStreaming.m).
extern NSString *const ArcModChromiumStreamingKey;
// A host like disneyplus.com from what someone typed or pasted, or nil.
NSString *ArcModStreamingSiteFrom(NSString *text);
void ArcModInstallSafariStreaming(void);
BOOL ArcModSafariStreamingAvailable(void);
BOOL ArcModSafariStreamingOn(void);
void ArcModSetSafariStreamingOn(BOOL on);
@class NSWindow;
BOOL ArcModPlaysInSafarisEngine(NSWindow *window); // whether one of its pages is shown by Safari's engine now

// Swapping the site in front between the two engines (the ArcMod and View menus).
typedef NS_ENUM(NSInteger, ArcModEngineChoice) { ArcModEngineNone, ArcModEngineChromium, ArcModEngineWebKit };
/// The engine that shows the page in front in a window. None without a web page there, or with the swap turned off in Settings.
ArcModEngineChoice ArcModEngineInFront(NSWindow *window);
/// The tab in front in a window (the engine's ArcWebContents), or nil.
id ArcModPageInFront(NSWindow *window);
/// The WebKit view on top of a tab, or nil.
@class WKWebView;
WKWebView *ArcModWebKitPage(id contents);
/// Opens that page in the other engine, here and in the site's other tabs, and remembers it for the site.
void ArcModSwapEngine(NSWindow *window);

// FairPlay in the tab itself, by the engine. The setting starts the engine with ArcFairPlay, so it counts from the next launch.
extern NSString *const ArcModFairPlayKey;
BOOL ArcModFairPlayAvailable(void);
BOOL ArcModFairPlayOn(void);
void ArcModSettleFairPlay(void); // before the first ArcModFairPlayOn() of a launch

// Which way each service plays.
ArcModStreamingLayers *ArcModLayers(void);
// The services that may play with FairPlay in this launch.
NSArray<NSString *> *ArcModFairPlayServices(void);
// ArcModLayerNone: automatic.
void ArcModPickLayer(ArcModLayer layer, NSString *service);
// Forgets what ArcMod learned and what someone picked.
void ArcModResetStreaming(void);
// Someone's answer to a question was saved as their choice.
extern NSNotificationName const ArcModStreamingAnswerSavedNotification;
// Names for Settings and questions alike.
NSString *ArcModServiceTitle(NSString *service);
NSString *ArcModLayerTitle(ArcModLayer layer);

// ArcModPreview (tools/build-mod.ts --preview): next to the everyday ArcMod, with real logins but its own data.
BOOL ArcModIsPreviewBuild(void);
