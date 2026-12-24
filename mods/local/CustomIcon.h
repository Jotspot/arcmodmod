#import <AppKit/AppKit.h>

// The user's own pictures as ArcMod's app icon (CustomIcon.m). ArcMod.m shows the chosen one instead of Arc's.
/// The chosen picture, or nil for Arc's own icon.
NSImage *ArcModCustomIcon(void);
/// The chosen picture's name (nil for Arc's), which is also what's written down about the icon on the app's bundle.
NSString *ArcModCustomIconName(void);
void ArcModChooseCustomIcon(NSString *name); // nil: Arc's
NSArray<NSString *> *ArcModCustomIconNames(void); // oldest first
NSImage *ArcModCustomIconNamed(NSString *name);
/// Keeps a copy of a picture, shaped like an icon, and returns its name. Nil if it can't be read or saved.
NSString *ArcModAddCustomIcon(NSURL *file);
void ArcModRemoveCustomIcon(NSString *name);
/// The row of icons in Settings: Arc's, the user's own and a button to add one. `changed` runs after a different one is chosen.
NSView *ArcModIconStrip(NSImage *arcs, void (^changed)(void));
/// Any picture as an icon: a photo gets macOS's rounded square, and one with clear corners is used as it is.
NSBitmapImageRep *ArcModIconFromPicture(NSImage *picture);
