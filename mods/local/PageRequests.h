#import <Foundation/Foundation.h>
#import <objc/runtime.h>

/// Browse for Me and Notes both answer for a site in a tab, and the engine keeps only the last list of addresses it was given for one. So each asks for all of them.
static inline NSArray<NSDictionary *> *ArcModRequestPatterns(id tools, NSString *address) {
	const void *key = @selector(arcmodRequestPatterns);
	NSArray<NSDictionary *> *patterns = objc_getAssociatedObject(tools, key) ?: @[];
	NSDictionary *mine = @{@"urlPattern": address, @"requestStage": @"Request"};
	if (![patterns containsObject:mine]) patterns = [patterns arrayByAddingObject:mine];
	objc_setAssociatedObject(tools, key, patterns, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return patterns;
}
