#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// Browse for Me, Notes and low data mode each pause some of a tab's requests, and the engine keeps only the last list of patterns it was given for one.
// So each asks for all of them.
static inline NSArray<NSDictionary *> *ArcModAllPatterns(id tools) {
	return [objc_getAssociatedObject(tools, @selector(arcmodRequestPatterns)) ?: @[] arrayByAddingObjectsFromArray:objc_getAssociatedObject(tools, @selector(arcmodHeldPatterns)) ?: @[]];
}
/// Adds an address, such as "https://example.com/*".
static inline NSArray<NSDictionary *> *ArcModRequestPatterns(id tools, NSString *address) {
	const void *key = @selector(arcmodRequestPatterns);
	NSArray<NSDictionary *> *patterns = objc_getAssociatedObject(tools, key) ?: @[];
	NSDictionary *mine = @{@"urlPattern": address, @"requestStage": @"Request"};
	if (![patterns containsObject:mine]) patterns = [patterns arrayByAddingObject:mine];
	objc_setAssociatedObject(tools, key, patterns, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return ArcModAllPatterns(tools);
}
/// Replaces what low data mode pauses.
static inline NSArray<NSDictionary *> *ArcModSetHeldPatterns(id tools, NSArray<NSDictionary *> *patterns) {
	objc_setAssociatedObject(tools, @selector(arcmodHeldPatterns), patterns, OBJC_ASSOCIATION_COPY_NONATOMIC);
	return ArcModAllPatterns(tools);
}
