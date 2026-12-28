#import <Foundation/Foundation.h>

extern NSString *const ArcModTidyTabsKey, *const ArcModTidyTitlesKey, *const ArcModTidyDownloadsKey, *const ArcModPreviewsKey, *const ArcModAskOnPageKey, *const ArcModInstantLinksKey, *const ArcModBrowseForMeKey;
/// Off until the user turns it on: grouping sends tab titles and sites to the CLI's provider.
BOOL ArcModTidyTabsOn(void);
void ArcModSetTidyTabsOn(BOOL on);
/// The same for shortening a tab's title when it's pinned.
BOOL ArcModTidyTitlesOn(void);
void ArcModSetTidyTitlesOn(BOOL on);
/// NO when this engine's URL loader isn't the one the hook expects.
BOOL ArcModTidyTabsAvailable(void);
/// The coding agents that can answer, first choice first. The names are their commands.
extern NSString *const ArcModAgentClaude, *const ArcModAgentCodex, *const ArcModAgentAntigravity;
NSArray<NSString *> *ArcModAgentOrder(void);
/// Posted on the main thread when the order or a switch changes. Its object is @YES when another agent is first now.
extern NSNotificationName const ArcModAgentsRankedNotification;
void ArcModMoveAgent(NSString *agent, NSInteger by);
BOOL ArcModAgentOn(NSString *agent);
void ArcModSetAgentOn(NSString *agent, BOOL on);
BOOL ArcModAgentInstalled(NSString *agent);
NSString *ArcModAgentName(NSString *agent);
/// Where a command is, and the environment to run it in: apps opened from the Dock get a minimal PATH.
NSString *ArcModFindTool(NSString *name);
NSDictionary<NSString *, NSString *> *ArcModToolEnvironment(void);
/// Whether Arc's Max settings are on screen; while they are, Arc's switches set ArcMod's.
extern BOOL (*ArcModMaxPaneShowing)(void);
/// Called with the searches Arc is about to open the first result of, for Instant Links, and the pages' own addresses where known. Any thread.
extern void (*ArcModInstantLinksMade)(NSArray<NSString *> *searches, NSDictionary<NSString *, NSString *> *addresses);
/// Titles and addresses of web pages for a search, from an agent's own web search, each with an empty third part. For Browse for Me. Waits for it.
NSArray<NSArray<NSString *> *> *ArcModAgentSearch(NSString *search);
/// Writes Browse for Me's page from the text of web pages, as JSON whose pieces go to `piece` as they're written. Gives `begun` a way to stop it. Waits for
/// it, and says whether it was finished. Both blocks are called on this thread.
BOOL ArcModWriteReport(NSString *search, NSString *pages, void (^piece)(NSString *json), void (^begun)(void (^cancel)(void)));
/// The same for a question about such pages, from new ones. `earlier` is what was asked so far and its reports' JSON, as {"question", "answer"}.
BOOL ArcModWriteFollowUp(NSArray<NSDictionary<NSString *, NSString *> *> *earlier, NSString *question, NSString *pages, void (^piece)(NSString *json), void (^begun)(void (^cancel)(void)));
/// What to search the web for to answer that question; the question itself when no agent says in time. Waits for it.
NSString *ArcModFollowUpSearch(NSArray<NSDictionary<NSString *, NSString *> *> *earlier, NSString *question, void (^begun)(void (^cancel)(void)));
/// Answers what Arc Max's features ask from a local agent instead of The Browser Company's server.
void ArcModInstallTidyTabs(void);
/// Set by ArcMod.m: whether 5-Second Previews should wait, as they download the page under the pointer. The user's own switch stays as it is.
extern BOOL (*ArcModPreviewsWait)(void);
void ArcModPreviewsWaitChanged(void);
