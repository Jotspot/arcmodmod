#import <Foundation/Foundation.h>

/// A Codex or Antigravity process that is started before there is a question, because starting takes them longer than answering.
/// Each answers one question and is then gone, so nothing from one page can reach the next question.
@interface ArcModWarmAgent : NSObject
/// The one kept ready, or a new one. Then the next one is started, if `keepReady:` asked for that.
+ (instancetype)takeAgent:(NSString *)agent tool:(NSString *)tool;
/// Keeps one process of this agent ready; nil for none.
+ (void)keepReady:(NSString *)agent tool:(NSString *)tool;
/// The text of the answer, or nil. `messages`: more than one only for Antigravity, and the last one's answer counts. `schema` is
/// JSON text, for Codex. `onText` gets the answer piece by piece. `late` says that it took longer than `seconds`.
- (NSString *)ask:(NSArray<NSString *> *)messages schema:(NSString *)schema seconds:(NSTimeInterval)seconds late:(BOOL *)late onText:(void (^)(NSString *text))onText;
/// Can come from any thread.
- (void)stop;
@end
