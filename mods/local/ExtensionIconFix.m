#import "ExtensionIconFix.h"
#import <objc/runtime.h>
#include <math.h>
#include <stdlib.h>

// arc-engine requests extension toolbar icons at 32x32 DIPs via
// ExtensionActionViewController::GetIcon(contents, gfx::Size(32, 32)).
// Chromium's IconWithBadgeImageSource centers the 16x16 DIP icon inside that
// 32x32 canvas, leaving 8 DIPs of transparent padding on every side. When Arc's
// native toolbar button scales the 32x32 NSImage into its ~16-20pt slot, the
// visible icon shrinks by ~50%.
//
// This hook inspects oversized (>= 28pt) extension icons and crops excess
// transparent padding into a tight square (preserving Retina scale and any
// badge), while leaving properly sized icons untouched.

typedef NSImage *(*IconIMP)(id, SEL);
static IconIMP gOriginalExtensionIcon = NULL;

static CGImageRef _Nullable BestCGImageForNSImage(NSImage *image, CGFloat *outScale) {
	NSImageRep *bestRep = nil;
	NSInteger bestPixels = 0;
	for (NSImageRep *rep in image.representations) {
		NSInteger px = rep.pixelsWide * rep.pixelsHigh;
		if (px > bestPixels) {
			bestPixels = px;
			bestRep = rep;
		}
	}
	NSSize ptSize = image.size;
	if (ptSize.width <= 0 || ptSize.height <= 0) return NULL;

	NSRect rect = NSMakeRect(0, 0, ptSize.width, ptSize.height);
	CGImageRef cgImage = NULL;
	if (bestRep && bestRep.pixelsWide > 0 && bestRep.pixelsHigh > 0) {
		CGFloat scale = (CGFloat)bestRep.pixelsWide / ptSize.width;
		if (scale < 1.0) scale = 1.0;
		*outScale = scale;
		if ([bestRep isKindOfClass:[NSBitmapImageRep class]]) {
			cgImage = ((NSBitmapImageRep *)bestRep).CGImage;
			if (cgImage) CGImageRetain(cgImage);
		}
	}
	if (!cgImage) {
		cgImage = [image CGImageForProposedRect:&rect context:nil hints:nil];
		if (cgImage) {
			CGImageRetain(cgImage);
			CGFloat scale = (CGFloat)CGImageGetWidth(cgImage) / ptSize.width;
			*outScale = scale >= 1.0 ? scale : 1.0;
		}
	}
	return cgImage;
}

NSImage * _Nullable ArcModNormalizeExtensionIcon(NSImage * _Nullable image) {
	if (!image) return nil;
	NSSize ptSize = image.size;
	if (ptSize.width < 28.0 || ptSize.height < 28.0) return image;

	CGFloat scale = 1.0;
	CGImageRef cgImage = BestCGImageForNSImage(image, &scale);
	if (!cgImage) return image;

	size_t width = CGImageGetWidth(cgImage);
	size_t height = CGImageGetHeight(cgImage);
	if (width < 16 || height < 16) {
		CGImageRelease(cgImage);
		return image;
	}

	size_t bytesPerRow = width * 4;
	uint8_t *pixels = (uint8_t *)calloc(height, bytesPerRow);
	if (!pixels) {
		CGImageRelease(cgImage);
		return image;
	}

	CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
	CGContextRef ctx = CGBitmapContextCreate(
		pixels, width, height, 8, bytesPerRow, colorSpace,
		(CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
	);
	CGColorSpaceRelease(colorSpace);
	if (!ctx) {
		free(pixels);
		CGImageRelease(cgImage);
		return image;
	}

	CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), cgImage);
	CGContextRelease(ctx);

	size_t minX = width, minY = height, maxX = 0, maxY = 0;
	bool found = false;
	for (size_t y = 0; y < height; ++y) {
		const uint8_t *row = pixels + y * bytesPerRow;
		for (size_t x = 0; x < width; ++x) {
			if (row[x * 4 + 3] > 8) {
				if (x < minX) minX = x;
				if (y < minY) minY = y;
				if (x > maxX) maxX = x;
				if (y > maxY) maxY = y;
				found = true;
			}
		}
	}
	free(pixels);

	if (!found) {
		CGImageRelease(cgImage);
		return image;
	}

	size_t contentW = maxX - minX + 1;
	size_t contentH = maxY - minY + 1;
	// Only crop when there is substantial transparent padding (content <= 75% of canvas).
	if (contentW * 4 > width * 3 && contentH * 4 > height * 3) {
		CGImageRelease(cgImage);
		return image;
	}

	// Build a square crop centered on the non-transparent content with 1pt breathing room.
	size_t pad = (size_t)llround(scale);
	size_t side = (contentW > contentH ? contentW : contentH) + pad * 2;
	size_t maxSide = width < height ? width : height;
	if (side > maxSide) side = maxSide;

	CGFloat centerX = (CGFloat)(minX + maxX + 1) * 0.5;
	CGFloat centerY = (CGFloat)(minY + maxY + 1) * 0.5;
	CGFloat cropX = floor(centerX - (CGFloat)side * 0.5);
	CGFloat cropY = floor(centerY - (CGFloat)side * 0.5);
	if (cropX < 0) cropX = 0;
	if (cropY < 0) cropY = 0;
	if (cropX + (CGFloat)side > (CGFloat)width) cropX = (CGFloat)width - (CGFloat)side;
	if (cropY + (CGFloat)side > (CGFloat)height) cropY = (CGFloat)height - (CGFloat)side;

	CGRect cropRect = CGRectMake(cropX, cropY, (CGFloat)side, (CGFloat)side);
	CGImageRef cropped = CGImageCreateWithImageInRect(cgImage, cropRect);
	CGImageRelease(cgImage);
	if (!cropped) return image;

	NSSize newPtSize = NSMakeSize((CGFloat)side / scale, (CGFloat)side / scale);
	NSImage *result = [[NSImage alloc] initWithCGImage:cropped size:newPtSize];
	CGImageRelease(cropped);
	return result ?: image;
}

static NSImage *ArcModExtensionToolbarActionIcon(id self, SEL _cmd) {
	NSImage *original = gOriginalExtensionIcon ? gOriginalExtensionIcon(self, _cmd) : nil;
	return ArcModNormalizeExtensionIcon(original);
}

void ArcModInstallExtensionIconFix(void) {
	Class cls = objc_getClass("ArcExtensionToolbarAction");
	if (!cls) return;
	Method m = class_getInstanceMethod(cls, @selector(icon));
	if (!m) return;
	const char *enc = method_getTypeEncoding(m);
	if (!enc || strcmp(enc, "@16@0:8") != 0) return;
	gOriginalExtensionIcon = (IconIMP)method_setImplementation(m, (IMP)ArcModExtensionToolbarActionIcon);
}

#ifdef ARCMOD_EXTENSION_ICON_FIX_STANDALONE
__attribute__((constructor)) static void ArcModStandaloneInit(void) {
	ArcModInstallExtensionIconFix();
}
#endif
