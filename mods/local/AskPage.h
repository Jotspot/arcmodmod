#import <Foundation/Foundation.h>

/// Ask on Page: tells text that isn't on screen from text that is, before the page is read.
void ArcModInstallAskPage(void);
/// The answer with quotes Arc can find on the page. One that runs over several paragraphs keeps its longest part; one that isn't there is left out.
NSString *ArcModCheckedAnswer(NSString *answer, NSString *page);
