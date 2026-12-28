#import <AppKit/AppKit.h>

/// Makes Shift over a link open its 5-Second Preview every time, not only when the timing and the page suit Arc.
void ArcModInstallHoverShift(void);
/// One of Google's links that only it can read (www.google.com/goto?url=…), and the page it leads to, or nil. `found` is called once, on the main thread when it had to ask.
BOOL ArcModIsGoogleGoto(NSURL *url);
void ArcModFollowGoto(NSURL *url, NSURLSessionConfiguration *configuration, void (^found)(NSURL *page));
