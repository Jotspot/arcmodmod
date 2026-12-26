#import <Foundation/Foundation.h>

/// Picture in picture for the video you're watching when you go to another window or app. It closes again when you come back.
/// Arc does the same itself when you change tabs. On unless turned off.
BOOL ArcModAutoPictureOn(void);
void ArcModSetAutoPictureOn(BOOL on);
void ArcModInstallAutoPicture(void);
