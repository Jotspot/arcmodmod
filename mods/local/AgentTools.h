#import <Foundation/Foundation.h>

/// Agent browser tools: an MCP server (tools/agent-mcp.ts) with which coding agents open their own background browsers.
/// Turning it on adds it to the agents on this Mac, as `claude mcp add` and the like do; turning it off takes it out again.
BOOL ArcModAgentToolsAvailable(void);
BOOL ArcModAgentToolsOn(void);
/// Runs the agents' own commands, so it takes a moment. `done` comes on the main thread.
void ArcModSetAgentToolsOn(BOOL on, void (^done)(void));
/// What the switch does, or what happened when it was last used.
NSString *ArcModAgentToolsDetail(void);
