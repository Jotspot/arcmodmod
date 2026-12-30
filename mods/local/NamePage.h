#import <AppKit/AppKit.h>

/// The welcome's "what's your name" page, in place of the form on Arc's sign-up screen: it covers that screen's left side, so its picture
/// and wavy edge stay. `done` gets the name, never an empty one. Nothing is sent anywhere and there's no account.
@interface ArcModNamePage : NSView
- (instancetype)initWithName:(NSString *)name done:(void (^)(NSString *name))done;
/// Arc's form underneath takes the keyboard when it appears; this takes it back.
- (void)keepFocus;
/// What's in the field now, for when the page goes without its button.
@property (nonatomic, readonly) NSString *typedName;
@end
