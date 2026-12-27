#import <AppKit/AppKit.h>

/// What the stage needs of Arc's picture for sharing. Arc's draws itself only when it's first used, which takes two seconds: make this away from the main thread.
@interface ArcModCardArt : NSObject
+ (instancetype)artFromImage:(CGImageRef)image; // nil if it isn't laid out as Arc's
+ (instancetype)artFromFile:(NSString *)file; // one that `png` was written to
@property (nonatomic, readonly) NSData *png;
@end

/// Sharing the member card: it lifts off the page, its colors spread behind it, and it can be tilted, copied, dragged out and sent. Over `page`, until it's put back.
@interface ArcModCardStage : NSView
/// `card` is where the live card is in `page`.
+ (instancetype)showOver:(NSView *)page art:(ArcModCardArt *)art card:(NSRect)card save:(void (^)(void))save closed:(void (^)(void))closed;
/// Puts the card back.
- (void)close;
@property (nonatomic, strong) NSPasteboard *board; // the clipboard; a test has its own
@end
