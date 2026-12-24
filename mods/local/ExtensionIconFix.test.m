#import "ExtensionIconFix.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static NSImage *MakeTestImage(CGFloat ptSize, CGFloat scale, NSRect filledPtRect) {
	NSInteger pxSize = (NSInteger)llround(ptSize * scale);
	NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
		initWithBitmapDataPlanes:NULL
					  pixelsWide:pxSize
					  pixelsHigh:pxSize
				   bitsPerSample:8
				 samplesPerPixel:4
						hasAlpha:YES
						isPlanar:NO
				  colorSpaceName:NSCalibratedRGBColorSpace
					 bytesPerRow:0
					bitsPerPixel:0];
	rep.size = NSMakeSize(ptSize, ptSize);

	[NSGraphicsContext saveGraphicsState];
	NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
	[NSGraphicsContext setCurrentContext:ctx];
	[[NSColor clearColor] setFill];
	NSRectFill(NSMakeRect(0, 0, ptSize, ptSize));
	[[NSColor systemBlueColor] setFill];
	NSRectFill(filledPtRect);
	[NSGraphicsContext restoreGraphicsState];

	NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(ptSize, ptSize)];
	[img addRepresentation:rep];
	return img;
}

int main(void) {
	@autoreleasepool {
		// 1. Padded 32x32@2x icon with 16x16 centered content -> cropped to ~18x18@2x
		NSImage *padded = MakeTestImage(32.0, 2.0, NSMakeRect(8.0, 8.0, 16.0, 16.0));
		NSImage *fixed = ArcModNormalizeExtensionIcon(padded);
		assert(fixed != nil);
		assert(fixed != padded);
		assert(fabs(fixed.size.width - 18.0) < 0.5);
		assert(fabs(fixed.size.height - 18.0) < 0.5);
		NSImageRep *rep = fixed.representations.firstObject;
		assert(rep != nil);
		assert(rep.pixelsWide == 36);
		assert(rep.pixelsHigh == 36);

		// 2. Full-bleed 32x32@2x icon -> left untouched
		NSImage *fullBleed = MakeTestImage(32.0, 2.0, NSMakeRect(1.0, 1.0, 30.0, 30.0));
		assert(ArcModNormalizeExtensionIcon(fullBleed) == fullBleed);

		// 3. Already-sized 16x16@2x icon -> left untouched
		NSImage *small = MakeTestImage(16.0, 2.0, NSMakeRect(0.0, 0.0, 16.0, 16.0));
		assert(ArcModNormalizeExtensionIcon(small) == small);

		// 4. Nil safety
		assert(ArcModNormalizeExtensionIcon(nil) == nil);

		printf("ExtensionIconFix tests passed!\n");
	}
	return 0;
}
