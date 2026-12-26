#import <AppKit/AppKit.h>

/// The agent's face, drawn: two eyes in a circle, or a raised hand. Poses are those of agents/window/face.mjs. The motion follows Yab's (Apache 2.0).
@interface ArcModAgentFace : NSView
/// On a small light or dark plate, for a corner of a favorite.
- (instancetype)initWithPlate:(BOOL)plate;
@property (nonatomic, copy) NSString *pose;
@property (nonatomic) NSColor *ink;
@end

/// What the user did in a task's folder: "chat", "stop", "back", "done", "loose", "show" or "close" (these two with a page).
typedef void (^ArcModAgentAct)(NSString *task, NSString *action, NSNumber *page);

/// Shows tasks in the sidebar of a browser window: the face at the end of Arc's own tabs and at the corner of favorites, and a folder in Arc's
/// list, where the task's tabs are, with those it opened. Call it again whenever something may have moved; no tasks takes everything away.
///
/// A task: id, name, pose, note, works, faces, folder, tabs. A tab: page, own, pose, title, front, icon (NSImage), item (its id in the sidebar).
void ArcModShowAgentTasks(NSArray<NSDictionary *> *tasks, NSWindow *window, ArcModAgentAct act);
