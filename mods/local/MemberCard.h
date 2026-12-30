#import <AppKit/AppKit.h>
#import "ReleaseSource.h"

/// What the boxes beside the card show.
typedef struct {
	BOOL updatesOn, updatesAllowed, importAllowed;
	__unsafe_unretained NSArray<ArcModReleaseSource *> *sources; // Arc Mod Mod, if it's in there, and ArcMod
	__unsafe_unretained NSDate *checked;
} ArcModMemberRows;

/// Whether this Arc has the member card ArcMod knows how to make.
BOOL ArcModMemberCardAvailable(void);
/// The name on the card.
NSString *ArcModMemberName(void);
/// The name the user chose, or nil, when the card has their Mac account's.
NSString *ArcModChosenName(void);
void ArcModSetMemberName(NSString *name);
/// Posted as soon as the name on the card changes.
extern NSNotificationName const ArcModMemberNameChanged;
/// Before the welcome opens: its card starts as the user's own again.
void ArcModForgetWelcomeCard(void);
/// Arc's old Account page: the member card with its buttons, and boxes beside it. `receiver` gets setAutomaticUpdates:, update:,
/// updateTweaks: and importFromArc:.
NSView *ArcModBuildMemberPane(ArcModMemberRows rows, id receiver);
extern const CGFloat ArcModMemberPaneHeight;
/// Shows `pane` over a Settings window's tabs, with Arc's General settings moved under it, all in one scrolling page. NO if
/// General isn't there. Closing it puts Arc's view back exactly as it was, which must come before Arc changes tabs.
BOOL ArcModOpenMemberPage(NSView *tabs, NSView *pane);
void ArcModCloseMemberPage(void);
NSWindow *ArcModMemberPageWindow(void);
