#import <Foundation/Foundation.h>
#import <fcntl.h>

/// One line to stderr, and to arcmod.log, because nobody sees the output of an app opened from the Dock. Never pass what the user searched, read or wrote.
static inline void ArcModLogLine(NSString *part, NSString *text) {
	NSString *line = [NSString stringWithFormat:@"%@ [ArcMod] %@: %@\n", NSDate.date, part, text];
	fputs(line.UTF8String, stderr);
	if (!NSBundle.mainBundle.bundleIdentifier) return; // a test
	int file = open([NSTemporaryDirectory() stringByAppendingPathComponent:@"arcmod.log"].fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
	if (file < 0) return;
	NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
	(void)!write(file, data.bytes, data.length); // one write, so lines from several threads don't mix
	close(file);
}
