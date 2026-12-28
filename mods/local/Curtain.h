#import <AppKit/AppKit.h>

/// Keeps Arc's browser windows invisible while a launch waits for the welcome, which needs one but should be the first thing
/// anyone sees. They're there as usual, only fully transparent.
void ArcModCurtainClose(void);
/// Call often while waiting: it catches what Arc shows again. NO once the windows are visible, which happens by itself 20 seconds after the first one.
BOOL ArcModCurtainKeep(void);
/// Ends it. A window becomes visible once something has put it away, as the welcome does, or after two seconds.
void ArcModCurtainOpen(BOOL afterWelcome);
