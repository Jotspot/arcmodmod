#import <Foundation/Foundation.h>

/// Ask on Page: tells text that isn't on screen from text that is, before the page is read.
void ArcModInstallAskPage(void);
/// The answer with quotes Arc can find on the page. One that runs over several paragraphs keeps its longest part; one that isn't there is left out.
NSString *ArcModCheckedAnswer(NSString *answer, NSString *page);
/// Whether there's anything to read in what Arc sent of the page, apart from what isn't on screen.
BOOL ArcModPageWasRead(NSString *page);
/// What's said when there isn't, and when the page doesn't have the answer.
extern NSString *const ArcModPageUnread, *const ArcModNotOnPage;
