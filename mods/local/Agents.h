#import <AppKit/AppKit.h>

/// Agents (from the user's own Zen Agents): ⌘J asks Claude Code or Antigravity about the page in front, ⌘J again opens the chat beside it,
/// and a task has it work in tabs of its own. Off until it's turned on in Settings → Max. The chat itself is agents/, in one web view.
extern NSString *const ArcModAgentsKey;
/// NO when the engine's page tools aren't those it needs, or macOS is older than 14.5.
BOOL ArcModAgentsAvailable(void);
BOOL ArcModAgentsOn(void);
void ArcModSetAgentsOn(BOOL on);
/// Opens the chat, or closes it.
void ArcModToggleAgentChat(void);
void ArcModOpenAgentSettings(void);
void ArcModInstallAgents(void);
