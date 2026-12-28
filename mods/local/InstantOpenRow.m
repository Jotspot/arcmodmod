#import "InstantOpenRow.h"
#import "Log.h"
#import <AppKit/AppKit.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <stdbool.h>

NSString *const ArcModInstantOpenRowKey = @"ArcModInstantOpenRow";
static BOOL gAvailable;

BOOL ArcModInstantOpenRowOn(void) {
	id saved = [NSUserDefaults.standardUserDefaults objectForKey:ArcModInstantOpenRowKey];
	return saved ? [saved boolValue] : YES;
}
void ArcModSetInstantOpenRowOn(BOOL on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:ArcModInstantOpenRowKey]; }
BOOL ArcModInstantOpenRowAvailable(void) { return gAvailable; }

// The fingerprinted bridge calls this before Arc creates its candidate array, not while laying out a row.
__attribute__((visibility("default"), used)) bool ArcModShouldShowInstantOpenRow(void) {
	@autoreleasepool { return !gAvailable || ArcModInstantOpenRowOn(); }
}

static const void *TextAt(uint64_t address, size_t length) {
	const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(0);
	if (!header || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64) return NULL;
	const uint8_t *command = (const uint8_t *)(header + 1), *end = command + header->sizeofcmds;
	for (uint32_t i = 0; i < header->ncmds && command + sizeof(struct load_command) <= end; i++) {
		const struct load_command *load = (const struct load_command *)command;
		if (load->cmdsize < sizeof *load || load->cmdsize > (size_t)(end - command)) return NULL;
		if (load->cmd == LC_SEGMENT_64 && load->cmdsize >= sizeof(struct segment_command_64)) {
			const struct segment_command_64 *segment = (const struct segment_command_64 *)command;
			if (!strncmp(segment->segname, "__TEXT", sizeof segment->segname) && address >= segment->vmaddr &&
				address - segment->vmaddr <= segment->filesize && length <= segment->filesize - (address - segment->vmaddr))
				return (const void *)(address + _dyld_get_image_vmaddr_slide(0));
		}
		command += load->cmdsize;
	}
	return NULL;
}

void ArcModInstallInstantOpenRow(void) {
	// tools/patch-local-mode.ts, Arc 1.168.0. Check the whole bridge, including its symbol and both continuations.
	static const uint32_t site[] = {0x1458e03c, 0xa9412269, 0xf9013269, 0xf9013668, 0x52800408};
	static const struct { uint32_t words[10]; char symbol[40]; } bridge = {
		{0x3700005a, 0x17a72049, 0x92800020, 0x100000e1, 0x97d168e5, 0xb4000060, 0xd63f0000, 0x36000040, 0x17a71fbd, 0x17a72041},
		"ArcModShouldShowInstantOpenRow"
	};
	Class view = NSClassFromString(@"CommandBar.SuggestionInstantLinksView");
	const void *atSite = TextAt(0x102b1b190, sizeof site), *atBridge = TextAt(0x104153280, sizeof bridge);
	gAvailable = [view isSubclassOfClass:NSView.class] && class_getInstanceMethod(view, @selector(initWithFrame:)) &&
		atSite && atBridge && !memcmp(atSite, site, sizeof site) && !memcmp(atBridge, &bridge, sizeof bridge);
	if (!gAvailable) ArcModLogLine(@"instant open row", @"the candidate bridge or view isn't the expected one; the row keeps Arc's behavior");
}
