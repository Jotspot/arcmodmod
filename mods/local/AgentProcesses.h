#import <Foundation/Foundation.h>

/// What the agents' web view (Agents.m) may do on the Mac: run Claude Code or Antigravity, keep files in a folder of its own,
/// and serve the agent its tools. Everything is called and answers on the main thread.
@interface ArcModAgentProcesses : NSObject
/// `event` hears `process` {id, line} or {id, code, stderr}, and `relay` {token, connection, line}.
- (instancetype)initWithFolder:(NSString *)folder event:(void (^)(NSString *name, NSDictionary *data))event;
@property (nonatomic, readonly) NSString *folder;
/// Whether a CLI is running.
@property (nonatomic, readonly) BOOL busy;
/// NO when it isn't one of its commands. Otherwise `reply` is called once, with a value or with what went wrong.
- (BOOL)run:(NSString *)name data:(NSDictionary *)data reply:(void (^)(id value, NSString *error))reply;
/// Ends every CLI and connection, at once.
- (void)stop;
@end
