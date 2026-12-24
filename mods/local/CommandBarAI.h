#import <AppKit/AppKit.h>

/// Assistants that ArcMod adds to the Command Bar next to Arc's own ChatGPT: type the name, press Tab, then ask.
extern NSString *const ArcModAssistantClaude, *const ArcModAssistantGemini;
BOOL ArcModAssistantOn(NSString *assistant);
void ArcModSetAssistantOn(NSString *assistant, BOOL on);
void ArcModInstallCommandBarAI(void);
/// The assistant's color: Claude's orange or Google's blue. Its name in the Command Bar and its picture in Settings use it.
NSColor *ArcModAssistantColor(NSString *assistant);
