#import <AppKit/AppKit.h>

// What ArcMod can bring over from other browsers (BrowserImport.m).
@interface ArcModImportSource : NSObject
@property (nonatomic, copy) NSString *identifier, *name;
@property (nonatomic, readonly) NSImage *icon; // the browser's own, if it's installed
@end

/// Yab, Dia, Helium and Zen, those with data on this Mac. Arc is separate, because its import replaces ArcMod's data.
NSArray<ArcModImportSource *> *ArcModOtherBrowsers(void);
BOOL ArcModArcHasData(void);
/// Opens the import window for "arc" or one of the browsers above. It closes ArcMod only after a click in it.
void ArcModOpenImportWindow(NSString *identifier);
/// Arc's own import, for Chrome, Safari, Firefox and others. Says so if Arc doesn't offer it now.
void ArcModOpenArcsImport(void);
