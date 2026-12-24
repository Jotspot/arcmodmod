#import <Foundation/Foundation.h>

/// What Google Calendar's hover preview lacks: each event's own color, and events without a title.

/// Remembers the color of each calendar that Google's calendar page names.
void ArcModReadCalendarColors(NSString *html);
/// Google's list of events ({"items": [...]}), noting each one's color. Returns a list in which every event has a title, or nil if this one will do.
NSString *ArcModCompletedEvents(NSString *json);
/// The color for an event, as strong as Arc's own for it, or nil when none is known. Always 0xRRGGBB in sRGB inside.
@class NSColor;
NSColor *ArcModCalendarTint(NSString *event, NSColor *arc);
