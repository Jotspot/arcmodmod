#import <Foundation/Foundation.h>
#import <objc/runtime.h>

/// Puts an object in a field of one of Arc's own objects, and lets go of the one that was there.
/// Not object_setIvar, nor its "WithStrongDefault": in Arc's Swift classes both write the pointer without holding on to the object. Arc lets go of it all
/// the same when its own object goes, so it was freed too early, and Arc crashed then or later (Dec 26, FolderIconView's strokeColor).
static inline void ArcModSetField(id object, NSString *name, id value) {
	Ivar ivar = object ? class_getInstanceVariable(object_getClass(object), name.UTF8String) : NULL;
	if (ivar) *(__strong id *)(void *)((uint8_t *)(__bridge void *)object + ivar_getOffset(ivar)) = value;
}
