#import "GiftArc.h"

NSString *const ArcModShareAddress = @"https://github.com/Jotspot/arcmodmod";

void ArcModShareArcModMod(NSView *view, NSRect rect) {
	if (view.window) [[[NSSharingServicePicker alloc] initWithItems:@[[NSURL URLWithString:ArcModShareAddress]]] showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxY];
}
