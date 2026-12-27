#import <AppKit/AppKit.h>

/// A button at the end of the address in Arc's sidebar, like Arc's own there: what low data mode held back, and the reader. It has an icon, words in the address's own type, or both.
/// Notes make way for Arc's buttons, which come when the pointer is over the address, and hide when a long address leaves no room.
@interface ArcModAddressNote : NSView
@property (nonatomic, copy) void (^pressed)(NSView *note);
@property (nonatomic, copy) NSString *symbol; // of SF Symbols
@property (nonatomic, copy) NSString *text;
@property (nonatomic) BOOL yellow; // a yellow that can be read on the space's theme (ArcModYellowOn)
@property (nonatomic, readonly) NSColor *color; // of its icon and words
@property (nonatomic, readonly) BOOL hovered;
@end

/// The window's note of that name, made if needed. nil when the window has no sidebar with an address.
ArcModAddressNote *ArcModAddressNoteIn(NSWindow *window, NSString *name);
void ArcModRemoveAddressNote(NSWindow *window, NSString *name);
/// Puts the window's notes in place, after a change in one.
void ArcModFitAddressNotes(NSWindow *window);
/// The address itself, or nil.
NSView *ArcModAddressIn(NSWindow *window);
/// Yellow on this color: bright where that stands out, darker on light and yellow themes.
NSColor *ArcModYellowOn(NSColor *behind);
/// The color of the theme of the space in front, about as it looks behind the address, from what Arc saved of it. nil if that can't be read.
NSColor *ArcModThemeColor(NSData *windows, NSData *sidebar, BOOL dark, BOOL *lightWords);
