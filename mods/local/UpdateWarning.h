#import <AppKit/AppKit.h>

// Upstream's ArcMod by itself takes Arc Mod Mod out. Before that happens, five alerts, each more urgent than the last, and only the fifth's
// Update goes ahead. Return and the first button always keep Arc Mod Mod. `show` runs an alert: tests bring their own.
BOOL ArcModGoesWithoutTweaks(NSString *version, NSModalResponse (^show)(NSAlert *alert));
extern NSString *const ArcModGoodbye; // to be typed into the fifth
