#import <AppKit/AppKit.h>

/// Arc draws a space's theme as a frame around the page, and leaves a black hole behind it. This moves the hole's right side in by as much
/// as something of ours takes of the window, so the space's own colors are between the two. 0 gives it back.
void ArcModSetThemeRoom(NSWindow *window, CGFloat room);
