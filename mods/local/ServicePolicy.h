#import <Foundation/Foundation.h>
#include <stdbool.h>

bool ArcModShouldBlockHost(const char *host);
void ArcModInstallServicePolicy(void);
/// Lets an NSURLProtocol answer requests from every session made after this, and from the shared one.
void ArcModAnswerRequests(Class protocol);
