#import <AppKit/AppKit.h>

// Where "share" and "gift" buttons lead: Arc Mod Mod's page.
extern NSString *const ArcModShareAddress;
/// Arc's own "Share Arc with a friend" sheet, over a browser window. Without one, the Mac's share menu at `view`.
// The sheet's link and words are changed in tools/documents-bridge.ts and ArcModGiftCode (LocalLibrary.swift).
void ArcModShareArcModMod(NSView *view);
