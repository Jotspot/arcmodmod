// ArcMod's required in-process local-mode module. Account/session data stays unchanged.
// It disables service preferences, filters native service requests, permits local browser
// commands, adds the requested sidebar marker, badges the app icon and retains one Little Arc window.

#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <Security/SecBase.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <sys/xattr.h>
#import <libproc.h>
#import <pwd.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../local/Log.h"
#import "../local/AutoPicture.h"
#import "../local/ClipImage.h"
#import "../local/UpdateCard.h"
#import "../local/UpdateWarning.h"
#import "../local/LowData.h"
#import "../local/Reader.h"
#import "../local/AddressRoutes.h"
#import "../local/Agents.h"
#import "../local/CommandLinks.h"
#import "../local/Launch.h"
#import "../local/ServicePolicy.h"
#import "../local/ShortcutPolicy.h"
#import "../local/TidyTabs.h"
#import "../local/ExtensionIconFix.h"
#import "../local/CommandBarAI.h"
#import "../local/InstantLinks.h"
#import "../local/InstantOpenRow.h"
#import "../local/Boosts.h"
#import "../local/GiftArc.h"
#import "../local/Notes.h"
#import "../local/BrowseForMe.h"
#import "../local/LiveCalendar.h"
#import "../local/AskPage.h"
#import "../local/HoverPages.h"
#import "../local/HoverShift.h"
#import "../local/MaxPane.h"
#import "../local/MemberCard.h"
#import "../local/SiteMenuScroll.h"
#import "../local/ArcSidebar.h"
#import "../local/BrowserActions.h"
#import "../local/SafariStreaming.h"
#import "../local/BrowserImport.h"
#import "../local/CustomIcon.h"
#import "../local/Onboarding.h"
#import "../local/Curtain.h"
#import "../local/ReleaseSource.h"

static NSString *ArcModLogPath(void) {
	NSString *session = [NSBundle.mainBundle objectForInfoDictionaryKey:@"ArcModAgentSession"];
	NSString *name = session.length ? [NSString stringWithFormat:@"arcmod-agent-%@.log", session] : @"arcmod.log";
	return [NSTemporaryDirectory() stringByAppendingPathComponent:name];
}

static NSString *ArcModAgentSession(void) {
	id session = [NSBundle.mainBundle objectForInfoDictionaryKey:@"ArcModAgentSession"];
	return [session isKindOfClass:NSString.class] ? session : nil;
}

static void ArcModLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void ArcModLog(NSString *format, ...) {
	va_list args;
	va_start(args, format);
	NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	NSString *line = [NSString stringWithFormat:@"%@ [ArcMod pid %d] %@\n", [NSDate date], getpid(), msg];
	fputs(line.UTF8String, stderr);
	NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:ArcModLogPath()];
	if (!fh) {
		[[NSFileManager defaultManager] createFileAtPath:ArcModLogPath() contents:nil attributes:nil];
		fh = [NSFileHandle fileHandleForWritingAtPath:ArcModLogPath()];
	}
	[fh seekToEndOfFile];
	[fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
	[fh closeFile];
}

#pragma mark - Local menu validation

typedef BOOL (*ValidateMenuIMP)(id, SEL, NSMenuItem *);
static NSMutableDictionary<NSString *, NSValue *> *gOriginalMenuValidators;
typedef BOOL (*SendActionIMP)(id, SEL, SEL, id, id);
static SendActionIMP gOriginalSendAction;
static BOOL gShortcutDiagnostics;
static BOOL ArcModSendAction(id self, SEL command, SEL action, id target, id sender) {
	if (ArcModAgentSession().length && action == NSSelectorFromString(@"newLittleBrowserWindow:")) {
		// Keep explicit menu/shortcut requests on the same scriptable window kind
		// as external links. Native target resolution chooses the new-window owner.
		action = NSSelectorFromString(@"newWindow:");
		target = nil;
	}
	if (gShortcutDiagnostics) {
		id receiver = [NSApp targetForAction:action to:target from:sender];
		ArcModLog(@"shortcut action %@ -> %@", NSStringFromSelector(action), NSStringFromClass([receiver class]));
	}
	return gOriginalSendAction(self, command, action, target, sender);
}

static BOOL ArcModLocalMenuAction(NSMenuItem *item) {
	SEL action = item.action;
	if (!action) return NO;
	// Arc's Dock menu (applicationDockMenu:) has its own two names for a new window.
	// copyAction: is Edit > Copy. Browser windows and Settings answer it themselves; in any other window (Developer Tools
	// in its own window, a question with a text field) it's the app's, and refusing it also kills Command-C there.
	static const char *const names[] = {"newWindow:", "newIncognitoWindow:", "createNewWindow", "createNewIncognitoWindow", "newWindowForTab:",
		"newLittleBrowserWindow:", "blankWindow:", "showPreferences:", "toggleOpenOmnibox:", "closeCurrentItem:", "closeWindow:", "copyAction:"};
	static SEL localActions[sizeof(names) / sizeof(names[0])];
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		for (NSUInteger i = 0; i < sizeof(names) / sizeof(names[0]); i++) localActions[i] = sel_registerName(names[i]);
	});
	for (NSUInteger i = 0; i < sizeof(localActions) / sizeof(localActions[0]); i++) if (action == localActions[i]) return YES;
	return NO;
}

// Arc decides these only for a signed-in user. Returns NO for any other item.
static BOOL ArcModValidateAccountFreeItem(NSMenuItem *item, BOOL *enabled) {
	if (item.action == NSSelectorFromString(@"setAsDefaultBrowser:")) {
		NSURL *handler = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"https://example.com"]];
		BOOL isDefault = [[NSBundle bundleWithURL:handler].bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier];
		item.state = isDefault ? NSControlStateValueOn : NSControlStateValueOff;
		*enabled = !isDefault;
		return YES;
	}
	if (item.action == NSSelectorFromString(@"showAllLittleArcWindows") || item.action == NSSelectorFromString(@"closeAllLittleArcWindows")) {
		*enabled = NO;
		for (NSWindow *window in NSApp.windows)
			if ((window.isVisible || window.isMiniaturized) && [NSStringFromClass(window.class) isEqualToString:@"Arc.LittleBrowserWindow"]) *enabled = YES;
		return YES;
	}
	return NO;
}

static BOOL ArcModValidateMenuItem(id self, SEL command, NSMenuItem *item) {
	for (Class cls = [self class]; cls; cls = class_getSuperclass(cls)) {
		NSString *name = NSStringFromClass(cls);
		NSValue *original = gOriginalMenuValidators[name];
		if (original) {
			BOOL nativeResult = ((ValidateMenuIMP)original.pointerValue)(self, command, item);
			// The fingerprinted native bridge now permits only local actions before
			// this controller's full state validation. Never override its result.
			if ([name isEqualToString:@"Arc.MainWindowController"]) return nativeResult;
			BOOL enabled = NO;
			if ([name isEqualToString:@"Arc.AppDelegate"] && ArcModValidateAccountFreeItem(item, &enabled)) return enabled;
			return nativeResult || ArcModLocalMenuAction(item);
		}
	}
	return NO;
}

static void ArcModInstallHooks(void) {
	gShortcutDiagnostics = [NSProcessInfo.processInfo.arguments containsObject:@"--arcmod-shortcut-diagnostics"];
	if (gShortcutDiagnostics || ArcModAgentSession().length) {
		Class appClass = NSClassFromString(@"Arc.BrowserApp");
		Method action = appClass ? class_getInstanceMethod(appClass, @selector(sendAction:to:from:)) : NULL;
		if (action) {
			gOriginalSendAction = (SendActionIMP)method_getImplementation(action);
			if (!class_addMethod(appClass, @selector(sendAction:to:from:), (IMP)ArcModSendAction, method_getTypeEncoding(action)))
				method_setImplementation(action, (IMP)ArcModSendAction);
		}
	}
	gOriginalMenuValidators = [NSMutableDictionary new];
	for (NSString *name in @[@"Arc.AppDelegate", @"Arc.MainWindowController", @"Arc.BrowserWindow", @"Arc.LittleBrowserWindow"]) {
		Class owner = NSClassFromString(name);
		Method validator = owner ? class_getInstanceMethod(owner, @selector(validateMenuItem:)) : NULL;
		if (!validator) continue;
		IMP original = method_getImplementation(validator);
		gOriginalMenuValidators[name] = [NSValue valueWithPointer:(const void *)original];
		// Add an override if the method is inherited, rather than mutating a superclass.
		if (!class_addMethod(owner, @selector(validateMenuItem:), (IMP)ArcModValidateMenuItem, method_getTypeEncoding(validator)))
			method_setImplementation(validator, (IMP)ArcModValidateMenuItem);
		ArcModLog(@"local browser command validation installed on %@", name);
	}
}

#pragma mark - Preferences (ArcMod menu)

static NSString *const ArcModHideSidebarMarkerKey = @"ArcModHideSidebarMarker";
static NSString *const ArcModHideIconBadgeKey = @"ArcModHideIconBadge";
static NSString *const ArcModAppNameKey = @"ArcModAppName";
static NSString *const ArcModLittleArcPerLinkKey = @"ArcModLittleArcPerLink";
static NSString *const ArcModAgentToolsKey = @"ArcModAgentToolsEnabled";
static NSString *const ArcModCommandKey = @"ArcModCommand";
static NSString *const ArcModShellFoldersKey = @"ArcModShellFolders"; // where the shell looks for commands, when last asked
static NSString *const ArcModAppleScriptJavaScriptKey = @"ArcModAppleScriptJavaScript";

// Off unless someone turns it on in Settings: it looked out of place in a fresh install. Agent tools find an agent
// build's windows by its marker, so agent builds always show it.
static BOOL ArcModSidebarMarkerShown(void) {
	id hidden = [NSUserDefaults.standardUserDefaults objectForKey:ArcModHideSidebarMarkerKey];
	return ArcModAgentSession().length || (hidden != nil && ![hidden boolValue]);
}

// Off by default too.
static BOOL ArcModIconBadgeShown(void) {
	id hidden = [NSUserDefaults.standardUserDefaults objectForKey:ArcModHideIconBadgeKey];
	return hidden != nil && ![hidden boolValue];
}

static NSString *const ArcModHideMenuKey = @"ArcModHideMenu";
static BOOL ArcModMenuShown(void) {
	return ![NSUserDefaults.standardUserDefaults boolForKey:ArcModHideMenuKey];
}

static NSString *const ArcModDeveloperMenuKey = @"ArcModDeveloperMenu"; // read at launch
static NSString *const ArcModAutomaticUpdateCheckKey = @"ArcModCheckForUpdates";
static NSString *const ArcModLastUpdateCheckKey = @"ArcModLastUpdateCheck";
static NSString *const ArcModInstallUpdatesKey = @"ArcModInstallUpdates"; // off until the user turns it on

// The normal ArcMod checks for releases; agent, test and preview builds come from the same checkout and don't. Their
// update would replace the normal one.
static BOOL ArcModChecksForUpdates(void) {
	return !ArcModAgentSession().length && ![NSBundle.mainBundle.bundleIdentifier hasSuffix:@".validation"] && !ArcModIsPreviewBuild();
}

static BOOL ArcModAutomaticUpdateChecks(void) {
	id value = [NSUserDefaults.standardUserDefaults objectForKey:ArcModAutomaticUpdateCheckKey];
	return ArcModChecksForUpdates() && (!value || [value boolValue]);
}

static void ArcModInstallWindowBadges(void);
static void ArcModRemoveWindowBadges(void);
static void ArcModUpdate(ArcModReleaseSource *source);
static void ArcModInstallUpdate(ArcModReleaseSource *source);
static void ArcModCheckForUpdates(ArcModReleaseSource *asked);
static void ArcModImportFromArc(void);
static void ArcModImportOfferDone(void);

// What this copy is made of: Arc Mod Mod, if it has our tweaks, and ArcMod. Main thread only.
static NSArray<ArcModReleaseSource *> *ArcModUpdateSources(void) {
	static NSArray<ArcModReleaseSource *> *sources;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ sources = [ArcModReleaseSource sourcesWithInfo:NSBundle.mainBundle.infoDictionary]; });
	return sources;
}
static ArcModReleaseSource *ArcModBaseSource(void) { return ArcModUpdateSources().lastObject; }
static ArcModReleaseSource *ArcModTweaksSource(void) { return ArcModUpdateSources().count > 1 ? ArcModUpdateSources().firstObject : nil; }
// Only a shared copy: one built on this Mac would lose the user's own changes, and upstream's installer can't wait for ArcMod to quit.
static BOOL ArcModCanInstallByItself(void) {
	ArcModReleaseSource *source = ArcModTweaksSource();
	return ArcModAutomaticUpdateChecks() && source && source.way == ArcModUpdateInstalls && [NSBundle.mainBundle pathForResource:source.installerName ofType:@"sh"];
}
static BOOL ArcModInstallsByItself(void) {
	return ArcModCanInstallByItself() && [NSUserDefaults.standardUserDefaults boolForKey:ArcModInstallUpdatesKey];
}
static void ArcModInstallInBackground(void);
static void ArcModRefreshAppIcon(BOOL rewriteBundle);

// The everyday ArcMod (not a test or agent build): it alone can be renamed (tools/build-mod.ts re-applies the
// name to that build) and holds the agent tools setting that tools/agent-session.ts reads.
static BOOL ArcModIsEverydayBuild(void) {
	return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.Browser.mod"];
}

// The builds that may hold real sessions.
static BOOL ArcModUsesKeychain(void) {
	return ArcModIsEverydayBuild() || ArcModIsPreviewBuild();
}

// The name the menu bar, Dock and Finder show is the localized CFBundleName. Arc names its data folder after
// the unlocalized one, so renaming never moves ArcMod's data. tools/build-mod.ts writes the same files.
// Returns NO if a file couldn't be written.
static BOOL ArcModApplyAppName(void) {
	if (!ArcModIsEverydayBuild()) return YES;
	NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:ArcModAppNameKey];
	NSString *resources = NSBundle.mainBundle.resourcePath;
	NSFileManager *files = NSFileManager.defaultManager;
	NSMutableSet<NSString *> *folders = [NSMutableSet setWithObject:@"en.lproj"];
	for (NSString *item in [files contentsOfDirectoryAtPath:resources error:NULL])
		if ([item hasSuffix:@".lproj"]) [folders addObject:item];
	NSDictionary *wanted = name.length ? @{@"CFBundleName": name, @"CFBundleDisplayName": name} : nil;
	BOOL changed = NO, failed = NO;
	for (NSString *folder in folders) {
		NSString *path = [[resources stringByAppendingPathComponent:folder] stringByAppendingPathComponent:@"InfoPlist.strings"];
		NSDictionary *current = [NSDictionary dictionaryWithContentsOfFile:path];
		if (wanted && ![current isEqualToDictionary:wanted]) {
			[files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
			BOOL written = [wanted writeToFile:path atomically:YES];
			changed = changed || written;
			failed = failed || !written;
		} else if (!wanted && current) {
			BOOL removed = [files removeItemAtPath:path error:NULL];
			changed = changed || removed;
			failed = failed || !removed;
		}
	}
	if (changed) {
		LSRegisterURL((__bridge CFURLRef)NSBundle.mainBundle.bundleURL, true);
		ArcModLog(@"app name: %@ from the next launch", name.length ? name : @"ArcMod");
	}
	if (failed) ArcModLog(@"app name: couldn't write every InfoPlist.strings in %@", resources);
	return !failed;
}

// macOS reads those files when an app opens, so a new name, or one whose files an update left out, would only be seen the next time. This tells it the name now,
// as Chromium does for its own programs.
static void ArcModShowAppName(void) {
	if (!ArcModIsEverydayBuild()) return;
	NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:ArcModAppNameKey];
	if (!name.length) name = @"ArcMod";
	if ([NSRunningApplication.currentApplication.localizedName isEqualToString:name]) return;
	CFTypeRef (*current)(void) = (CFTypeRef (*)(void))dlsym(RTLD_DEFAULT, "_LSGetCurrentApplicationASN");
	OSStatus (*set)(int, CFTypeRef, CFStringRef, CFTypeRef, CFDictionaryRef *) = (OSStatus (*)(int, CFTypeRef, CFStringRef, CFTypeRef, CFDictionaryRef *))dlsym(RTLD_DEFAULT, "_LSSetApplicationInformationItem");
	const CFStringRef *key = (const CFStringRef *)dlsym(RTLD_DEFAULT, "_kLSDisplayNameKey");
	CFTypeRef app = current && set && key ? current() : NULL;
	OSStatus status = app ? set(-2, app, *key, (__bridge CFStringRef)name, NULL) : -1;
	if (status) ArcModLog(@"app name: shown from the next launch (%d)", (int)status);
}

// One Little Arc (the default): a link replaces the page in Little Arc. Off: Arc's own behavior, a Little Arc for each
// link. Agent builds have their own windows and never close an agent's page, so they keep Arc's too.
static BOOL ArcModOneLittleArc(void) {
	id saved = [NSUserDefaults.standardUserDefaults objectForKey:ArcModLittleArcPerLinkKey]; // off until it's turned on, as in Arc
	return saved && ![saved boolValue];
}

// Called from Arc's patched code (tools/little-arc-bridge.ts), on the main thread, for each open Little Arc when a link
// or New Little Arc needs one: 0 = not this window, 1 = this window, 2 = decide as Arc does.
//
// Links and files opened together must not replace each other: Arc handles them one after another, so a Little Arc that
// opened since the first of them is left alone. A link belongs with the one before it if it comes within a second.
__attribute__((visibility("default"), used)) long ArcModLittleArcForRequest(const void *sessionType, const uint8_t *windowEntryPoint,
	const void *entryPointType, const void *requestEntryPoint);
__attribute__((visibility("default"), used)) long ArcModLittleArcReplaces(void);
__attribute__((visibility("default"), used)) void ArcModLittleArcCloses(int64_t *effects, uint8_t *elements, size_t stride, const uint64_t *windowID);
__attribute__((visibility("default"), used)) NSRect ArcModLittleArcFrame(NSWindow *window, NSRect frame);
static BOOL gLittleArcReplaces, gLittleArcCloses;
static CFAbsoluteTime gLittleArcAsked; // when the Little Arc that said yes was opened
static CFAbsoluteTime gLastLittleArcLink, gFirstLittleArcLink;
static NSMutableSet<NSNumber *> *gReplacedLittleArcs; // when each was opened
static NSMapTable<NSNumber *, NSWindow *> *gLittleArcWindows; // by when it was opened, once known
// For the Little Arcs that the last links open: when Arc last asked, and whose place the first of them takes. Of links
// that come together Arc asks about each before it places any.
static CFAbsoluteTime gLittleArcPlacing;
static NSWindow *__weak gLittleArcReplaced;
static NSRect gLittleArcReplacedFrame;
static NSMapTable<NSWindow *, NSValue *> *gLittleArcPlaces; // where each goes, for one that isn't there yet
static BOOL ArcModLittleArcHasSomethingToLose(NSWindow *window);

// Which case of LittleBrowserEntryPoint this is, or -1 if Swift can't be asked.
static int ArcModLittleArcEntryPoint(const void *entryPoint, const void *type) {
	static unsigned (*enumCase)(const void *, const void *);
	static dispatch_once_t once;
	dispatch_once(&once, ^{ enumCase = (unsigned (*)(const void *, const void *))dlsym(RTLD_DEFAULT, "swift_getEnumCaseMultiPayload"); });
	return enumCase ? (int)enumCase(entryPoint, type) : -1;
}

long ArcModLittleArcForRequest(const void *sessionType, const uint8_t *windowEntryPoint, const void *entryPointType, const void *requestEntryPoint) {
	gLittleArcReplaces = NO;
	int entryPoint = ArcModLittleArcEntryPoint(requestEntryPoint, entryPointType);
	if (entryPoint > 2) gLittleArcPlacing = 0;
	if (entryPoint < 0 || ArcModAgentSession().length || !ArcModOneLittleArc()) return 2;
	// LittleBrowserEntryPoint: 0-2 carry a link (from a page, another app, a floating window); 3-6 are New Little Arc
	// (menu, menu bar, shortcut, sidebar), 7 a site's popup, 8 a dragged tab. Only a link takes a place, and only from a
	// link: a Little Arc that someone opened to type in is left to them.
	if (entryPoint > 2) return 2;
	CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
	gLittleArcPlacing = now;
	// Arc asks each window in turn, so these are of the same link.
	if (now - gLastLittleArcLink > 1) gFirstLittleArcLink = now - 1;
	gLastLittleArcLink = now;
	int openedBy = ArcModLittleArcEntryPoint(windowEntryPoint, entryPointType);
	if (openedBy < 0 || openedBy > 2) return 0;
	// A link on the page in Little Arc must not close the page it's on.
	if (entryPoint == 0 && [NSStringFromClass(NSApp.keyWindow.class) isEqualToString:@"Arc.LittleBrowserWindow"]) return 0;
	// LittleBrowserSession's field offsets are in its type's metadata: entryPoint at 0x14, startTime (a Date) at 0x1c.
	const uint8_t *session = windowEntryPoint - *(const int32_t *)((const uint8_t *)sessionType + 0x14);
	CFAbsoluteTime opened = *(const double *)(session + *(const int32_t *)((const uint8_t *)sessionType + 0x1c));
	// One that a link already took the place of: still closing, or kept because the person chose to stay on its page.
	if (opened >= gFirstLittleArcLink || [gReplacedLittleArcs containsObject:@(opened)]) return 0;
	// Its window isn't known before the first yes, so ArcModLittleArcCloses looks again. After that, a page that has
	// something to lose doesn't stand in the way of another Little Arc whose place can be taken.
	NSWindow *window = [gLittleArcWindows objectForKey:@(opened)];
	if (window && ArcModLittleArcHasSomethingToLose(window)) return 0;
	gLittleArcAsked = opened;
	return gLittleArcReplaces = YES;
}

// Asked right after a window said yes: 1 = open a Little Arc for the link and close this one, 0 = add the link to it.
long ArcModLittleArcReplaces(void) {
	gLittleArcCloses = gLittleArcReplaces;
	gLittleArcReplaces = NO;
	return gLittleArcCloses;
}

// The Little Arc with this ID, a Swift String that is also the NSWindow's identifier. Only the layout of a string of
// Swift's own is read here; Arc's IDs are that.
static NSWindow *ArcModLittleArcWindow(const uint64_t *windowID) {
	uint64_t length = windowID[0] & 0xffffffffffff, object = windowID[1];
	if (object >> 60 & 7 || length == 0 || length > 200) return nil;
	const void *text = (const uint8_t *)(object & 0x0fffffffffffffff) + 32;
	NSString *identifier = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
	for (NSWindow *window in NSApp.windows)
		if ([NSStringFromClass(window.class) isEqualToString:@"Arc.LittleBrowserWindow"] && [window.identifier isEqualToString:identifier]) return window;
	return nil;
}

// Whether closing this window can lose something: text typed on a page, a call, a shared screen, a running download. Only
// the engine knows (notes/local-mode.md says what the method returns). Without an answer, yes. It can't see into
// Safari's engine, which plays over some pages, so such a page stays. So does a window with a question open on it.
static BOOL ArcModLittleArcHasSomethingToLose(NSWindow *window) {
	if (window.attachedSheet || ArcModPlaysInSafarisEngine(window)) return YES;
	Class contents = NSClassFromString(@"ArcWebContents");
	SEL reasons = NSSelectorFromString(@"arcmodReasonsToKeepPagesInWindow:");
	if (!window || ![contents respondsToSelector:reasons]) return YES;
	NSNumber *found = ((NSNumber *(*)(id, SEL, NSWindow *))objc_msgSend)(contents, reasons, window);
	return ![found isKindOfClass:NSNumber.class] || found.unsignedLongValue != 0;
}

// While a Little Arc opens, its window covers the screen. Then this is where it will go.
static NSRect ArcModLittleArcPlace(NSWindow *window) {
	NSValue *place = NSEqualRects(window.frame, window.screen.frame) ? [gLittleArcPlaces objectForKey:window] : nil;
	return place ? place.rectValue : window.frame;
}

static NSScreen *ArcModScreenOf(NSRect frame) {
	for (NSScreen *screen in NSScreen.screens) if (NSPointInRect(NSMakePoint(NSMidX(frame), NSMidY(frame)), screen.frame)) return screen;
	return nil;
}

// Arc is about to do two things: close the old Little Arc, and open the new one. If the old one's page could lose
// something, only the second stays. `effects` is Arc's own new array of the two; Arc destroys both elements afterwards,
// so the first goes to the end, past the count.
void ArcModLittleArcCloses(int64_t *effects, uint8_t *elements, size_t stride, const uint64_t *windowID) {
	if (!gLittleArcCloses) return; // Arc's own, for a link in another profile
	gLittleArcCloses = NO;
	NSWindow *window = ArcModLittleArcWindow(windowID);
	NSNumber *opened = @(gLittleArcAsked);
	if (window) [gLittleArcWindows = gLittleArcWindows ?: [NSMapTable strongToWeakObjectsMapTable] setObject:window forKey:opened];
	if (ArcModLittleArcHasSomethingToLose(window) && effects[2] == 2) {
		NSMutableData *first = [NSMutableData dataWithBytes:elements length:stride];
		memcpy(elements, elements + stride, stride);
		memcpy(elements + stride, first.bytes, stride);
		effects[2] = 1;
		return;
	}
	[gReplacedLittleArcs = gReplacedLittleArcs ?: [NSMutableSet set] addObject:opened];
	if (window.styleMask & NSWindowStyleMaskFullScreen) return;
	gLittleArcReplaced = window;
	gLittleArcReplacedFrame = window ? ArcModLittleArcPlace(window) : NSZeroRect;
}

// Where a new Little Arc goes. `frame` is Arc's answer: around the pointer, or 30 points right and down from another one.
// A link that takes a page's place gets that window's place, unless its page is still there and asking to stay. Links
// that come together need help: Arc gives each window its place later, so when it asks for the next one, the one before
// is still as big as the screen, and they would end up on top of each other. All of it stays on the screen Arc chose,
// because the window already covers that one.
NSRect ArcModLittleArcFrame(NSWindow *window, NSRect frame) {
	if (!gLittleArcPlaces) gLittleArcPlaces = [NSMapTable weakToStrongObjectsMapTable];
	// Only for a link, and only right after Arc asked for its window: pop-ups and New Little Arc go where Arc puts them.
	BOOL forLink = CFAbsoluteTimeGetCurrent() - gLittleArcPlacing < 3 && !ArcModAgentSession().length && ArcModOneLittleArc();
	NSWindow *replaced = gLittleArcReplaced;
	NSRect place = gLittleArcReplacedFrame;
	gLittleArcReplaced = nil;
	gLittleArcReplacedFrame = NSZeroRect;
	NSScreen *screen = ArcModScreenOf(frame);
	NSMutableArray<NSValue *> *places = [NSMutableArray array];
	for (NSWindow *one in forLink ? NSApp.windows : @[]) {
		if (one == window || !one.isVisible || ![NSStringFromClass(one.class) isEqualToString:@"Arc.LittleBrowserWindow"]) continue;
		NSRect there = ArcModLittleArcPlace(one);
		if (screen && [ArcModScreenOf(there) isEqual:screen]) [places addObject:[NSValue valueWithRect:there]];
	}
	if (forLink && screen && !NSIsEmptyRect(place) && [ArcModScreenOf(place) isEqual:screen] && !(replaced.isVisible && replaced.attachedSheet)) frame = place;
	else if (places.count) {
		NSRect next = places.lastObject.rectValue, area = NSInsetRect(screen.visibleFrame, 20, 20); // the margin Arc keeps
		for (NSUInteger tries = 0; tries < 40; tries++) {
			next = NSOffsetRect(next, 30, -30);
			if (NSMaxX(next) > NSMaxX(area)) next.origin.x = NSMinX(area);
			if (NSMinY(next) < NSMinY(area)) next.origin.y = NSMaxY(area) - next.size.height;
			BOOL taken = NO;
			for (NSValue *one in places) if (fabs(NSMinX(one.rectValue) - NSMinX(next)) < 15 && fabs(NSMaxY(one.rectValue) - NSMaxY(next)) < 15) taken = YES;
			if (!taken) break;
		}
		frame = next;
	}
	[gLittleArcPlaces setObject:[NSValue valueWithRect:frame] forKey:window];
	return frame;
}

// The arcmod command as a link in a folder of commands (mods/local/CommandLinks.m). Off until someone turns it on: it adds to
// their Terminal and to their agents' skills, which only their own click may do.
static BOOL ArcModCommandOn(void) { return [NSUserDefaults.standardUserDefaults boolForKey:ArcModCommandKey]; }
static NSString *ArcModCommandProgram(void) { return [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Helpers/arcmod"]; }
// The program needs macOS 14; ArcMod itself runs on 13.
static BOOL ArcModCommandRuns(void) { if (@available(macOS 14, *)) return YES; return NO; }
// Only the everyday ArcMod links its command and skill. A test build does the same in a folder that the test gives it.
static NSString *ArcModLinksHome(void) {
	if (ArcModIsEverydayBuild()) return NSHomeDirectory();
	if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.Browser.mod.validation"]) return nil;
	NSString *home = [NSUserDefaults.standardUserDefaults stringForKey:@"ArcModTestLinksHome"];
	return home.isAbsolutePath && ![home.stringByStandardizingPath isEqualToString:NSHomeDirectory()] ? home : nil;
}
// Why this ArcMod puts no links anywhere, for Settings, or nil. Only one that stays where it is does: not on the disk
// image, in the Trash, or in the place of macOS's choosing that a download can run from.
static NSString *ArcModWhyNoLinks(void) {
	NSString *path = NSBundle.mainBundle.bundlePath;
	NSNumber *readOnly = nil;
	[NSBundle.mainBundle.bundleURL getResourceValue:&readOnly forKey:NSURLVolumeIsReadOnlyKey error:NULL];
	if (!ArcModCommandRuns()) return @"Needs macOS 14.";
	if (!ArcModLinksHome()) return @"Only the everyday ArcMod puts this in place.";
	BOOL stays = !readOnly.boolValue && ![path hasPrefix:@"/Volumes/"] && ![path containsString:@"/AppTranslocation/"] && ![path containsString:@"/.Trash/"];
	return stays ? nil : @"Move ArcMod to Applications first.";
}

// The coding agents that get the skill, if they're on this Mac: one of the folders in `signs` says so. The skill goes to `place`, and `before`
// is where people had put it. Codex shows its model only a skill's name and place, so the place says "direct browser use".
// Other agents read that folder too.
static NSArray<NSDictionary<NSString *, id> *> *ArcModSkillAgents(void) {
	return @[@{@"key": @"ArcModSkillClaude", @"name": @"Claude Code", @"signs": @[@".claude"], @"place": @".claude/skills/arcmod"},
		@{@"key": @"ArcModSkillCodex", @"name": @"Codex", @"signs": @[@".codex", @".agents"], @"place": @".agents/skills/direct-browser-use", @"before": @".codex/skills/arcmod", @"others": @"pi, Gemini CLI, Copilot"}];
}
static NSArray<NSString *> *ArcModSkillSigns(NSDictionary<NSString *, id> *agent, NSString *home) { return [home stringsByAppendingPaths:agent[@"signs"]]; }
static BOOL ArcModSkillOn(NSString *key) {
	id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
	return !value || [value boolValue];
}

static void ArcModRefreshSettingsPane(void);
// For the settings pane, on the main thread.
static ArcModCommandLinks gCommandLinks;
static BOOL gCommandFailed;
static NSDictionary<NSString *, NSNumber *> *gSkills = nil;

static dispatch_queue_t ArcModLinksQueue(void) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("arcmod.command", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL); });
	return queue;
}
// On that queue: the command as it was last found, and what's then done with the skill. Without the command, the skill
// would name one that doesn't exist. `switchedOff` is the key of a switch that was just turned off. What was off before
// is left alone: the person can have put something of their own there since. A link that they made by hand only goes with
// the skill's own switch.
static ArcModCommandLinks gFoundLinks;
static BOOL gFoundFailed;
static void ArcModUpdateSkills(NSString *home, NSString *switchedOff) {
	ArcModCommandLinks links = gFoundLinks;
	BOOL failed = gFoundFailed;
	NSMutableArray<NSString *> *current = [NSMutableArray new];
	for (NSDictionary<NSString *, id> *agent in ArcModSkillAgents()) [current addObject:[home stringByAppendingPathComponent:agent[@"place"]]];
	NSString *skill = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Resources/skills/arcmod"];
	NSMutableDictionary<NSString *, NSNumber *> *skills = [NSMutableDictionary new];
	for (NSDictionary<NSString *, id> *agent in ArcModSkillAgents()) {
		NSArray<NSString *> *signs = ArcModSkillSigns(agent, home);
		NSArray<NSString *> *old = agent[@"before"] ? ArcModOldPlaces(@[[home stringByAppendingPathComponent:agent[@"before"]]], current) : @[];
		NSArray<NSString *> *places = [@[[home stringByAppendingPathComponent:agent[@"place"]]] arrayByAddingObjectsFromArray:old];
		BOOL isOn = ArcModSkillOn(agent[@"key"]), isClicked = [switchedOff isEqualToString:agent[@"key"]];
		if (isOn && ArcModCommandWorks(links)) {
			skills[agent[@"key"]] = @(ArcModLinkSkill(skill, signs, places));
			continue;
		}
		if (isClicked || (isOn && (ArcModCommandOn() || [switchedOff isEqualToString:ArcModCommandKey]))) ArcModUnlinkSkill(places, isClicked);
		skills[agent[@"key"]] = @(ArcModRemovedSkill(skill, signs, places));
	}
	ArcModLog(@"arcmod command: %ld %@, skill: %@ %@", (long)links.state, links.place ?: @"", skills[@"ArcModSkillClaude"], skills[@"ArcModSkillCodex"]);
	dispatch_async(dispatch_get_main_queue(), ^{
		gCommandLinks = links;
		gCommandFailed = failed;
		gSkills = skills;
		ArcModRefreshSettingsPane();
	});
}
// Makes or removes the links, off the main thread: a shell's start files can take a while. `isClick`: not at a launch,
// which leaves alone what's switched off. `ask` puts up macOS's own question for a password if there's no other way.
static void ArcModUpdateCommand(BOOL isClick, BOOL ask) {
	if (ArcModWhyNoLinks()) return;
	NSString *home = ArcModLinksHome();
	dispatch_async(ArcModLinksQueue(), ^{
		struct passwd *account = getpwuid(getuid());
		NSString *shell = account && account->pw_shell && account->pw_shell[0] ? @(account->pw_shell) : @"/bin/zsh";
		NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
		NSString *program = ArcModCommandProgram();
		NSArray<NSString *> *folders = ArcModIsEverydayBuild() ? ArcModCommandFolders() : @[[home stringByAppendingPathComponent:@".local/bin"]];
		BOOL on = ArcModCommandOn();
		__block BOOL asked = NO;
		ArcModCommandLinks (^update)(void) = ^{
			return ArcModUpdateLinks(on, isClick, program, folders, [defaults stringArrayForKey:ArcModShellFoldersKey], ^{
				if (!asked) [defaults setObject:ArcModShellFolders(shell, home) forKey:ArcModShellFoldersKey];
				asked = YES;
				return [defaults stringArrayForKey:ArcModShellFoldersKey];
			});
		};
		ArcModCommandLinks links = update();
		NSString *script = ask && links.state == ArcModCommandNeedsPassword ? ArcModCommandScript(on, program, folders, [defaults stringArrayForKey:ArcModShellFoldersKey]) : nil;
		NSString *error = nil;
		if (script) {
			error = ArcModAdministratorError(@"/usr/bin/osascript", ArcModAdministratorArguments(script,
				on ? [NSString stringWithFormat:@"ArcMod wants to put the arcmod command in %@.", links.place] : @"ArcMod wants to remove the arcmod command."));
			if (error) ArcModLog(@"arcmod command: the password didn't help: %@", error);
			links = update();
		}
		gFoundLinks = links;
		gFoundFailed = error != nil;
		ArcModUpdateSkills(home, isClick && !on ? ArcModCommandKey : nil);
	});
}

// AppleScript's execute javascript reads and changes your signed-in pages, so, as in Chrome, it's off until you turn it
// on. Agent builds, which hold no real sessions, have it on.
static BOOL ArcModAppleScriptJavaScriptOn(void) {
	id value = [NSUserDefaults.standardUserDefaults objectForKey:ArcModAppleScriptJavaScriptKey];
	return value ? [value boolValue] : ArcModAgentSession().length > 0;
}

static void ArcModSetOneLittleArc(BOOL one) {
	[NSUserDefaults.standardUserDefaults setBool:!one forKey:ArcModLittleArcPerLinkKey];
}

// Setters shared by the ArcMod menu and Settings → ArcMod.
static void ArcModSetSidebarMarkerShown(BOOL shown) {
	[NSUserDefaults.standardUserDefaults setBool:!shown forKey:ArcModHideSidebarMarkerKey];
	if (ArcModSidebarMarkerShown()) ArcModInstallWindowBadges();
	else ArcModRemoveWindowBadges();
}

static void ArcModSetIconBadgeShown(BOOL shown) {
	[NSUserDefaults.standardUserDefaults setBool:!shown forKey:ArcModHideIconBadgeKey];
	ArcModRefreshAppIcon(YES);
}

static void ArcModSetAutomaticUpdateChecks(BOOL on) {
	[NSUserDefaults.standardUserDefaults setBool:on forKey:ArcModAutomaticUpdateCheckKey];
}

static NSString *ArcModAppName(void) {
	return [NSUserDefaults.standardUserDefaults stringForKey:ArcModAppNameKey] ?: @"ArcMod";
}

// Saves and applies a new shown name (empty or "ArcMod" resets it); alerts if it couldn't be written.
static void ArcModRename(NSString *name) {
	name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (name.length > 40) name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 40)]];
	if (!name.length || [name isEqualToString:@"ArcMod"]) [NSUserDefaults.standardUserDefaults removeObjectForKey:ArcModAppNameKey];
	else [NSUserDefaults.standardUserDefaults setObject:name forKey:ArcModAppNameKey];
	ArcModShowAppName();
	if (ArcModApplyAppName()) return;
	NSAlert *failure = [NSAlert new];
	failure.messageText = @"Couldn't rename ArcMod";
	failure.informativeText = [NSString stringWithFormat:@"macOS didn't let ArcMod change %@, so Finder keeps the old name. Allow ArcMod in System Settings \u2192 Privacy & Security \u2192 App Management, then rename it again.", NSBundle.mainBundle.bundlePath];
	[failure runModal];
}

static void ArcModOpenSettingsPane(void);

#pragma mark - UI proof

@interface ArcModMenuTarget : NSObject
@end

@implementation ArcModMenuTarget
- (void)showInfo:(id)sender {
	NSAlert *alert = [NSAlert new];
	alert.messageText = @"ArcMod is running inside Arc";
	alert.informativeText = [NSString stringWithFormat:@"pid %d\nNSApp class: %@\nlog: %@", getpid(),
		NSStringFromClass([NSApp class]), ArcModLogPath()];
	[alert runModal];
}

- (void)showSettings:(id)sender {
	ArcModOpenSettingsPane();
}

- (void)toggleSidebarMarker:(id)sender {
	ArcModSetSidebarMarkerShown(!ArcModSidebarMarkerShown());
	ArcModRefreshSettingsPane();
}

- (void)toggleIconBadge:(id)sender {
	ArcModSetIconBadgeShown(!ArcModIconBadgeShown());
	ArcModRefreshSettingsPane();
}

- (void)importFromArc:(id)sender {
	ArcModImportFromArc();
}

- (void)showNotes:(id)sender { [NSApp sendAction:NSSelectorFromString(@"viewEaselsAndNotes:") to:nil from:sender]; }
- (void)importFromBrowser:(NSMenuItem *)sender {
	ArcModImportOfferDone();
	if ([sender.representedObject isKindOfClass:NSString.class]) ArcModOpenImportWindow(sender.representedObject);
	else ArcModOpenArcsImport();
}

- (void)showWelcome:(id)sender {
	ArcModImportOfferDone();
	ArcModShowOnboarding(ArcModIsEverydayBuild(), YES);
}

- (void)showAgentChat:(__unused id)sender { ArcModToggleAgentChat(); }
- (void)toggleReader:(__unused id)sender { ArcModToggleReader(NSApp.mainWindow); }
- (void)swapEngine:(id)sender {
	ArcModSwapEngine(NSApp.mainWindow);
}

- (void)update:(id)sender { ArcModUpdate(ArcModBaseSource()); }
- (void)updateTweaks:(id)sender { ArcModUpdate(ArcModTweaksSource()); }

- (void)toggleAutomaticUpdateChecks:(id)sender {
	ArcModSetAutomaticUpdateChecks(!ArcModAutomaticUpdateChecks());
	ArcModRefreshSettingsPane();
}

- (void)renameApp:(id)sender {
	NSAlert *alert = [NSAlert new];
	alert.messageText = @"Rename ArcMod";
	alert.informativeText = @"Finder and the menu bar may show the old name until the next launch. ArcMod's data stays where it is.";
	NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
	field.stringValue = ArcModAppName();
	field.placeholderString = @"ArcMod";
	alert.accessoryView = field;
	[alert addButtonWithTitle:@"Rename"];
	[alert addButtonWithTitle:@"Cancel"];
	alert.window.initialFirstResponder = field;
	if ([alert runModal] == NSAlertFirstButtonReturn) ArcModRename(field.stringValue);
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
	if (item.action == @selector(renameApp:)) return ArcModIsEverydayBuild();
	// Test and agent builds keep data under Chromium's fixed test key; real sessions only go into the everyday one.
	if (item.action == @selector(importFromArc:) || item.action == @selector(importFromBrowser:)) return ArcModIsEverydayBuild();
	if (item.action == @selector(showWelcome:)) return ArcModOnboardingAvailable();
	if (item.action == @selector(showAgentChat:)) return ArcModAgentsOn();
	if (item.action == @selector(toggleReader:)) {
		item.title = ArcModReaderIsOpen(NSApp.mainWindow) ? @"Leave Reader" : @"Show Reader";
		return ArcModReaderCanOpen(NSApp.mainWindow);
	}
	if (item.action == @selector(swapEngine:)) {
		ArcModEngineChoice engine = ArcModEngineInFront(NSApp.mainWindow);
		item.title = engine == ArcModEngineWebKit ? @"Open This Site in Chromium" : @"Open This Site in WebKit";
		return engine != ArcModEngineNone;
	}
	if (item.action == @selector(update:)) {
		item.title = ArcModBaseSource().action;
		return ArcModChecksForUpdates();
	}
	if (item.action == @selector(updateTweaks:)) {
		item.title = ArcModTweaksSource().action;
		return ArcModChecksForUpdates();
	}
	if (item.action == @selector(toggleAutomaticUpdateChecks:)) {
		item.state = ArcModAutomaticUpdateChecks() ? NSControlStateValueOn : NSControlStateValueOff;
		return ArcModChecksForUpdates();
	}
	if (item.action == @selector(toggleSidebarMarker:)) {
		item.state = ArcModSidebarMarkerShown() ? NSControlStateValueOn : NSControlStateValueOff;
		return !ArcModAgentSession().length;
	}
	if (item.action == @selector(toggleIconBadge:)) item.state = ArcModIconBadgeShown() ? NSControlStateValueOn : NSControlStateValueOff;
	return YES;
}
@end

static ArcModMenuTarget *gMenuTarget;

@interface ArcModBadgeView : NSView
@end
@implementation ArcModBadgeView
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static NSView *ArcModFindSidebar(NSView *view) {
	if ([NSStringFromClass(view.class) isEqualToString:@"Arc.SidebarView"]) return view;
	for (NSView *child in view.subviews) {
		NSView *sidebar = ArcModFindSidebar(child);
		if (sidebar) return sidebar;
	}
	return nil;
}

static void ArcModInstallWindowBadge(NSWindow *window) {
	// Only main browser windows have sidebars. Cache the view weakly so a rebuilt
	// sidebar installs a new badge, without rescanning web views on every focus change.
	if (![NSStringFromClass(window.class) isEqualToString:@"Arc.BrowserWindow"] || !ArcModSidebarMarkerShown()) return;
	static NSMapTable<NSWindow *, NSView *> *badges;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ badges = [NSMapTable weakToWeakObjectsMapTable]; });
	if ([badges objectForKey:window].window == window) return;
		NSView *sidebar = ArcModFindSidebar(window.contentView);
		if (!sidebar) return;
		for (NSView *child in sidebar.subviews) if ([child.identifier isEqualToString:@"ArcModBadge"]) {
			[badges setObject:child forKey:window];
			return;
		}
		ArcModBadgeView *badge = [ArcModBadgeView new];
		badge.identifier = @"ArcModBadge";
		badge.accessibilityIdentifier = @"ArcModBadge";
		badge.accessibilityElement = YES;
		badge.accessibilityRole = NSAccessibilityGroupRole;
		badge.translatesAutoresizingMaskIntoConstraints = NO;
		badge.wantsLayer = YES;
		badge.layer.cornerRadius = 5;
		badge.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.35].CGColor;
		badge.layer.borderColor = [NSColor colorWithSRGBRed:0.4 green:0.85 blue:1 alpha:0.45].CGColor;
		badge.layer.borderWidth = 1;
		NSString *session = ArcModAgentSession();
		NSString *badgeText = session.length ? [NSString stringWithFormat:@"ARC MOD · %@", session] : @"ARC MOD";
		badge.accessibilityLabel = badgeText;
		NSTextField *label = [NSTextField labelWithString:badgeText];
		label.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightBold];
		label.textColor = [NSColor colorWithSRGBRed:0.65 green:0.9 blue:1 alpha:1];
		label.alignment = NSTextAlignmentCenter;
		label.lineBreakMode = NSLineBreakByTruncatingTail;
		label.toolTip = badgeText;
		label.accessibilityIdentifier = @"ArcModSessionLabel";
		label.translatesAutoresizingMaskIntoConstraints = NO;
		[badge addSubview:label];
		[sidebar addSubview:badge positioned:NSWindowAbove relativeTo:nil];
		[badges setObject:badge forKey:window];
		[NSLayoutConstraint activateConstraints:@[
			[badge.centerXAnchor constraintEqualToAnchor:sidebar.centerXAnchor],
			[badge.bottomAnchor constraintEqualToAnchor:sidebar.bottomAnchor constant:-16],
			[badge.widthAnchor constraintEqualToAnchor:label.widthAnchor constant:18], [badge.heightAnchor constraintEqualToConstant:22],
			[badge.widthAnchor constraintLessThanOrEqualToAnchor:sidebar.widthAnchor constant:-24],
			[label.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor], [label.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
		]];
		ArcModLog(@"ARC MOD sidebar badge installed");
		if (session.length) {
			// A Chromium listener alone can precede Arc's native window setup.
			// Publish a PID-bound readiness record only after the sidebar exists.
			NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
			NSURL *directory = [support URLByAppendingPathComponent:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] isDirectory:YES];
			NSURL *ready = [directory URLByAppendingPathComponent:@"ArcModAgentReady.json"];
			NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"pid": @(getpid()), @"agent": session, @"ready": @YES} options:0 error:NULL];
			if ([data writeToURL:ready options:NSDataWritingAtomic error:NULL])
				[NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:ready.path error:NULL];
		}
}

static void ArcModInstallWindowBadges(void) {
	for (NSWindow *window in NSApp.windows) ArcModInstallWindowBadge(window);
}

static void ArcModRemoveWindowBadges(void) {
	for (NSWindow *window in NSApp.windows)
		for (NSView *child in [ArcModFindSidebar(window.contentView).subviews copy])
			if ([child.identifier isEqualToString:@"ArcModBadge"]) [child removeFromSuperview];
}

// Arc keeps a closed window around, hidden. Launch counts any window, since a restored one may not be on screen yet. It
// also asks twice, when Arc is ready and by the clock, so a window asked for just before gets time to appear.
static CFAbsoluteTime gWindowAskedAt;
static void ArcModEnsureLocalWindow(BOOL onScreen) {
	const CFAbsoluteTime since = CFAbsoluteTimeGetCurrent() - gWindowAskedAt;
	if (!onScreen && since >= 0 && since < 2) {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ArcModEnsureLocalWindow(NO); });
		return;
	}
	BOOL hasBrowserWindow = NO;
	for (NSWindow *window in NSApp.windows) {
		if (onScreen && !window.isVisible && !window.isMiniaturized) continue;
		NSString *name = NSStringFromClass(window.class);
		if ([name isEqualToString:@"Arc.BrowserWindow"] || [name isEqualToString:@"Arc.LittleBrowserWindow"]) hasBrowserWindow = YES;
	}
	SEL action = NSSelectorFromString(@"createNewWindow");
	if (!hasBrowserWindow && [NSApp.delegate respondsToSelector:action]) {
		ArcModLog(@"creating local browser window (no account session)");
		gWindowAskedAt = CFAbsoluteTimeGetCurrent();
		((void (*)(id, SEL))objc_msgSend)(NSApp.delegate, action);
	}
}

// Clicking the Dock icon with no window open: Arc leaves this to account state that ArcMod doesn't have, so nothing
// opened. Let Arc handle it first, then open a window if there still isn't one.
typedef BOOL (*HandleReopenIMP)(id, SEL, NSApplication *, BOOL);
static HandleReopenIMP gOriginalHandleReopen;
static BOOL gLaunchWindowChecked; // until then, launch makes sure there's a window

static BOOL ArcModHandleReopen(id self, SEL command, NSApplication *application, BOOL hasVisibleWindows) {
	BOOL handled = gOriginalHandleReopen(self, command, application, hasVisibleWindows);
	if (!hasVisibleWindows && gLaunchWindowChecked)
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ ArcModEnsureLocalWindow(YES); });
	return handled;
}

static void ArcModInstallReopenHook(void) {
	Method method = class_getInstanceMethod([NSApp.delegate class], @selector(applicationShouldHandleReopen:hasVisibleWindows:));
	if (method && !gOriginalHandleReopen) gOriginalHandleReopen = (HandleReopenIMP)method_setImplementation(method, (IMP)ArcModHandleReopen);
}

// The engine's FairPlay player lives in a bare window far off the screen, and AppKit counts it like any other: the Dock
// icon then neither opens a window nor brings a minimized one back, and the app never looks like its last window closed.
// AppKit has a flag for windows that don't count, which covers all of these. Any level but the normal one also keeps the
// window out of the lists of windows to share.
typedef void (*OrderFrontRegardlessIMP)(id, SEL);
static OrderFrontRegardlessIMP gOriginalOrderFrontRegardless;
static void ArcModOrderFrontRegardless(NSWindow *self, SEL command) {
	gOriginalOrderFrontRegardless(self, command);
	if (self.class != NSWindow.class || self.styleMask != NSWindowStyleMaskBorderless || !self.ignoresMouseEvents ||
		!self.excludedFromWindowsMenu || self.frame.origin.x > -10000) return;
	self.level = NSNormalWindowLevel - 1;
	SEL exclude = NSSelectorFromString(@"_setExcludedFromVisibleWindowList:");
	if ([self respondsToSelector:exclude]) ((void (*)(id, SEL, BOOL))objc_msgSend)(self, exclude, YES);
	else ArcModLog(@"this macOS counts the FairPlay player's window as one of the app's");
}

static void ArcModInstallPlayerWindowFix(void) {
	Method method = class_getInstanceMethod(NSWindow.class, @selector(orderFrontRegardless));
	if (method && !gOriginalOrderFrontRegardless) gOriginalOrderFrontRegardless = (OrderFrontRegardlessIMP)method_setImplementation(method, (IMP)ArcModOrderFrontRegardless);
}

// A launch with nothing to restore gets its window as soon as Arc could open one. Arc is ready when the engine calls
// didConnectToNetworkProcess, which is also when Arc opens the windows it restores.
static ArcModLaunchState gLaunch;
static BOOL gLaunchWindowOpened;
static CFAbsoluteTime gLaunchedAt;
static void ArcModLaunchChanged(void) {
	if (gLaunchWindowOpened || !ArcModLaunchNeedsWindowNow(gLaunch)) return;
	gLaunchWindowOpened = YES;
	// After Arc's own handling of the event that brought us here.
	dispatch_async(dispatch_get_main_queue(), ^{
		ArcModLog(@"launch: nothing to restore, ready %.0f ms after launching", (CFAbsoluteTimeGetCurrent() - gLaunchedAt) * 1000);
		ArcModEnsureLocalWindow(NO);
	});
}

typedef void (*ConnectedIMP)(id, SEL);
static ConnectedIMP gOriginalConnected;
static void ArcModConnected(id self, SEL command) {
	gOriginalConnected(self, command);
	gLaunch.connected = YES;
	ArcModLaunchChanged();
}

static void ArcModWatchLaunch(void) {
	Class application = NSClassFromString(@"_TtC3ADK14ADKApplication");
	Method connected = application ? class_getInstanceMethod(application, NSSelectorFromString(@"didConnectToNetworkProcess")) : NULL;
	if (!connected || strcmp(method_getTypeEncoding(connected), "v16@0:8") != 0) {
		ArcModLog(@"launch: Arc's ready event not found; the first window waits for the clock");
		return;
	}
	gOriginalConnected = (ConnectedIMP)method_setImplementation(connected, (IMP)ArcModConnected);
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishRestoringWindowsNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
		gLaunch.restored = YES;
		ArcModLaunchChanged();
	}];
}

// The browsers ArcMod can import from besides Arc, then Arc's own import for the rest.
static NSMenu *ArcModBrowsersMenu(void) {
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Import from Another Browser"];
	for (ArcModImportSource *browser in ArcModOtherBrowsers()) {
		NSMenuItem *item = [menu addItemWithTitle:[browser.name stringByAppendingString:@"…"] action:@selector(importFromBrowser:) keyEquivalent:@""];
		item.target = gMenuTarget;
		item.representedObject = browser.identifier;
	}
	if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
	[menu addItemWithTitle:@"Chrome, Safari, Firefox and Others…" action:@selector(importFromBrowser:) keyEquivalent:@""].target = gMenuTarget;
	return menu;
}

// The swap is in Arc's View menu too, so it's there when the ArcMod menu is hidden.
static void ArcModInstallMenu(void) {
	NSMenu *main = NSApp.mainMenu;
	if (!main) return;
	if (!gMenuTarget) gMenuTarget = [ArcModMenuTarget new];
	NSMenu *view = [main itemWithTitle:@"View"].submenu;
	if (view && ArcModSafariStreamingAvailable() && [view indexOfItemWithTarget:gMenuTarget andAction:@selector(swapEngine:)] < 0) {
		[view addItem:NSMenuItem.separatorItem];
		[view addItemWithTitle:@"Open This Site in WebKit" action:@selector(swapEngine:) keyEquivalent:@""].target = gMenuTarget;
	}
	if (view && ArcModReaderAvailable() && [view indexOfItemWithTarget:gMenuTarget andAction:@selector(toggleReader:)] < 0) {
		NSMenuItem *reader = [view addItemWithTitle:@"Show Reader" action:@selector(toggleReader:) keyEquivalent:@"r"];
		reader.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
		reader.target = gMenuTarget;
	}
	NSMenuItem *present = [main itemWithTitle:@"ArcMod"];
	if (!ArcModMenuShown()) {
		if (present) [main removeItem:present];
		return;
	}
	if (present) return;
	NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"ArcMod" action:nil keyEquivalent:@""];
	NSMenu *sub = [[NSMenu alloc] initWithTitle:@"ArcMod"];
	NSMenuItem *(^add)(NSString *, SEL) = ^(NSString *title, SEL action) {
		NSMenuItem *item = [sub addItemWithTitle:title action:action keyEquivalent:@""];
		item.target = gMenuTarget;
		return item;
	};
	add(@"ArcMod Settings…", @selector(showSettings:));
	add(@"About this mod…", @selector(showInfo:));
	add(@"Show Welcome…", @selector(showWelcome:));
	[sub addItem:NSMenuItem.separatorItem];
	if (ArcModSafariStreamingAvailable()) add(@"Open This Site in WebKit", @selector(swapEngine:));
	add(@"Easels & Notes", @selector(showNotes:));
	if (ArcModAgentsAvailable()) add(@"Show Agent Chat", @selector(showAgentChat:));
	if (ArcModLowDataAvailable()) [sub addItemWithTitle:@"Low Data Mode" action:nil keyEquivalent:@""].submenu = ArcModLowDataMenu();
	add(@"Import from Arc…", @selector(importFromArc:));
	[sub addItemWithTitle:@"Import from Another Browser" action:nil keyEquivalent:@""].submenu = ArcModBrowsersMenu();
	[sub addItem:NSMenuItem.separatorItem];
	add(@"Show ARC MOD in Sidebar", @selector(toggleSidebarMarker:));
	add(@"Show MOD Badge on App Icon", @selector(toggleIconBadge:));
	add(@"Rename App…", @selector(renameApp:));
	[sub addItem:NSMenuItem.separatorItem];
	if (ArcModTweaksSource()) add(ArcModTweaksSource().action, @selector(updateTweaks:));
	add(ArcModBaseSource().action, @selector(update:));
	add(@"Check for Updates Automatically", @selector(toggleAutomaticUpdateChecks:));
	root.submenu = sub;
	[main addItem:root];
	ArcModLog(@"menu installed");
}

#pragma mark - Calendar and mail previews

// What Arc shows over a pinned calendar or inbox comes from Google or Microsoft with the user's own sign-in, not from Arc's servers.
// Earlier ArcMod versions turned these off at every launch. Turn them on once; after that they're the user's, in Arc's Settings.
// Google Calendar's also has a choice for each profile. Those made in Arc come along; its intro would only ask for them again.
static void ArcModTurnOnAppPreviews(NSUserDefaults *defaults) {
	static NSString *const kDone = @"ArcModAppPreviewsDefaulted";
	if (ArcModAgentSession().length || [defaults boolForKey:kDone]) return;
	for (NSString *key in @[@"calendarPreviewEnabled", @"gmailPreviewEnabled", @"outlookCalendarPreviewEnabled", @"outlookEmailPreviewEnabled", @"hasSeenLiveCalendarEducation"])
		[defaults setBool:YES forKey:key];
	[defaults removeObjectForKey:@"notionCalendarPreviewEnabled"]; // never a key of Arc's
	NSString *const kShown = @"liveCalendarPreviewPreferences";
	for (NSString *key in @[kShown, @"liveCalendarBadgePreferences", @"liveCalendarNotificationPreferences"]) {
		id chosen = ArcModIsEverydayBuild() && ![defaults objectForKey:key] ? CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR("company.thebrowser.Browser"))) : nil;
		if ([chosen isKindOfClass:NSDictionary.class]) [defaults setObject:chosen forKey:key];
	}
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
	NSString *data = support && name ? [[support stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"User Data"] : nil;
	NSMutableDictionary *shown = [[defaults dictionaryForKey:kShown] mutableCopy] ?: [NSMutableDictionary new];
	for (NSString *folder in [@[@"Default"] arrayByAddingObjectsFromArray:(data ? [NSFileManager.defaultManager contentsOfDirectoryAtPath:data error:NULL] : nil) ?: @[]])
		if (!shown[folder] && ([folder isEqual:@"Default"] || [folder hasPrefix:@"Profile "])) shown[folder] = @YES;
	[defaults setObject:shown forKey:kShown];
	[defaults setBool:YES forKey:kDone];
}

#pragma mark - App icon

// Arc's Settings → Icon applies a choice three ways: the Dock tile's content view, a distributed notification
// to its Dock tile plug-in, and a custom Finder icon on the bundle. ArcMod badges the icon it shows in the
// first and last, and drops the notification: the plug-in matches it by name only, so the real Arc's Dock
// tile would follow ArcMod's choice. The build removes ArcMod's own plug-in.
static NSString *const ArcModDockTilePlugInNotification = @"company.thebrowser.arc.toDockTilePlugIn";
static const void *ArcModIconSourceKey = &ArcModIconSourceKey;

// A drawn copy of an icon, with or without the MOD badge. NSWorkspace can't write an asset catalog image as
// a Finder icon, so the plain icon is redrawn too. A copy remembers its source, so the badge can come off.
static NSImage *ArcModRenderedIcon(NSImage *icon, BOOL badge) {
	NSImage *source = icon ? objc_getAssociatedObject(icon, ArcModIconSourceKey) ?: icon : nil;
	if (!source) return nil;
	NSImage *rendered = [NSImage imageWithSize:source.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
		[source drawInRect:rect];
		if (!badge) return YES;
		CGFloat side = MIN(rect.size.width, rect.size.height);
		NSRect pill = NSMakeRect(NSMinX(rect) + side * 0.46, NSMinY(rect) + side * 0.09, side * 0.46, side * 0.2);
		NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:pill.size.height / 2 yRadius:pill.size.height / 2];
		[[NSColor colorWithWhite:0.08 alpha:0.92] setFill];
		[path fill];
		path.lineWidth = MAX(1, side * 0.012);
		[[NSColor colorWithSRGBRed:0.4 green:0.85 blue:1 alpha:0.9] setStroke];
		[path stroke];
		NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"MOD" attributes:@{
			NSFontAttributeName: [NSFont systemFontOfSize:side * 0.12 weight:NSFontWeightHeavy],
			NSForegroundColorAttributeName: NSColor.whiteColor,
			NSKernAttributeName: @(side * 0.008),
		}];
		NSSize size = text.size;
		[text drawAtPoint:NSMakePoint(NSMidX(pill) - size.width / 2, NSMidY(pill) - size.height / 2)];
		return YES;
	}];
	objc_setAssociatedObject(rendered, ArcModIconSourceKey, source, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return rendered;
}

// The user's own picture goes before Arc's icon.
static NSImage *ArcModDisplayedIcon(NSImage *icon) {
	return ArcModRenderedIcon(ArcModCustomIcon() ?: icon, ArcModIconBadgeShown());
}

static void ArcModShowDockIcon(NSImage *icon) {
	if (!icon) return;
	NSApp.applicationIconImage = icon;
	if ([NSApp.dockTile.contentView isKindOfClass:NSImageView.class]) {
		((NSImageView *)NSApp.dockTile.contentView).image = icon;
		[NSApp.dockTile display];
	}
}

// The stored choice is "arc.<icon>" in standard defaults; its art is AppIcon<Icon> in Arc's base assets.
static NSImage *ArcModStoredAppIcon(void) {
	NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:@"currentAppIconName"];
	NSString *raw = [stored hasPrefix:@"arc."] && stored.length > 4 ? [stored substringFromIndex:4] : @"original";
	NSString *name = [NSString stringWithFormat:@"AppIcon%@%@", [raw substringToIndex:1].uppercaseString, [raw substringFromIndex:1]];
	NSBundle *assets = [NSBundle bundleWithPath:[NSBundle.mainBundle pathForResource:@"ARCClients_BaseAssets" ofType:@"bundle"]];
	return [assets imageForResource:name] ?: [assets imageForResource:@"AppIconOriginal"];
}

static BOOL ArcModIsMainBundlePath(NSString *path) {
	return [path.stringByStandardizingPath isEqualToString:NSBundle.mainBundle.bundlePath.stringByStandardizingPath];
}

static NSString *const ArcModBundleIconStampKey = @"ArcModBundleIconStamp";

// Rasterize a drawn NSImage into a CGImage-backed copy on the caller thread so the expensive PNG/icns
// encoding inside -[NSWorkspace setIcon:forFile:options:] can safely run off the main thread.
static NSImage *ArcModRasterizedIcon(NSImage *image) {
	if (!image) return nil;
	NSSize size = image.size;
	if (size.width <= 0 || size.height <= 0) size = NSMakeSize(512, 512);
	NSRect rect = NSMakeRect(0, 0, size.width, size.height);
	CGImageRef cg = [image CGImageForProposedRect:&rect context:nil hints:nil];
	if (!cg) return image;
	return [[NSImage alloc] initWithCGImage:cg size:size];
}

// The tile of Arc's own icon is see-through in places. Since macOS 26, the system puts such an icon, made smaller, inside a gray tile of its own, which the
// Dock shows when ArcMod isn't running. The same picture on a solid tile is left as it is.
static NSImage *ArcModSolidIcon(NSImage *image) {
	NSRect rect = NSMakeRect(0, 0, image.size.width, image.size.height);
	CGImageRef drawn = [image CGImageForProposedRect:&rect context:nil hints:nil];
	if (!drawn) return image;
	NSBitmapImageRep *pixels = [[NSBitmapImageRep alloc] initWithCGImage:drawn];
	// Near the top and bottom of the tile, away from its corners and the letter.
	CGFloat top = [pixels colorAtX:pixels.pixelsWide / 2 y:(NSInteger)(pixels.pixelsHigh * 0.14)].alphaComponent, bottom = [pixels colorAtX:pixels.pixelsWide / 2 y:(NSInteger)(pixels.pixelsHigh * 0.86)].alphaComponent;
	if (MIN(top, bottom) < 0.2 || MIN(top, bottom) > 0.98) return image; // no tile, or a solid one
	return [NSImage imageWithSize:image.size flipped:NO drawingHandler:^BOOL(NSRect whole) {
		CGFloat unit = NSWidth(whole) / 1024; // Apple's grid: a tile of 824 in 1024
		[[NSColor colorWithSRGBRed:0.93 green:0.93 blue:0.94 alpha:1] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100 * unit, 100 * unit, 824 * unit, 824 * unit) xRadius:185 * unit yRadius:185 * unit] fill];
		[image drawInRect:whole];
		return YES;
	}];
}

typedef BOOL (*SetIconIMP)(id, SEL, NSImage *, NSString *, NSWorkspaceIconCreationOptions);
static SetIconIMP gOriginalSetIcon;
static BOOL gIconRefused; // macOS didn't let ArcMod write its icon
static dispatch_queue_t ArcModIconQueue(void) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("company.thebrowser.Browser.mod.icon", DISPATCH_QUEUE_SERIAL); });
	return queue;
}

// A bundle's own icon is a file in it and a mark on its folder. A copy that lost the mark still has the file, but shows the icon it was built with.
static BOOL ArcModBundleHasIcon(NSString *bundle) {
	uint8_t info[32] = {0};
	return [NSFileManager.defaultManager fileExistsAtPath:[bundle stringByAppendingPathComponent:@"Icon\r"]] &&
		getxattr(bundle.fileSystemRepresentation, XATTR_FINDERINFO_NAME, info, sizeof info, 0, 0) == sizeof info && info[8] & 0x04;
}
// Which icon the bundle should have. The stamp of the one it has is kept in the settings.
static NSString *ArcModWantedIconStamp(void) {
	NSString *custom = ArcModCustomIconName();
	NSString *stored = custom ? [@"custom:" stringByAppendingString:custom] : [NSUserDefaults.standardUserDefaults stringForKey:@"currentAppIconName"] ?: @"default";
	return [NSString stringWithFormat:@"%@|%d|solid", stored, ArcModIconBadgeShown()];
}
static BOOL ArcModBundleIconIsRight(NSString *bundle) {
	return [[NSUserDefaults.standardUserDefaults stringForKey:ArcModBundleIconStampKey] isEqualToString:ArcModWantedIconStamp()] && ArcModBundleHasIcon(bundle);
}
static BOOL ArcModWriteBundleIcon(NSImage *rendered, NSString *bundle, NSWorkspaceIconCreationOptions options) {
	return gOriginalSetIcon(NSWorkspace.sharedWorkspace, @selector(setIcon:forFile:options:), rendered, bundle, options) && ArcModBundleHasIcon(bundle);
}

// The Dock shows the icon in the app's bundle when ArcMod isn't running, and only looks again when it's told that the app changed. That's said as ArcMod quits: the one launch
// that said it early came up with windows that were on no desktop. It's said every time, because an update also changes the app. An icon that was chosen just before is written first.
static void ArcModKeepIconAfterQuit(void) {
	[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
		NSString *bundle = NSBundle.mainBundle.bundlePath;
		dispatch_sync(ArcModIconQueue(), ^{}); // one that's being written
		if (gOriginalSetIcon && !gIconRefused && !ArcModBundleHasIcon(bundle)) [NSUserDefaults.standardUserDefaults removeObjectForKey:ArcModBundleIconStampKey];
		if (gOriginalSetIcon && !gIconRefused && !ArcModBundleIconIsRight(bundle)) {
			NSImage *rendered = ArcModRasterizedIcon(ArcModSolidIcon(ArcModDisplayedIcon(ArcModStoredAppIcon())));
			if (rendered && ArcModWriteBundleIcon(rendered, bundle, 0)) [NSUserDefaults.standardUserDefaults setObject:ArcModWantedIconStamp() forKey:ArcModBundleIconStampKey];
		}
		LSRegisterURL((__bridge CFURLRef)NSBundle.mainBundle.bundleURL, true);
	}];
}

static BOOL gRefreshingAppIcon;   // ArcMod is setting the icon, not Arc
// Arc writes the bundle's icon on every launch and whenever an icon is chosen, and NSWorkspace encodes every icon
// size each time (~200 ms of CPU). Skip the write when the bundle already has this icon, and do it off the main
// thread otherwise. Arc saves a newly chosen icon's name after this call, so read it once that has happened;
// only the latest call counts.
static BOOL ArcModSetIcon(id self, SEL command, NSImage *image, NSString *path, NSWorkspaceIconCreationOptions options) {
	if (!ArcModIsMainBundlePath(path)) return gOriginalSetIcon(self, command, image, path, options);
	static NSUInteger latest;
	NSUInteger request = ++latest;
	// Arc also sets its icon while launching; after that, it's a choice in Settings → Icon.
	BOOL chosen = !gRefreshingAppIcon && gLaunchWindowChecked;
	NSString *bundle = [path copy];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
		if (request != latest) return;
		NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
		if (chosen) {
			ArcModChooseCustomIcon(nil); // choosing one of Arc's icons replaces the user's own picture
			ArcModShowDockIcon(ArcModDisplayedIcon(image ?: ArcModStoredAppIcon()));
			ArcModRefreshSettingsPane();
		}
		if (ArcModBundleIconIsRight(bundle)) return;
		NSString *stamp = ArcModWantedIconStamp();
		NSImage *rendered = ArcModRasterizedIcon(ArcModSolidIcon(ArcModDisplayedIcon(image ?: ArcModStoredAppIcon())));
		if (!rendered) return;
		ArcModLog(@"app icon: bundle icon %@, badge %@", ArcModCustomIconName() ? @"the user's own" : [stamp componentsSeparatedByString:@"|"].firstObject, ArcModIconBadgeShown() ? @"on" : @"off");
		// No stamp until the write is done, so one that's interrupted is redone.
		[defaults removeObjectForKey:ArcModBundleIconStampKey];
		dispatch_async(ArcModIconQueue(), ^{
			BOOL written = ArcModWriteBundleIcon(rendered, bundle, options);
			dispatch_async(dispatch_get_main_queue(), ^{
				if (written && request == latest) [defaults setObject:stamp forKey:ArcModBundleIconStampKey];
				if (!written) ArcModLog(@"app icon: macOS didn't let ArcMod write it into its bundle, so it's only shown while ArcMod is open");
				BOOL news = gIconRefused == written;
				gIconRefused = !written;
				if (news) ArcModRefreshSettingsPane();
			});
		});
	});
	return YES;
}

typedef void (*SetContentViewIMP)(id, SEL, NSView *);
static SetContentViewIMP gOriginalSetDockContentView;
static void ArcModSetDockContentView(id self, SEL command, NSView *view) {
	if (self == NSApp.dockTile && [view isKindOfClass:NSImageView.class]) {
		NSImageView *imageView = (NSImageView *)view;
		imageView.image = ArcModDisplayedIcon(imageView.image);
	}
	gOriginalSetDockContentView(self, command, view);
}

typedef void (*PostDistributedIMP)(id, SEL, NSNotificationName, NSString *, NSDictionary *, NSDistributedNotificationOptions);
static PostDistributedIMP gOriginalPostDistributed;
static void ArcModPostDistributed(id self, SEL command, NSNotificationName name, NSString *object, NSDictionary *userInfo, NSDistributedNotificationOptions options) {
	if ([name isEqualToString:ArcModDockTilePlugInNotification]) {
		ArcModLog(@"app icon: kept %@ local", name);
		return;
	}
	gOriginalPostDistributed(self, command, name, object, userInfo, options);
}

// Arc also listens for its plug-in's replies by name, which the real Arc's plug-in sends too.
static NSString *const ArcModDockTilePlugInReplyNotification = @"company.thebrowser.arc.fromDockTilePlugIn";
typedef id (*AddObserverBlockIMP)(id, SEL, NSNotificationName, id, NSOperationQueue *, void (^)(NSNotification *));
static AddObserverBlockIMP gOriginalAddDistributedObserver;
static id ArcModAddDistributedObserver(id self, SEL command, NSNotificationName name, id object, NSOperationQueue *queue, void (^block)(NSNotification *)) {
	if ([name isEqualToString:ArcModDockTilePlugInReplyNotification]) {
		ArcModLog(@"app icon: not listening for %@", name);
		return [NSObject new];
	}
	return gOriginalAddDistributedObserver(self, command, name, object, queue, block);
}

typedef void (*PostDistributedImmediatelyIMP)(id, SEL, NSNotificationName, NSString *, NSDictionary *, BOOL);
static PostDistributedImmediatelyIMP gOriginalPostDistributedImmediately;
static void ArcModPostDistributedImmediately(id self, SEL command, NSNotificationName name, NSString *object, NSDictionary *userInfo, BOOL deliver) {
	if ([name isEqualToString:ArcModDockTilePlugInNotification]) {
		ArcModLog(@"app icon: kept %@ local", name);
		return;
	}
	gOriginalPostDistributedImmediately(self, command, name, object, userInfo, deliver);
}

static IMP ArcModReplaceMethod(Class owner, SEL selector, IMP replacement) {
	Method method = class_getInstanceMethod(owner, selector);
	if (!method) {
		ArcModLog(@"app icon: %@ has no %@", NSStringFromClass(owner), NSStringFromSelector(selector));
		return NULL;
	}
	if (class_addMethod(owner, selector, replacement, method_getTypeEncoding(method))) return method_getImplementation(method);
	return method_setImplementation(method, replacement);
}

static void ArcModInstallAppIconHooks(void) {
	gOriginalSetIcon = (SetIconIMP)ArcModReplaceMethod(NSWorkspace.class, @selector(setIcon:forFile:options:), (IMP)ArcModSetIcon);
	gOriginalSetDockContentView = (SetContentViewIMP)ArcModReplaceMethod(NSDockTile.class, @selector(setContentView:), (IMP)ArcModSetDockContentView);
	gOriginalPostDistributed = (PostDistributedIMP)ArcModReplaceMethod(NSDistributedNotificationCenter.class,
		@selector(postNotificationName:object:userInfo:options:), (IMP)ArcModPostDistributed);
	gOriginalPostDistributedImmediately = (PostDistributedImmediatelyIMP)ArcModReplaceMethod(NSDistributedNotificationCenter.class,
		@selector(postNotificationName:object:userInfo:deliverImmediately:), (IMP)ArcModPostDistributedImmediately);
	gOriginalAddDistributedObserver = (AddObserverBlockIMP)ArcModReplaceMethod(NSDistributedNotificationCenter.class,
		@selector(addObserverForName:object:queue:usingBlock:), (IMP)ArcModAddDistributedObserver);
}

// Arc writes the chosen icon into the bundle only when the choice changes, and a rebuild replaces the bundle.
// Show the chosen icon in the Dock, and write it to the bundle when it has none yet
// or the badge setting changed.
static void ArcModRefreshAppIcon(BOOL rewriteBundle) {
	NSImage *icon = ArcModDisplayedIcon(ArcModStoredAppIcon());
	if (!icon) return;
	ArcModShowDockIcon(icon);
	NSString *bundle = NSBundle.mainBundle.bundlePath;
	if (rewriteBundle) [NSUserDefaults.standardUserDefaults removeObjectForKey:ArcModBundleIconStampKey];
	if (rewriteBundle || !ArcModBundleHasIcon(bundle)) {
		gRefreshingAppIcon = YES;
		[NSWorkspace.sharedWorkspace setIcon:icon forFile:bundle options:0];
		gRefreshingAppIcon = NO;
	}
}

#pragma mark - Updates

// Runs something that may show an alert, from the run loop. An alert that runs inside a block of the main queue holds up
// that whole queue until it's answered, and Arc gets no page titles. In the default mode, so it waits for an open menu or
// another alert of the whole app.
static void ArcModAsk(dispatch_block_t ask) {
	CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ask);
	CFRunLoopWakeUp(CFRunLoopGetMain());
}

// AppKit refuses to quit while an alert is open, unless its window says otherwise. This lets the Dock's Quit, logging out
// and an update quit ArcMod. With an alert of the whole app, the Quit menu item stays greyed out, as in other apps.
static NSAlert *ArcModNewAlert(NSString *message, NSString *information) {
	NSAlert *alert = [NSAlert new];
	alert.messageText = message;
	alert.informativeText = information ?: @"";
	alert.window.preventsApplicationTerminationWhenModal = NO;
	return alert;
}

static void ArcModAlert(NSString *message, NSString *information) {
	[ArcModNewAlert(message, information) runModal];
}

// Checks everything this copy is made of. `asked` is the one whose button or menu item was clicked, or nil for the daily check.
static void ArcModCheckForUpdates(ArcModReleaseSource *asked) {
	if (!ArcModChecksForUpdates()) return;
	dispatch_group_t group = dispatch_group_create();
	__block BOOL allRead = YES;
	__block NSString *problem = nil;
	for (ArcModReleaseSource *source in ArcModUpdateSources()) {
		NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:source.releasesAPI];
		[request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
		dispatch_group_enter(group);
		[[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
			BOOL answered = !error && data && [(NSHTTPURLResponse *)response statusCode] == 200;
			id releases = answered ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
			dispatch_async(dispatch_get_main_queue(), ^{
				BOOL read = [source readReleases:releases];
				if (!read) {
					allRead = NO;
					if (source == asked) problem = error.localizedDescription ?: @"GitHub didn't return the release list.";
				}
				ArcModLog(@"update check, %@: %@", source.name, !read ? error.localizedDescription ?: @"failed" : source.available ? [source.available stringByAppendingString:@" available"] : @"up to date");
				dispatch_group_leave(group);
			});
		}] resume];
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		if (allRead) [NSUserDefaults.standardUserDefaults setObject:NSDate.date forKey:ArcModLastUpdateCheckKey];
		ArcModRefreshSettingsPane();
		if (!asked) { ArcModInstallInBackground(); return; }
		ArcModAsk(^{
			if (problem) ArcModAlert([NSString stringWithFormat:@"Couldn't check for %@ updates", asked.name], problem);
			else if (asked.available) ArcModInstallUpdate(asked);
			else ArcModAlert([NSString stringWithFormat:@"%@ is up to date", asked.name], [NSString stringWithFormat:@"You have %@.", asked.version ?: @"an unreleased build"]);
		});
	});
}

static void ArcModUpdate(ArcModReleaseSource *source) {
	if (!source) return;
	if (source.available) ArcModInstallUpdate(source);
	else ArcModCheckForUpdates(source);
}

static NSString *ArcModShellQuoted(NSString *value) {
	return [NSString stringWithFormat:@"'%@'", [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

// The source checkout this build came from, if it's configured and still there.
static NSString *ArcModRepositoryPath(void) {
	NSString *repository = [NSBundle.mainBundle objectForInfoDictionaryKey:@"ArcModRepository"];
	BOOL found = [repository isKindOfClass:NSString.class] && repository.isAbsolutePath &&
		[NSFileManager.defaultManager fileExistsAtPath:[repository stringByAppendingPathComponent:@"tools/build-mod.ts"]];
	return found ? repository : nil;
}

// Runs `command` in the source checkout in a new Terminal window. ArcMod keeps running: the command does its
// checks and work first, then asks ArcMod to quit when it needs to, and reopens it at the end.
// Returns NO if Terminal didn't get the script. Usable before the app has started (no alerts).
static BOOL ArcModOpenInTerminal(NSString *repository, NSString *command, NSString *name, NSError **error) {
	NSString *script = [NSTemporaryDirectory() stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"command"]];
	NSString *body = [NSString stringWithFormat:@"#!/bin/zsh -l\ncd %@ || exit 1\n%@\n", ArcModShellQuoted(repository), command];
	BOOL written = [body writeToFile:script atomically:YES encoding:NSUTF8StringEncoding error:error] &&
		[NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:script error:error];
	// Arc's Info.plist turns on file quarantine, which would make Gatekeeper refuse a script ArcMod wrote.
	if (written) removexattr(script.fileSystemRepresentation, "com.apple.quarantine", 0);
	return written && [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:script]];
}

static void ArcModRunInTerminal(NSString *repository, NSString *command, NSString *name) {
	NSError *error;
	if (!ArcModOpenInTerminal(repository, command, name, &error))
		ArcModAlert(@"Couldn't open Terminal", error.localizedDescription ?: @"Terminal didn't open the script.");
}

// The update runs from the source checkout when present; DMG installs open the download page instead.
// While the installer downloads and checks the update, a small window says so and can cancel it. ArcMod quits once the
// installer is ready; if it fails, the installer explains in its own alert.
@interface ArcModUpdateRun : NSObject
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSProgressIndicator *bar;
@property (nonatomic, strong) NSButton *cancelButton;
@property (nonatomic, copy) NSString *log, *version;
@property (nonatomic) pid_t installer;
@property (nonatomic) BOOL askedToQuit;
@property (nonatomic) BOOL canWait; // the installer lets the update wait until ArcMod is quit
@property (nonatomic, strong) NSButton *laterButton;
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL quiet; // nobody asked for it: no window, unless they do meanwhile
@end

static ArcModUpdateRun *gUpdate; // the update that's running, if any

@implementation ArcModUpdateRun
- (void)start {
	if (self.quiet) [NSFileManager.defaultManager createFileAtPath:self.laterFile contents:NSData.data attributes:nil];
	else [self show];
	[NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(check:) userInfo:nil repeats:YES];
}
- (void)show {
	if (self.panel) { [self.panel makeKeyAndOrderFront:nil]; return; }
	self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 320, 120) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
	self.panel.title = @"Updating ArcMod";
	self.panel.releasedWhenClosed = NO;
	self.label = [NSTextField labelWithString:@"Downloading the update…"];
	self.bar = [NSProgressIndicator new];
	self.bar.indeterminate = YES;
	self.bar.style = NSProgressIndicatorStyleBar;
	[self.bar startAnimation:nil];
	self.cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
	self.cancelButton.keyEquivalent = @"\e";
	self.laterButton = [NSButton buttonWithTitle:@"When I Quit" target:self action:@selector(later:)];
	self.laterButton.hidden = YES;
	NSStackView *buttons = [NSStackView stackViewWithViews:@[self.laterButton, self.cancelButton]];
	NSStackView *stack = [NSStackView stackViewWithViews:@[self.label, self.bar, buttons]];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical;
	stack.alignment = NSLayoutAttributeLeading;
	stack.edgeInsets = NSEdgeInsetsMake(16, 20, 16, 20);
	self.panel.contentView = stack;
	[NSLayoutConstraint activateConstraints:@[
		[self.bar.widthAnchor constraintEqualToConstant:280],
		[buttons.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:-20],
	]];
	[self.panel center];
	if (self.askedToQuit && self.canWait) [self showReady];
	[self.panel makeKeyAndOrderFront:nil];
}

// The file beside the log tells the installer not to open ArcMod again after someone quits it themselves.
- (NSString *)laterFile { return [self.log stringByAppendingString:@".later"]; }
- (void)later:(__unused id)sender {
	[NSFileManager.defaultManager createFileAtPath:self.laterFile contents:NSData.data attributes:nil];
	[self.panel orderOut:nil];
	ArcModShowUpdateReady(self.version, ^{ dispatch_async(dispatch_get_main_queue(), ^{ [gUpdate restart:nil]; }); });
}
- (void)restart:(__unused id)sender {
	[NSFileManager.defaultManager removeItemAtPath:self.laterFile error:NULL];
	[NSApp terminate:nil];
}

- (void)showReady {
	self.label.stringValue = @"The update is ready. Your tabs come back.";
	[self.bar stopAnimation:nil];
	self.bar.hidden = YES;
	self.laterButton.hidden = NO;
	self.cancelButton.title = @"Restart Now";
	self.cancelButton.keyEquivalent = @"\r";
	self.cancelButton.action = @selector(restart:);
}

// What the installer is at: the last line that isn't curl's progress, and how far that download is.
- (void)showProgress:(NSString *)text {
	NSString *doing = nil;
	double part = -1;
	for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\r\n"]]) {
		if ([line hasPrefix:@"Downloading "]) { doing = line; part = 0; }
		else if ([line hasPrefix:@"Using the ArcMod"]) { doing = nil; part = -1; }
		else if (part >= 0 && [line hasSuffix:@"%"])
			part = [[line stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"#=-O% "]] doubleValue];
	}
	BOOL loading = doing && part < 100;
	self.label.stringValue = loading ? doing : text.length ? @"Checking and preparing the update\u2026" : @"Downloading the update\u2026";
	BOOL known = loading && part > 0;
	if (self.bar.indeterminate == known) {
		self.bar.indeterminate = !known;
		if (!known) [self.bar startAnimation:nil];
	}
	if (known) self.bar.doubleValue = part;
}

// The installer stops what it's doing, removes what it downloaded and ends. The installed ArcMod isn't touched before
// ArcMod has quit. The panel stays until the installer is gone, so a cancelled update can't still be running.
- (void)cancel:(__unused id)sender {
	self.cancelled = YES;
	self.cancelButton.enabled = NO;
	self.label.stringValue = @"Cancelling…";
	kill(self.installer, SIGTERM);
}

// The installer reports failures itself (an alert), and gives up if ArcMod stays open for 10 minutes. If quitting is
// cancelled (Arc asks about downloads in progress), the panel says what's left, and the installer still waits.
- (void)check:(NSTimer *)timer {
	NSString *text = [NSString stringWithContentsOfFile:self.log encoding:NSUTF8StringEncoding error:nil] ?: @"";
	BOOL ended = kill(self.installer, 0) != 0 && errno == ESRCH;
	// Its alert keeps a failed installer running until it's closed, so don't wait for that.
	if (ended || [text containsString:@"ARCMOD-UPDATE-FAILED"]) {
		ArcModLog(@"update: the installer %@%@", ended ? @"ended" : @"failed", self.cancelled ? @" after Cancel" : @"");
		[timer invalidate];
		[NSFileManager.defaultManager removeItemAtPath:self.laterFile error:NULL];
		BOOL watched = self.panel.visible;
		[self.panel close];
		gUpdate = nil;
		// A quiet installer shows no alert. Someone who opened its window meanwhile gets this one; otherwise tomorrow's check tries again.
		if (self.quiet && watched && !self.cancelled) ArcModAlert(@"ArcMod couldn't update", @"Nothing was changed. Try again from Settings \u2192 ArcMod.");
		return;
	}
	if (self.cancelled || self.askedToQuit) return;
	if (![text containsString:@"ARCMOD-UPDATE-READY"]) { [self showProgress:text]; return; }
	self.askedToQuit = YES;
	if (self.canWait) {
		if (self.quiet) {
			ArcModLog(@"update: ready, and goes in when ArcMod is quit");
			ArcModShowUpdateReady(self.version, ^{ dispatch_async(dispatch_get_main_queue(), ^{ [gUpdate restart:nil]; }); });
		}
		if (self.quiet && !self.panel) return;
		[self showReady];
		if (!self.quiet || self.panel.visible) [self.panel makeKeyAndOrderFront:nil];
		return;
	}
	self.label.stringValue = @"Quit ArcMod to finish the update.";
	[self.bar stopAnimation:nil];
	self.bar.hidden = YES;
	[NSApp terminate:nil];
}
@end

// What's new, in the alert itself.
static NSView *ArcModNotesView(NSString *notes) {
	if (!notes.length) return nil;
	NSScrollView *scroll = [NSTextView scrollableTextView];
	scroll.frame = NSMakeRect(0, 0, 420, 170);
	scroll.borderType = NSBezelBorder;
	NSTextView *text = scroll.documentView;
	text.editable = NO;
	text.font = [NSFont systemFontOfSize:12];
	text.textContainerInset = NSMakeSize(6, 8);
	text.string = notes;
	return scroll;
}

// Upstream's ArcMod alone takes the tweaks out, and they may not work with it before they've been tested with it. Waiting is the default.
static BOOL ArcModGoAheadWithoutTweaks(ArcModReleaseSource *source) {
	if (source != ArcModBaseSource() || !ArcModTweaksSource()) return YES;
	return ArcModGoesWithoutTweaks(source.available, ^NSModalResponse(NSAlert *alert) { return [alert runModal]; });
}

// Starts the installer in the app. Returns what went wrong, or nil.
static NSString *ArcModRunInstaller(ArcModReleaseSource *source, NSString *installer, BOOL quiet) {
	NSString *log = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"arcmod-update-%@.log", NSUUID.UUID.UUIDString]];
	NSTask *task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
	// Detached, so it outlives ArcMod. The shell answers with the installer's process ID, which Cancel needs.
	task.arguments = @[@"-c", @"nohup /bin/bash \"$0\" > \"$1\" 2>&1 & echo $!", installer, log];
	NSPipe *started = [NSPipe pipe];
	task.standardOutput = started;
	NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
	environment[@"ARCMOD_UPDATE_PID"] = [NSString stringWithFormat:@"%d", getpid()];
	environment[@"ARCMOD_TAG"] = source.available;
	environment[@"ARCMOD_LATER"] = [log stringByAppendingString:@".later"];
	environment[@"ARCMOD_APP"] = NSBundle.mainBundle.bundlePath;
	if (quiet) environment[@"ARCMOD_QUIET"] = @"1"; // no alerts: the next daily check tries again
	[environment removeObjectForKey:@"DYLD_INSERT_LIBRARIES"];
	task.environment = environment;
	NSError *error = nil;
	if (![task launchAndReturnError:&error]) {
		return error.localizedDescription ?: @"The installer didn't start.";
	}
	NSData *answer = [started.fileHandleForReading readDataToEndOfFile];
	pid_t installerID = [[NSString alloc] initWithData:answer encoding:NSUTF8StringEncoding].intValue;
	if (installerID <= 1) { // kill() takes 0 and negative numbers for whole groups of processes
		return @"The installer didn't start.";
	}
	// Quits once the download is checked: the installer waits for this process to end.
	gUpdate = [ArcModUpdateRun new];
	gUpdate.installer = installerID;
	gUpdate.log = log;
	gUpdate.version = source.available;
	gUpdate.canWait = source == ArcModTweaksSource();
	gUpdate.quiet = quiet;
	[gUpdate start];
	return nil;
}

// After the daily check, for those who turned it on: the update is downloaded, checked and prepared, and takes ArcMod's place when it's quit.
static void ArcModInstallInBackground(void) {
	ArcModReleaseSource *source = ArcModTweaksSource();
	if (gUpdate || !source.available || !ArcModInstallsByItself() || ArcModSavesData()) return;
	NSString *problem = ArcModRunInstaller(source, [NSBundle.mainBundle pathForResource:source.installerName ofType:@"sh"], YES);
	ArcModLog(@"update: getting %@ in the background%@", source.available, problem ? @" failed to start" : @"");
}

static void ArcModInstallUpdate(ArcModReleaseSource *source) {
	if (gUpdate) { [gUpdate show]; return; }
	NSString *version = source.available;
	NSURL *updateURL = source.availablePage;
	if (!version) return;
	if (source.way != ArcModUpdateInstalls) {
		NSAlert *news = [NSAlert new];
		news.messageText = [NSString stringWithFormat:@"%@ %@ is out", source.name, version];
		news.informativeText = source.way == ArcModUpdateWaits
			? [NSString stringWithFormat:@"You have %@. Wait for Arc Mod Mod\u2019s next release, which brings it once the tweaks have been tested with it. Installing ArcMod by itself takes the tweaks out and could break some of them.", source.version ?: @"an older one"]
			: @"This copy was built on this Mac, so it isn't updated by itself. The release page has the new version.";
		news.accessoryView = ArcModNotesView(source.notes);
		[news addButtonWithTitle:@"OK"];
		// What's new is right here. That page has upstream's app, which would take Arc Mod Mod out, so the warnings come first.
		BOOL upstreams = source.way == ArcModUpdateWaits;
		[news addButtonWithTitle:upstreams ? @"Get It Without Arc Mod Mod\u2026" : @"Release Notes"];
		if ([news runModal] == NSAlertSecondButtonReturn && (!upstreams || ArcModGoAheadWithoutTweaks(source))) [NSWorkspace.sharedWorkspace openURL:updateURL ?: source.latestPage];
		return;
	}
	if (!ArcModGoAheadWithoutTweaks(source)) return;
	NSString *repository = source == ArcModBaseSource() ? ArcModRepositoryPath() : nil;
	if (!repository) {
		// The installer in the app downloads the release and checks its SHA-256 while ArcMod stays open, then waits for
		// ArcMod to quit, swaps the app (the old one goes to the Trash) and opens the new one. Windows and tabs come back.
		NSString *installer = [NSBundle.mainBundle pathForResource:source.installerName ofType:@"sh"];
		NSAlert *alert = ArcModNewAlert([NSString stringWithFormat:@"Update %@ to %@?", source.name, version], installer
			? @"ArcMod downloads the update while you keep browsing, then closes and opens again with it. Your windows and tabs come back.\n\n"
				@"macOS then asks again to let ArcMod use \"Arc Safe Storage\": choose Always Allow."
			: source == ArcModTweaksSource() ? @"The release page has the command that installs it." : @"Download the latest ArcMod DMG and replace ArcMod in Applications.");
		if (source.localTweaks)
			alert.informativeText = [alert.informativeText stringByAppendingString:@"\n\nThis build has your own tweaks, which the update takes out. Run tools/update-dylib.ts afterwards to put them back."];
		alert.accessoryView = ArcModNotesView(source.notes);
		[alert addButtonWithTitle:installer ? @"Update" : @"Download"];
		[alert addButtonWithTitle:@"Release Notes"];
		[alert addButtonWithTitle:@"Later"];
		if (source == ArcModTweaksSource() && ArcModCanInstallByItself()) {
			alert.showsSuppressionButton = YES;
			alert.suppressionButton.title = @"Install updates by themselves from now on, when I quit ArcMod";
			alert.suppressionButton.state = ArcModInstallsByItself() ? NSControlStateValueOn : NSControlStateValueOff;
		}
		NSModalResponse choice = [alert runModal];
		if (choice == NSAlertFirstButtonReturn && alert.showsSuppressionButton) {
			[NSUserDefaults.standardUserDefaults setBool:alert.suppressionButton.state == NSControlStateValueOn forKey:ArcModInstallUpdatesKey];
			ArcModRefreshSettingsPane();
		}
		if (choice == NSAlertSecondButtonReturn || (choice == NSAlertFirstButtonReturn && !installer))
			[NSWorkspace.sharedWorkspace openURL:updateURL ?: source.latestPage];
		if (choice != NSAlertFirstButtonReturn || !installer) return;
		NSString *problem = ArcModRunInstaller(source, installer, NO);
		if (problem) ArcModAlert(@"Couldn't start the update", problem);
		return;
	}
	NSAlert *alert = ArcModNewAlert([NSString stringWithFormat:@"Update %@ to %@?", source.name, version],
		[NSString stringWithFormat:@"Terminal updates the source in %@ and builds the new ArcMod while you keep browsing. "
			@"Then it asks ArcMod to quit and reopens it. It takes about a minute.", repository]);
	[alert addButtonWithTitle:@"Update"];
	[alert addButtonWithTitle:@"Release Notes"];
	[alert addButtonWithTitle:@"Later"];
	NSModalResponse choice = [alert runModal];
	if (choice == NSAlertSecondButtonReturn && updateURL) [NSWorkspace.sharedWorkspace openURL:updateURL];
	if (choice != NSAlertFirstButtonReturn) return;
	NSString *command = [NSString stringWithFormat:@"bun tools/update.ts --quit-arcmod --relaunch --app %@", ArcModShellQuoted(NSBundle.mainBundle.bundlePath)];
	ArcModRunInTerminal(repository, command, @"arcmod-update");
}

// The import replaces ArcMod's profile while ArcMod and Arc are closed, so its window is a small app of its own
// (mods/import/ImportWindow.swift) that asks both to quit and opens ArcMod again at the end.
static void ArcModImportFromArc(void) {
	// Asking for the import answers the first-launch offer too, so it can't come up while ArcMod closes for it.
	ArcModImportOfferDone();
	if (!ArcModIsEverydayBuild()) return;
	ArcModOpenImportWindow(@"arc");
}

// On the first launch of a new install, show the welcome once, which ends with the import: a fresh ArcMod is empty, and the
// menu item is easy to miss. "New" is decided before anything creates ArcMod's data folder (ArcModInit) and kept as ArcModImportPending
// until the offer shows, so quitting early only moves it to the next launch. The first Arc Mod Mod on top of upstream's ArcMod
// shows it once too: upstream's has already noted its own offer under the same name by then. Test builds can't import (they use
// Chromium's test key), so they show it only when a live test asks with ArcModOfferImportInTests, with its import
// buttons off.
static NSString *const ArcModImportOfferedKey = @"ArcModImportOffered";
static NSString *const ArcModImportPendingKey = @"ArcModImportPending";
static NSString *const ArcModWelcomeOverDataKey = @"ArcModWelcomeOverData"; // the pending one is for a copy that's in use already
static BOOL gOfferImport, gOfferOverData;
static BOOL gQuitting;
static NSAlert *gSheet; // ArcModShowSheet's, while it's open

static void ArcModWithdrawSheet(void) {
	NSWindow *sheet = gSheet.window;
	[sheet.sheetParent endSheet:sheet returnCode:NSModalResponseAbort];
}

static void ArcModImportOfferDone(void) {
	gOfferImport = NO;
	ArcModWithdrawSheet(); // Import from Arc… was chosen in the menu
	[NSUserDefaults.standardUserDefaults setBool:YES forKey:ArcModImportOfferedKey];
	[NSUserDefaults.standardUserDefaults removeObjectForKey:ArcModImportPendingKey];
	[NSUserDefaults.standardUserDefaults removeObjectForKey:ArcModWelcomeOverDataKey];
}

static void ArcModNoteNewInstall(void) {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	BOOL test = [defaults boolForKey:@"ArcModOfferImportInTests"];
	if ((!ArcModIsEverydayBuild() && !test) || ArcModAgentSession().length) return;
	if ([defaults boolForKey:ArcModImportPendingKey]) {
		gOfferImport = YES;
		gOfferOverData = [defaults boolForKey:ArcModWelcomeOverDataKey];
		return;
	}
	// ArcModInstallUpdateCard, which comes after this, notes the version that ran.
	BOOL firstTweaks = ArcModIsEverydayBuild() && [NSBundle.mainBundle objectForInfoDictionaryKey:@"ArcModAddonVersion"] && ![defaults objectForKey:ArcModSeenVersionKey];
	NSFileManager *files = NSFileManager.defaultManager;
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *mine = [support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]];
	BOOL fresh = ![files fileExistsAtPath:[mine stringByAppendingPathComponent:@"User Data"]] &&
		![files fileExistsAtPath:[mine stringByAppendingPathComponent:@"StorableSidebar.json"]];
	ArcModWelcome welcome = ArcModWelcomeFor([defaults boolForKey:ArcModImportOfferedKey], fresh, firstTweaks);
	gOfferImport = welcome != ArcModWelcomeNone;
	gOfferOverData = welcome == ArcModWelcomeOverData;
	[defaults setBool:YES forKey:gOfferImport ? ArcModImportPendingKey : ArcModImportOfferedKey];
	if (gOfferOverData) [defaults setBool:YES forKey:ArcModWelcomeOverDataKey];
}

// Arc answers "later" to quitting while downloads run and while its engine shuts down, and may still call it off. Known
// before the app ends, so no sheet of ArcMod's flashes up on the way out.
typedef NSApplicationTerminateReply (*ShouldTerminateIMP)(id, SEL, NSApplication *);
typedef void (*ReplyToTerminateIMP)(id, SEL, BOOL);
static ShouldTerminateIMP gOriginalShouldTerminate;
static ReplyToTerminateIMP gOriginalReplyToTerminate;

static NSApplicationTerminateReply ArcModShouldTerminate(id self, SEL command, NSApplication *app) {
	gQuitting = YES;
	NSApplicationTerminateReply reply = gOriginalShouldTerminate(self, command, app);
	if (reply == NSTerminateCancel) gQuitting = NO;
	return reply;
}

static void ArcModReplyToTerminate(id self, SEL command, BOOL quit) {
	gQuitting = quit;
	gOriginalReplyToTerminate(self, command, quit);
}

static void ArcModWatchQuitting(void) {
	if (gOriginalShouldTerminate) return;
	gOriginalShouldTerminate = (ShouldTerminateIMP)ArcModReplaceMethod([(id)NSApp.delegate class], @selector(applicationShouldTerminate:), (IMP)ArcModShouldTerminate);
	gOriginalReplyToTerminate = (ReplyToTerminateIMP)ArcModReplaceMethod(NSApp.class, @selector(replyToApplicationShouldTerminate:), (IMP)ArcModReplyToTerminate);
}

// An open or save panel that waits behind another sheet isn't in the window's list of sheets, so ArcMod's sheet has to
// make way before the panel opens.
typedef void (*BeginPanelIMP)(id, SEL, NSWindow *, id);
static BeginPanelIMP gOriginalBeginSavePanel, gOriginalBeginOpenPanel;

static void ArcModMakeWayForPanel(NSWindow *window) {
	if (gSheet && window.attachedSheet == gSheet.window) ArcModWithdrawSheet();
}

static void ArcModBeginSavePanel(id self, SEL command, NSWindow *window, id handler) {
	ArcModMakeWayForPanel(window);
	gOriginalBeginSavePanel(self, command, window, handler);
}

static void ArcModBeginOpenPanel(id self, SEL command, NSWindow *window, id handler) {
	ArcModMakeWayForPanel(window);
	gOriginalBeginOpenPanel(self, command, window, handler);
}

static void ArcModWatchPanels(void) {
	if (gOriginalBeginSavePanel) return;
	SEL begin = @selector(beginSheetModalForWindow:completionHandler:);
	// First the open panel, a subclass that may or may not have a method of its own.
	gOriginalBeginOpenPanel = (BeginPanelIMP)ArcModReplaceMethod(NSOpenPanel.class, begin, (IMP)ArcModBeginOpenPanel);
	gOriginalBeginSavePanel = (BeginPanelIMP)ArcModReplaceMethod(NSSavePanel.class, begin, (IMP)ArcModBeginSavePanel);
}

// The front window that isn't incognito, as Arc tells AppleScript. One that Arc doesn't list counts as incognito.
static NSWindow *ArcModWindowForSheet(void) {
	SEL list = NSSelectorFromString(@"appleScriptWindows"), incognito = NSSelectorFromString(@"isIncognito");
	Ivar shown = class_getInstanceVariable(NSClassFromString(@"AppleScriptWindowWrapper"), "browserWindow");
	if (!shown || ![NSApp.delegate respondsToSelector:list]) return nil;
	NSMutableArray<NSWindow *> *ordinary = [NSMutableArray new];
	for (id item in ((NSArray *(*)(id, SEL))objc_msgSend)(NSApp.delegate, list)) {
		NSWindow *window = object_getIvar(item, shown);
		if (window && window.alphaValue > 0 /* not behind Curtain.m */ && !((BOOL (*)(id, SEL))objc_msgSend)(item, incognito)) [ordinary addObject:window];
	}
	for (NSWindow *window in NSApp.orderedWindows)
		if (window.visible && [NSStringFromClass(window.class) isEqualToString:@"Arc.BrowserWindow"] && [ordinary containsObject:window]) return window;
	return nil;
}

// Shows ArcMod's own alert on a browser window without another sheet, so the rest of ArcMod goes on, Quit included. NO when
// there's no such window now, or ArcMod is quitting. The handler gets NSModalResponseAbort when the alert had to make way.
static BOOL ArcModShowSheet(NSAlert *(^make)(void), void (^answered)(NSModalResponse)) {
	ArcModWatchQuitting();
	NSWindow *window = gQuitting || gSheet || NSApp.modalWindow ? nil : ArcModWindowForSheet();
	if (!window || window.attachedSheet) return NO;
	NSAlert *alert = make();
	gSheet = alert;
	ArcModWatchPanels();
	// A window shows its sheets one after another, so Arc's question about quitting would wait out of sight behind this one,
	// and Quit would seem to do nothing. ArcMod's makes way for any other sheet. There are several ways to open one, but
	// apart from the panels above they're all in the window's list while they wait. In the common modes, since AppKit waits
	// in a mode of its own when Arc answers "later" to quitting.
	NSTimer *others = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *timer) {
		if (window.sheets.count > 1) ArcModWithdrawSheet();
	}];
	[NSRunLoop.mainRunLoop addTimer:others forMode:NSRunLoopCommonModes];
	// If the window closes, AppKit doesn't call the handler below: that's no answer. The timer has to end here then, or it
	// would go on and keep the closed window.
	id closing = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:window queue:nil
		usingBlock:^(__unused NSNotification *note) { [others invalidate]; if (gSheet == alert) gSheet = nil; }];
	[alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse answer) {
		[others invalidate];
		[NSNotificationCenter.defaultCenter removeObserver:closing];
		gSheet = nil;
		answered(answer);
	}];
	return YES;
}

// The importer needs the data ArcMod writes on its first launch (its sidebar), so wait for that and for a browser window. On a
// new install macOS first asks about "Arc Safe Storage", and nothing opens until that's answered, so this waits for up to half an
// hour. Otherwise the offer waits for the next launch. Never while ArcMod is quitting.
// The browser window stays invisible meanwhile (Curtain.m), so the welcome is the first thing to be seen.
static void ArcModOfferImport(int triesLeft) {
	ArcModWatchQuitting();
	if (!gOfferImport || gQuitting) return ArcModCurtainOpen(NO);
	static int seen;
	if (NSApp.modalWindow) ArcModCurtainOpen(NO); // what a dialog is about should be there too
	else ArcModCurtainKeep();
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	NSString *sidebar = [[support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]] stringByAppendingPathComponent:@"StorableSidebar.json"];
	BOOL window = NO;
	for (NSWindow *candidate in NSApp.windows)
		window |= candidate.visible && [NSStringFromClass(candidate.class) isEqualToString:@"Arc.BrowserWindow"];
	seen = window ? seen + 1 : 0;
	// Arc gets a second to finish its window.
	if (![NSFileManager.defaultManager fileExistsAtPath:sidebar] || seen < 10 || NSApp.modalWindow) {
		if (triesLeft > 0)
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ ArcModOfferImport(triesLeft - 1); });
		else ArcModCurtainOpen(NO), ArcModLog(@"welcome: left for the next launch (%@, %@)", window ? @"a window" : @"no window", NSApp.modalWindow ? @"a dialog is open" : @"no dialog");
		return;
	}
	// Over data that's there already it's like Play Again: only what's changed in it counts.
	BOOL shown = ArcModShowOnboarding(ArcModIsEverydayBuild(), gOfferOverData);
	ArcModCurtainOpen(shown);
	if (shown) ArcModImportOfferDone();
	else ArcModLog(@"welcome: it couldn't be opened, so it's left for the next launch");
}

#pragma mark - Without the Keychain's key

// Arc's app has an alert for an engine that can't decrypt, but it only lets people quit, and those who always refuse the key
// go on without their logins. So the engine still tells Arc that encryption is there, and ArcMod shows its own alert.
static void ArcModTellAboutLogins(NSString *message, NSString *information) {
	if (ArcModShowSheet(^{
		NSAlert *alert = ArcModNewAlert(message, information);
		alert.alertStyle = NSAlertStyleCritical; // as Arc's
		[alert addButtonWithTitle:@"Quit ArcMod"].keyEquivalent = @""; // it comes down by itself, maybe while someone types an address
		NSButton *goOn = [alert addButtonWithTitle:@"Continue"];
		goOn.keyEquivalent = @"\e";
		alert.window.initialFirstResponder = goOn; // with macOS's keyboard navigation on, Space presses the button in focus
		return alert;
	}, ^(NSModalResponse answer) {
		if (answer == NSAlertFirstButtonReturn) [NSApp terminate:nil];
		else if (answer != NSAlertSecondButtonReturn) // another sheet came
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ArcModTellAboutLogins(message, information); });
	})) return;
	// Only a Little Arc or an incognito window may be open for a long time.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ArcModTellAboutLogins(message, information); });
}

// The engine says on the main thread when it didn't get its key. One that deletes the logins then never says so.
static void ArcModWatchKey(void) {
	__block BOOL told = NO; // the engine may ask for its key more than once
	[NSNotificationCenter.defaultCenter addObserverForName:@"ArcModKeyUnavailable" object:nil queue:nil usingBlock:^(NSNotification *note) {
		if (told) return;
		told = YES;
		int error = [note.userInfo[@"error"] intValue]; // 0: there was no key, and a new one couldn't be saved
		BOOL locked = [note.userInfo[@"locked"] boolValue];
		BOOL refused = error == errSecAuthFailed || error == errSecUserCanceled;
		ArcModLog(@"started without its Keychain key: %@ (%d)", !error ? @"no key saved" : locked ? @"the Keychain is locked" : refused ? @"not allowed" : @"the Keychain has a problem", error);
		if (!(ArcModUsesKeychain() && !ArcModAgentSession().length) && ![NSUserDefaults.standardUserDefaults boolForKey:@"ArcModTellAboutLoginsInTests"]) return;
		if (!error) ArcModTellAboutLogins(@"ArcMod couldn't save its key in your Keychain", @"Without it, logins from this session won't be kept after you quit. Quit ArcMod, open it again, and enter your Mac's password if macOS asks.");
		else ArcModTellAboutLogins(@"ArcMod couldn't load your saved logins", locked
			? @"They're still there, but your Keychain is locked, so you're signed out for now. Quit ArcMod, open it again, and enter your Mac's password when macOS asks."
			: refused ? @"They're still there, but ArcMod wasn't allowed to read them, so you're signed out for now. Quit ArcMod, open it again, and choose Always Allow when macOS asks about \"Arc Safe Storage\"."
			: @"ArcMod couldn't get its key from your Keychain, so you're signed out for now. Quit ArcMod and open it again."); // maybe the key is gone, and the logins with it
	}];
}

#pragma mark - Settings → ArcMod

// Arc's Settings window is the open-source Settings package (sindresorhus/Settings) built into Arc. ArcMod adds
// a last toolbar item, "arcmod". Choosing it shows Arc's General pane through General's own toolbar action (so
// the package's state stays consistent), hides General's view and lays ArcMod's pane over it at the same size.
// Choosing any Arc pane, or Arc opening Settings on a specific pane, removes ArcMod's pane and shows General's
// view again. Arc's toolbar item builder traps on an identifier it doesn't know, so "arcmod" never reaches it.
static NSString *const ArcModSettingsItem = @"arcmod";
static BOOL gPickingOwnPane; // General's action is being sent for ArcMod's pane, not for General itself
static NSView *gSettingsPane;                    // ArcMod's pane while it's shown
static NSMutableArray<NSView *> *gSettingsHidden; // Arc's views hidden under it

static void ArcModHideSettingsPane(void) {
	ArcModCloseMemberPage();
	[gSettingsPane removeFromSuperview];
	gSettingsPane = nil;
	for (NSView *view in gSettingsHidden) view.hidden = NO; // always, even if the package detached them meanwhile
	gSettingsHidden = nil;
}

@interface ArcModFlippedView : NSView
@end
@implementation ArcModFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface ArcModSettingsTarget : NSObject
@property (nonatomic, weak) NSTextField *nameField;
- (void)showPane:(id)sender;
@end

static ArcModSettingsTarget *gSettingsTarget;

static NSTextField *ArcModSettingsLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
	NSTextField *label = [NSTextField wrappingLabelWithString:text];
	label.font = [NSFont systemFontOfSize:size weight:weight];
	label.textColor = color;
	label.selectable = NO;
	return label;
}

// A row like Arc's own panes: a title (and an optional detail) on the left, its control on the right.
static NSView *ArcModSettingsRow(NSString *title, NSString *detail, NSView *control) {
	NSStackView *text = [NSStackView stackViewWithViews:@[ArcModSettingsLabel(title, 13, NSFontWeightRegular, NSColor.labelColor)]];
	text.orientation = NSUserInterfaceLayoutOrientationVertical;
	text.alignment = NSLayoutAttributeLeading;
	text.spacing = 4;
	if (detail) [text addArrangedSubview:ArcModSettingsLabel(detail, 11, NSFontWeightRegular, NSColor.secondaryLabelColor)];
	NSStackView *row = [NSStackView stackViewWithViews:@[text, control]];
	row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
	row.alignment = NSLayoutAttributeCenterY;
	row.distribution = NSStackViewDistributionFill; // the text takes the free width, the control sits at the right edge
	row.spacing = 16;
	row.translatesAutoresizingMaskIntoConstraints = NO;
	[text setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[control setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
	[control setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

	// Wrap in a container with explicit padding constraints so AppKit never collapses vertical padding.
	NSView *container = [NSView new];
	container.translatesAutoresizingMaskIntoConstraints = NO;
	[container addSubview:row];
	[NSLayoutConstraint activateConstraints:@[
		[row.topAnchor constraintEqualToAnchor:container.topAnchor constant:12],
		[row.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-12],
		[row.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16],
		[row.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16],
	]];
	return container;
}

// Something to know about the rows around it: no control, and a small sign in front.
static NSView *ArcModSettingsNote(NSString *title, NSString *detail) {
	NSImageView *sign = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:nil]];
	sign.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
	sign.contentTintColor = NSColor.secondaryLabelColor;
	NSTextField *name = ArcModSettingsLabel(title, 13, NSFontWeightRegular, NSColor.labelColor), *more = ArcModSettingsLabel(detail, 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
	NSView *row = [NSView new];
	for (NSView *view in @[row, sign, name, more]) view.translatesAutoresizingMaskIntoConstraints = NO;
	for (NSView *view in @[sign, name, more]) [row addSubview:view];
	[NSLayoutConstraint activateConstraints:@[
		[sign.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
		[sign.widthAnchor constraintEqualToConstant:16],
		[sign.centerYAnchor constraintEqualToAnchor:name.firstBaselineAnchor constant:-4.5],
		[name.topAnchor constraintEqualToAnchor:row.topAnchor constant:12],
		[name.leadingAnchor constraintEqualToAnchor:sign.trailingAnchor constant:8],
		[name.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
		[more.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:4],
		[more.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
		[more.trailingAnchor constraintEqualToAnchor:name.trailingAnchor],
		[more.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-12],
	]];
	return row;
}

// Rows in a rounded group with separators, like Arc's grouped settings.
static NSView *ArcModSettingsGroup(NSArray<NSView *> *rows) {
	NSStackView *stack = [NSStackView new];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical;
	stack.spacing = 0;
	for (NSView *row in rows) {
		if (stack.arrangedSubviews.count) {
			NSBox *line = [NSBox new];
			line.boxType = NSBoxSeparator;
			[stack addArrangedSubview:line];
			[line.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-32].active = YES;
		}
		[stack addArrangedSubview:row];
		[row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
	}
	NSBox *box = [NSBox new];
	box.boxType = NSBoxCustom;
	box.titlePosition = NSNoTitle;
	box.cornerRadius = 8;
	box.borderColor = NSColor.separatorColor;
	box.fillColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
		BOOL dark = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua;
		return dark ? [NSColor colorWithWhite:1 alpha:0.04] : [NSColor colorWithWhite:0 alpha:0.03];
	}];
	box.contentViewMargins = NSZeroSize;
	box.contentView = stack;
	return box;
}

static NSSwitch *ArcModSettingsSwitch(BOOL on, SEL action, BOOL enabled) {
	NSSwitch *control = [NSSwitch new];
	control.state = on ? NSControlStateValueOn : NSControlStateValueOff;
	control.target = gSettingsTarget;
	control.action = action;
	control.enabled = enabled;
	return control;
}

// Which engine plays DRM video and music. Its own setting, whatever the switch for WebKit says.
static NSPopUpButton *ArcModProtectedVideoChoice(void) {
	NSPopUpButton *choice = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
	[choice addItemsWithTitles:@[@"Try Chromium First", @"Use WebKit"]];
	[choice selectItemAtIndex:ArcModFairPlayOn() && ArcModFairPlayAvailable() ? 0 : 1];
	choice.target = gSettingsTarget;
	choice.action = @selector(setFairPlay:);
	choice.enabled = ArcModFairPlayAvailable();
	return choice;
}
static NSPopUpButton *ArcModLowDataChoice(void) {
	NSPopUpButton *choice = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
	[choice addItemsWithTitles:@[@"Off", @"Low", @"Ultra low"]];
	[choice selectItemAtIndex:ArcModCurrentDataLevel()];
	choice.target = gSettingsTarget;
	choice.action = @selector(setLowData:);
	choice.enabled = ArcModLowDataAvailable();
	return choice;
}
static NSButton *ArcModSettingsButton(NSString *title, SEL action, BOOL enabled) {
	NSButton *button = [NSButton buttonWithTitle:title target:gSettingsTarget action:action];
	button.enabled = enabled;
	return button;
}

// A banner like the ones on Arc's own panes: a flat color with a small, even wave along the bottom, and tools scattered
// where Max has its flowers.
@interface ArcModBannerView : NSView
@end

// Film grain, as in the art of Arc's own banners: gray noise, made once and always the same, that's laid over the color.
static NSImage *ArcModGrain(void) {
	static NSImage *grain;
	if (grain) return grain;
	const NSInteger side = 256;
	NSBitmapImageRep *noise = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:side pixelsHigh:side bitsPerSample:8 samplesPerPixel:1
		hasAlpha:NO isPlanar:NO colorSpaceName:NSCalibratedWhiteColorSpace bytesPerRow:side bitsPerPixel:8];
	unsigned char *bytes = noise.bitmapData;
	uint32_t random = 0x41524331;
	for (NSInteger i = 0; i < side * side; ++i) {
		// The middle of two throws, so most of it stays near gray.
		int sum = 0;
		for (int throw = 0; throw < 2; ++throw) {
			random ^= random << 13, random ^= random >> 17, random ^= random << 5;
			sum += random >> 24;
		}
		bytes[i] = (unsigned char)(sum / 2);
	}
	noise.size = NSMakeSize(side / 2, side / 2); // one grain for each pixel of a Retina screen
	grain = [[NSImage alloc] initWithSize:noise.size];
	[grain addRepresentation:noise];
	return grain;
}

@implementation ArcModBannerView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(__unused NSRect)dirtyRect {
	const CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds), swing = 2.5;
	// A whole number of waves, about 20 pt each like Arc's, so both ends meet the edges at the same height.
	const CGFloat wave = width / MAX(1, round(width / 20));
	NSBezierPath *shape = [NSBezierPath bezierPath];
	[shape moveToPoint:NSMakePoint(0, 0)];
	[shape lineToPoint:NSMakePoint(width, 0)];
	for (CGFloat x = width; x > 0; x -= 1) [shape lineToPoint:NSMakePoint(x, height - swing + swing * cos(2 * M_PI * x / wave))];
	[shape lineToPoint:NSMakePoint(0, height)];
	[shape closePath];
	[[NSColor colorWithSRGBRed:0.38 green:0.20 blue:0.78 alpha:1] setFill];
	[shape fill];
	[NSGraphicsContext saveGraphicsState];
	[shape addClip];
	NSImage *grain = ArcModGrain();
	for (CGFloat y = 0; y < height; y += grain.size.height)
		for (CGFloat x = 0; x < width; x += grain.size.width)
			[grain drawInRect:NSMakeRect(x, y, grain.size.width, grain.size.height) fromRect:NSZeroRect operation:NSCompositingOperationOverlay fraction:0.38];
	NSColor *accent = [NSColor colorWithSRGBRed:1.0 green:0.80 blue:0.42 alpha:1];
	const struct { CGFloat x, y, size, turn; __unsafe_unretained NSString *symbol; } tools[] = {
		{0.004, 0.10, 30, 20, @"gearshape.fill"}, {0.15, 0.62, 34, -18, @"wrench.adjustable.fill"}, {0.30, 0.15, 15, 12, @"gearshape.fill"},
		{0.65, 0.12, 23, 25, @"hammer.fill"}, {0.70, 0.60, 21, -12, @"gearshape.fill"}, {0.988, 0.68, 30, -25, @"screwdriver.fill"},
	};
	for (size_t i = 0; i < sizeof(tools) / sizeof(tools[0]); ++i) {
		NSImageSymbolConfiguration *style = [[NSImageSymbolConfiguration configurationWithPointSize:tools[i].size weight:NSFontWeightRegular]
			configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:accent]];
		NSImage *tool = [[NSImage imageWithSystemSymbolName:tools[i].symbol accessibilityDescription:nil] imageWithSymbolConfiguration:style];
		if (!tool) continue;
		[NSGraphicsContext saveGraphicsState];
		NSAffineTransform *place = [NSAffineTransform transform];
		[place translateXBy:width * tools[i].x yBy:height * tools[i].y];
		[place rotateByDegrees:tools[i].turn];
		[place concat];
		NSRect box = NSMakeRect(-tool.size.width / 2, -tool.size.height / 2, tool.size.width, tool.size.height);
		[tool drawInRect:box fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
		[NSGraphicsContext restoreGraphicsState];
	}
	NSFont *plain = [NSFont systemFontOfSize:40 weight:NSFontWeightBlack];
	NSFont *font = [NSFont fontWithDescriptor:[plain.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded] ?: plain.fontDescriptor size:40] ?: plain;
	NSDictionary *style = @{NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.whiteColor, NSKernAttributeName: @(-0.5)};
	NSSize size = [@"ArcMod" sizeWithAttributes:style];
	[@"ArcMod" drawAtPoint:NSMakePoint((width - size.width) / 2, (height - swing * 2 - size.height) / 2) withAttributes:style];
	[NSGraphicsContext restoreGraphicsState];
}
@end

// A row whose control is as wide as the group, under its text.
static NSView *ArcModSettingsTallRow(NSString *title, NSString *detail, NSView *control) {
	NSTextField *name = ArcModSettingsLabel(title, 13, NSFontWeightRegular, NSColor.labelColor);
	NSTextField *more = ArcModSettingsLabel(detail, 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
	NSView *row = [NSView new];
	row.translatesAutoresizingMaskIntoConstraints = NO;
	NSView *above = nil;
	for (NSView *view in @[name, more, control]) {
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[row addSubview:view];
		[NSLayoutConstraint activateConstraints:@[
			[view.topAnchor constraintEqualToAnchor:above ? above.bottomAnchor : row.topAnchor constant:view == control ? 10 : above ? 4 : 12],
			[view.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
			[view.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
		]];
		above = view;
	}
	[control.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-12].active = YES;
	return row;
}

static NSView *ArcModSettingsIntro(NSString *text) {
	NSTextField *label = ArcModSettingsLabel(text, 13, NSFontWeightRegular, NSColor.labelColor);
	return label;
}

static NSView *ArcModSettingsDivider(void) {
	NSBox *line = [NSBox new];
	line.boxType = NSBoxSeparator;
	return line;
}

// How a service plays: automatic, or one way picked by hand.
static NSView *ArcModServiceRow(NSString *service) {
	BOOL listed = [ArcModFairPlayServices() containsObject:service];
	ArcModServiceState *state = [ArcModLayers() stateOf:service fairPlay:listed safari:ArcModSafariStreamingOn()];
	NSString *way = state.layer == ArcModLayerFairPlay ? @"in Chromium, with FairPlay" : state.layer == ArcModLayerSafari ? @"in WebKit, with its own sign-in" : @"in Chromium";
	NSPopUpButton *menu = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
	menu.menu.autoenablesItems = NO;
	void (^add)(ArcModLayer, BOOL) = ^(ArcModLayer layer, BOOL enabled) {
		[menu addItemWithTitle:ArcModLayerTitle(layer)];
		menu.lastItem.tag = layer;
		menu.lastItem.enabled = enabled;
	};
	add(ArcModLayerNone, YES);
	add(ArcModLayerTab, YES);
	if (listed) add(ArcModLayerFairPlay, YES);
	add(ArcModLayerSafari, ArcModSafariStreamingOn());
	[menu selectItemWithTag:state.why == ArcModLayerPicked ? state.layer : ArcModLayerNone];
	menu.identifier = service;
	menu.target = gSettingsTarget;
	menu.action = @selector(pickLayer:);
	menu.enabled = ArcModSafariStreamingAvailable();
	menu.accessibilityLabel = ArcModServiceTitle(service);
	return ArcModSettingsRow(ArcModServiceTitle(service), [NSString stringWithFormat:@"Plays %@.%@", way, state.why == ArcModLayerRefused ? @" It didn\u2019t start playing in Chromium." : @""], menu);
}

static NSView *ArcModFairPlayNote(void) {
	return ArcModSettingsNote(@"FairPlay in Chromium is only for Netflix and Spotify", @"It\u2019s built into the engine for those two, and ArcMod can\u2019t add others. The other sites listed below open in WebKit, where your extensions don\u2019t run. To see if one plays in Chromium anyway, open it and choose View → Open This Site in Chromium.");
}

// In the sheet: each service, then a way to add others.
static NSArray<NSView *> *ArcModServiceRows(void) {
	NSMutableArray<NSView *> *rows = [NSMutableArray new];
	if (ArcModFairPlayAvailable()) [rows addObject:ArcModFairPlayNote()];
	for (NSString *service in ArcModSafariStreamingAvailable() ? ArcModLayers().services : @[]) [rows addObject:ArcModServiceRow(service)];
	NSStackView *buttons = [NSStackView stackViewWithViews:@[ArcModSettingsButton(@"Add a Site…", @selector(addStreamingSite:), ArcModSafariStreamingAvailable()),
		ArcModSettingsButton(@"Reset", @selector(resetStreamingSites:), ArcModSafariStreamingAvailable())]];
	buttons.spacing = 6;
	[rows addObject:ArcModSettingsRow(@"Other sites", @"They start in Chromium. If a video doesn\u2019t start there, ArcMod asks before it uses WebKit. Only some known services move by themselves. Reset puts every service back on Automatic.", buttons)];
	return rows;
}

@interface ArcModStreamingSheet : NSWindow
@property (nonatomic, strong) NSScrollView *list;
@end
static __weak ArcModStreamingSheet *gStreamingSheet;
@implementation ArcModStreamingSheet
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)done:(__unused id)sender { [self.sheetParent endSheet:self]; }
- (void)cancelOperation:(id)sender { [self done:sender]; }
// The rows as they are now. They stay where they were scrolled to.
- (void)fill {
	NSPoint seen = self.list.contentView.bounds.origin;
	NSView *group = ArcModSettingsGroup(ArcModServiceRows());
	group.translatesAutoresizingMaskIntoConstraints = NO;
	ArcModFlippedView *page = [ArcModFlippedView new];
	page.translatesAutoresizingMaskIntoConstraints = NO;
	[page addSubview:group];
	self.list.documentView = page;
	[NSLayoutConstraint activateConstraints:@[
		[page.topAnchor constraintEqualToAnchor:self.list.contentView.topAnchor], [page.leadingAnchor constraintEqualToAnchor:self.list.contentView.leadingAnchor],
		[page.widthAnchor constraintEqualToAnchor:self.list.contentView.widthAnchor],
		[group.topAnchor constraintEqualToAnchor:page.topAnchor], [group.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
		[group.leadingAnchor constraintEqualToAnchor:page.leadingAnchor], [group.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
	]];
	[self.contentView layoutSubtreeIfNeeded];
	[self.list.contentView scrollToPoint:[self.list.contentView constrainBoundsRect:(NSRect){seen, self.list.contentView.bounds.size}].origin];
	[self.list reflectScrolledClipView:self.list.contentView];
}
@end

static ArcModStreamingSheet *ArcModMakeStreamingSheet(void) {
	ArcModStreamingSheet *sheet = [[ArcModStreamingSheet alloc] initWithContentRect:NSMakeRect(0, 0, 580, 540) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	sheet.releasedWhenClosed = NO;
	sheet.title = @"Streaming Sites";
	NSTextField *title = ArcModSettingsLabel(@"Streaming Sites", 15, NSFontWeightSemibold, NSColor.labelColor);
	NSScrollView *list = sheet.list = [NSScrollView new];
	list.drawsBackground = NO;
	list.hasVerticalScroller = YES;
	list.autohidesScrollers = YES;
	list.scrollerStyle = NSScrollerStyleOverlay;
	NSButton *done = [NSButton buttonWithTitle:@"Done" target:sheet action:@selector(done:)];
	done.keyEquivalent = @"\r";
	NSView *content = sheet.contentView;
	for (NSView *view in @[title, list, done]) { view.translatesAutoresizingMaskIntoConstraints = NO; [content addSubview:view]; }
	[NSLayoutConstraint activateConstraints:@[
		[title.topAnchor constraintEqualToAnchor:content.topAnchor constant:20], [title.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
		[list.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:14], [list.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
		[list.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20], [list.widthAnchor constraintEqualToConstant:540], [list.heightAnchor constraintEqualToConstant:430],
		[done.topAnchor constraintEqualToAnchor:list.bottomAnchor constant:16], [done.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],
		[done.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20], [done.widthAnchor constraintGreaterThanOrEqualToConstant:72],
	]];
	[sheet setContentSize:content.fittingSize];
	[sheet fill];
	return sheet;
}

static NSView *ArcModCommandRow(void) {
	NSString *place = gCommandLinks.place.stringByAbbreviatingWithTildeInPath;
	NSString *detail = @"Lets Claude, Codex and you use this browser from Terminal, as arcmod or arc.";
	NSString *whyNot = ArcModWhyNoLinks();
	BOOL isOn = ArcModCommandOn() && !whyNot, needsPassword = gCommandLinks.state == ArcModCommandNeedsPassword;
	if (whyNot) detail = whyNot;
	else if (gCommandFailed && needsPassword) detail = [NSString stringWithFormat:@"That didn't work. The reason is in %@.", ArcModLogPath()];
	else if (gCommandLinks.state == ArcModCommandLinked) detail = [NSString stringWithFormat:@"Lets Claude, Codex and you use this browser from Terminal, as arcmod or arc. It's in %@.", place];
	else if (gCommandLinks.state == ArcModCommandLinkedOnce) detail = place ? [NSString stringWithFormat:@"Lets Claude, Codex and you use this browser from Terminal, as arcmod. The short name arc is taken by %@.", place] : @"Lets Claude, Codex and you use this browser from Terminal, as arcmod.";
	else if (gCommandLinks.state == ArcModCommandHidden) detail = [NSString stringWithFormat:@"It's in %@, but Terminal may not find it there. If so, add that folder to your shell's PATH and check again.", place];
	else if (gCommandLinks.state == ArcModCommandOther) detail = [NSString stringWithFormat:@"It opens the ArcMod at %@, which was here first.", place];
	else if (gCommandLinks.state == ArcModCommandTaken) detail = [NSString stringWithFormat:@"Another program at %@ has this name already. ArcMod left it alone.", place];
	else if (gCommandLinks.state == ArcModCommandStuck) detail = [NSString stringWithFormat:isOn ? @"%@ leads to something else, and ArcMod can't change that folder. Remove it there yourself." : @"It's still at %@, a folder that ArcMod can't change. Remove it there yourself.", place];
	else if (needsPassword) detail = isOn ? [NSString stringWithFormat:@"ArcMod needs your password to put it in %@.", place] : @"ArcMod needs your password to remove it.";
	NSSwitch *toggle = ArcModSettingsSwitch(isOn, @selector(setCommand:), !whyNot);
	toggle.accessibilityLabel = @"arcmod command";
	NSString *button = needsPassword ? (isOn ? @"Install…" : @"Remove…") : gCommandLinks.state == ArcModCommandHidden ? @"Check Again" : nil;
	if (!button) return ArcModSettingsRow(@"arcmod command", detail, toggle);
	NSStackView *controls = [NSStackView stackViewWithViews:@[ArcModSettingsButton(button, @selector(changeCommand:), YES), toggle]];
	controls.spacing = 6;
	return ArcModSettingsRow(@"arcmod command", detail, controls);
}

// One for each agent that's on this Mac.
static NSArray<NSView *> *ArcModSkillRows(void) {
	NSMutableArray<NSView *> *rows = [NSMutableArray new];
	for (NSDictionary<NSString *, id> *agent in ArcModSkillAgents()) {
		if (!ArcModHasAgent(ArcModSkillSigns(agent, ArcModLinksHome() ?: NSHomeDirectory()))) continue;
		NSString *key = agent[@"key"], *others = agent[@"others"], *place = [@"~" stringByAppendingPathComponent:agent[@"place"]], *skills = place.stringByDeletingLastPathComponent;
		NSInteger state = gSkills[key].integerValue; // 0: not looked at yet
		NSString *whyNot = ArcModWhyNoLinks();
		BOOL works = !whyNot && (!state || ArcModCommandWorks(gCommandLinks));
		NSString *detail = [NSString stringWithFormat:@"Tells %@ when and how to use this browser with arcmod.", agent[@"name"]];
		if (whyNot) detail = whyNot;
		else if (state == ArcModSkillFailed) detail = [NSString stringWithFormat:@"ArcMod can't change %@.", skills];
		else if (!works) detail = ArcModCommandOn() ? @"Needs the arcmod command, which isn't installed. The row above says why." : @"Needs the arcmod command, which is switched off.";
		else if (state == ArcModSkillTaken) detail = [NSString stringWithFormat:@"Something else is at %@ already. ArcMod left it alone.", place];
		else if (state == ArcModSkillLinked) detail = [NSString stringWithFormat:@"%@ It's in %@%@.", detail, skills, others ? [NSString stringWithFormat:@", which %@ and others read too", others] : @""];
		NSString *title = [NSString stringWithFormat:@"Skill for %@%@", agent[@"name"], others ? @" and others" : @""];
		NSSwitch *toggle = ArcModSettingsSwitch(works && ArcModSkillOn(key), @selector(setSkill:), works);
		toggle.identifier = key;
		toggle.accessibilityLabel = title;
		[rows addObject:ArcModSettingsRow(title, detail, toggle)];
	}
	return rows;
}

// What agents and other programs may do here, apart from Max's own switch for browser tools. The apps chosen with Always Allow in "Allow remote debugging?". The engine keeps the list, and only that question adds to it.
static NSView *ArcModAgentRows(void) {
	NSMutableArray<NSView *> *rows = [NSMutableArray new];
	[rows addObject:ArcModCommandRow()];
	[rows addObjectsFromArray:ArcModSkillRows()];
	Class engine = NSClassFromString(@"ArcWebContents");
	SEL allowed = NSSelectorFromString(@"arcmodAllowedAgents");
	NSArray<NSDictionary<NSString *, NSString *> *> *agents = [engine respondsToSelector:allowed] ? ((id (*)(id, SEL))objc_msgSend)(engine, allowed) : @[];
	for (NSDictionary<NSString *, NSString *> *agent in agents) {
		NSButton *remove = ArcModSettingsButton(@"Remove", @selector(removeAgent:), YES);
		remove.identifier = agent[@"id"];
		// Its cell is what VoiceOver reads.
		remove.cell.accessibilityLabel = [NSString stringWithFormat:@"Remove %@", agent[@"name"]];
		// The words of the engine's question. Without agent tools arcmod does nothing, whoever is allowed.
		NSString *detail = [agent[@"id"] isEqual:@"arcmod"]
			? @"This is for every program on this Mac that uses arcmod, until you remove it here. They can use everything you're signed in to, without asking. Removing it disconnects them."
			: [NSString stringWithFormat:@"Every %@ session, and every program it runs, can control this whole browser with your logins, without asking. Only arcmod has a permission of its own. Removing it disconnects them.", agent[@"name"]];
		[rows addObject:ArcModSettingsRow([NSString stringWithFormat:@"%@ is always allowed", agent[@"name"]], detail, remove)];
	}
	[rows addObject:ArcModSettingsRow(@"Let apps run JavaScript in tabs", @"AppleScript's execute javascript, for apps you've let control ArcMod. It can read and change any page you're signed in to.",
		ArcModSettingsSwitch(ArcModAppleScriptJavaScriptOn(), @selector(setAppleScriptJavaScript:), YES))];
	[rows addObject:ArcModSettingsRow(@"Developer menu", @"Arc\u2019s own hidden menu, from the next launch. Careful: some items crash Arc, reset it, or delete things.",
		ArcModSettingsSwitch([NSUserDefaults.standardUserDefaults boolForKey:ArcModDeveloperMenuKey], @selector(setDeveloperMenu:), YES))];
	return ArcModSettingsGroup(rows);
}

static NSView *ArcModBuildSettingsPane(void) {
	BOOL agent = ArcModAgentSession().length > 0;
	NSTextField *name = [NSTextField textFieldWithString:ArcModAppName()];
	name.placeholderString = @"ArcMod";
	name.target = gSettingsTarget;
	name.action = @selector(rename:);
	name.enabled = ArcModIsEverydayBuild();
	[name.widthAnchor constraintEqualToConstant:150].active = YES;
	gSettingsTarget.nameField = name;
	NSStackView *nameControl = [NSStackView stackViewWithViews:@[name, ArcModSettingsButton(@"Rename", @selector(rename:), ArcModIsEverydayBuild())]];
	nameControl.spacing = 6;
	NSMutableArray<NSView *> *versions = [NSMutableArray new];
	for (ArcModReleaseSource *source in ArcModUpdateSources())
		[versions addObject:ArcModSettingsRow(source.name, [source.version ?: @"Unknown version" stringByAppendingString:
			!ArcModTweaksSource() ? @"" : source == ArcModBaseSource() ? @". The browser itself. Comes with Arc Mod Mod\u2019s updates." : @". The one to update."],
			ArcModSettingsButton(source.action, source == ArcModBaseSource() ? @selector(update:) : @selector(updateTweaks:), ArcModChecksForUpdates()))];

	ArcModBannerView *banner = [ArcModBannerView new];
	banner.translatesAutoresizingMaskIntoConstraints = NO;
	[banner.heightAnchor constraintEqualToConstant:125].active = YES;

	NSStackView *cards = [NSStackView stackViewWithViews:@[
		ArcModSettingsIntro(@"ArcMod keeps Arc running locally without an account or cloud services. Customize how it looks, handles links, and plays protected media."),
		ArcModSettingsGroup(@[
			ArcModSettingsRow(@"Sidebar badge", @"Show \"ARC MOD\" in the sidebar.",
				ArcModSettingsSwitch(ArcModSidebarMarkerShown(), @selector(setSidebarMarker:), !agent)),
			ArcModSettingsRow(@"ArcMod menu", @"Show ArcMod in the menu bar. Everything in it is also here or in the View menu.",
				ArcModSettingsSwitch(ArcModMenuShown(), @selector(setMenuShown:), YES)),
			ArcModSettingsTallRow(@"App icon", gIconRefused ? @"macOS didn\u2019t let ArcMod change its own app, so your icon goes away when ArcMod is closed. Allow ArcMod in System Settings → Privacy & Security → App Management, then choose the icon again."
				: @"Use any picture. Arc\u2019s own icons are in Settings → Icon, and choosing one there replaces yours.",
				ArcModIconStrip(ArcModStoredAppIcon(), ^{ ArcModRefreshAppIcon(YES); })),
			ArcModSettingsRow(@"MOD badge on the app icon", @"Marks the icon, so you can tell ArcMod from Arc.",
				ArcModSettingsSwitch(ArcModIconBadgeShown(), @selector(setIconBadge:), YES)),
			ArcModSettingsRow(@"App name", @"Finder and the menu bar may show the old name until the next launch.", nameControl),
		]),
		ArcModSettingsDivider(),
		ArcModSettingsIntro(@"Control how Little Arc windows open and which sites open in Safari's engine, WebKit, instead of Chromium."),
		ArcModSettingsGroup(@[
			ArcModSettingsRow(@"Low data mode", @"For slow or metered connections. Low leaves out ads, trackers and web fonts, and videos wait for you. Ultra low leaves out pictures, video and sound too. Update checks and 5-Second Previews wait until it\u2019s off. The address bar keeps count of about how much you saved. Click it to load everything on a site.",
				ArcModLowDataChoice()),
			ArcModSettingsRow(@"Google accounts", @"Open Gemini, Gmail, Calendar and others with the account you choose, such as gemini.google.com/u/1.",
				ArcModSettingsButton(@"Choose\u2026", @selector(chooseGoogleAccounts:), YES)),
			ArcModSettingsRow(@"Single Little Arc window", @"A link replaces the page in Little Arc, unless you could lose something there. Links opened together each get their own.",
				ArcModSettingsSwitch(ArcModOneLittleArc(), @selector(setOneLittleArc:), !agent)),
			ArcModSettingsRow(@"Picture in picture when you switch windows", @"A video that\u2019s playing pops out when you go to another window or app, and goes back when you return.",
				ArcModSettingsSwitch(ArcModAutoPictureOn(), @selector(setAutoPicture:), YES)),
			ArcModSettingsRow(@"WebKit for some sites", !ArcModSafariStreamingAvailable()
				? @"Only needed on Arc Engine."
				: @"Lets sites open in Safari\u2019s engine. To swap any site, choose View → Open This Site in WebKit, or in Chromium. Extensions don\u2019t run in WebKit.",
				ArcModSettingsSwitch(ArcModSafariStreamingOn(), @selector(setSafariStreaming:), ArcModSafariStreamingAvailable())),
			ArcModSettingsRow(@"DRM video and music", !ArcModSafariStreamingAvailable()
				? @"Only needed on Arc Engine."
				: !ArcModFairPlayAvailable() ? @"Chromium needs macOS 14 and a newer Arc Engine for this."
				: @"DRM is the copy protection on streaming sites. \u201CTry Chromium First\u201D plays Netflix and Spotify in a normal tab, with your extensions, and moves them to WebKit if they don\u2019t play. \u201CUse WebKit\u201D plays them in Safari\u2019s engine from the start, without extensions. You may have to sign in again. Takes effect when you reopen ArcMod.",
				ArcModProtectedVideoChoice()),
			ArcModSettingsRow(@"Streaming sites", !ArcModSafariStreamingAvailable()
				? @"Only needed on Arc Engine."
				: @"How each site plays. Only Netflix and Spotify have Apple\u2019s FairPlay in Chromium, so Disney+, Hulu and some others open in WebKit.",
				ArcModSettingsButton(@"Choose\u2026", @selector(chooseStreamingSites:), ArcModSafariStreamingAvailable()))
		]),
		ArcModSettingsDivider(),
		ArcModSettingsIntro(@"Developer integrations, data import, and updates."),
		ArcModAgentRows(),
		ArcModSettingsGroup([@[
			ArcModSettingsRow(@"Import from Arc", @"Copy spaces, tabs, extensions, and logins without modifying Arc.",
				ArcModSettingsButton(@"Import…", @selector(importFromArc:), ArcModIsEverydayBuild())),
			ArcModSettingsRow(@"Import from another browser", @"Yab, Dia, Helium, Zen, Chrome, Safari, Firefox and others.",
				ArcModSettingsButton(@"Choose…", @selector(chooseBrowser:), ArcModIsEverydayBuild())),
			ArcModSettingsRow(@"Welcome", @"Arc\u2019s opening animation, a few tips and importing.",
				ArcModSettingsButton(@"Play Again", @selector(showWelcome:), ArcModOnboardingAvailable())),
			ArcModSettingsRow(@"Automatic updates", @"Check GitHub releases daily.",
				ArcModSettingsSwitch(ArcModAutomaticUpdateChecks(), @selector(setAutomaticUpdates:), ArcModChecksForUpdates())),
			ArcModSettingsRow(@"Install updates by themselves", ArcModTweaksSource().localTweaks
					? @"Not for a copy that was built on this Mac, which would lose your own changes."
					: @"New versions of Arc Mod Mod go in when you quit ArcMod. macOS then asks once more about \"Arc Safe Storage\": choose Always Allow.",
				ArcModSettingsSwitch(ArcModInstallsByItself(), @selector(setInstallsUpdates:), ArcModCanInstallByItself())),
		] arrayByAddingObjectsFromArray:ArcModTweaksSource() ? @[] : versions]),
	]];
	// Two projects with nearly the same name, each with versions of its own: say which one to update.
	if (ArcModTweaksSource()) {
		[cards addArrangedSubview:ArcModSettingsIntro(@"Only update Arc Mod Mod. It\u2019s a set of changes on top of ArcMod, and each update brings the ArcMod version it was tested with. Updating ArcMod by itself removes Arc Mod Mod.")];
		[cards addArrangedSubview:ArcModSettingsGroup(versions)];
	}
	cards.orientation = NSUserInterfaceLayoutOrientationVertical;
	cards.alignment = NSLayoutAttributeLeading;
	cards.spacing = 14;
	cards.edgeInsets = NSEdgeInsetsMake(20, 44, 28, 44);
	cards.translatesAutoresizingMaskIntoConstraints = NO;
	for (NSView *view in cards.arrangedSubviews) {
		if ([view isKindOfClass:NSBox.class]) {
			[view.widthAnchor constraintEqualToAnchor:cards.widthAnchor constant:-88].active = YES;
		} else if ([view isKindOfClass:NSTextField.class]) {
			[view.widthAnchor constraintEqualToAnchor:cards.widthAnchor constant:-88].active = YES;
		}
	}

	NSStackView *content = [NSStackView stackViewWithViews:@[banner, cards]];
	content.orientation = NSUserInterfaceLayoutOrientationVertical;
	content.alignment = NSLayoutAttributeLeading;
	content.spacing = 0;
	content.translatesAutoresizingMaskIntoConstraints = NO;
	[banner.widthAnchor constraintEqualToAnchor:content.widthAnchor].active = YES;
	[cards.widthAnchor constraintEqualToAnchor:content.widthAnchor].active = YES;

	// A scroll view takes whatever size General's pane gives the window, without size constraints of its own.
	ArcModFlippedView *document = [ArcModFlippedView new];
	document.translatesAutoresizingMaskIntoConstraints = NO;
	[document addSubview:content];
	NSScrollView *scroll = [NSScrollView new];
	scroll.drawsBackground = YES;
	scroll.backgroundColor = NSColor.windowBackgroundColor;
	scroll.hasVerticalScroller = YES;
	scroll.autohidesScrollers = YES;
	scroll.documentView = document;
	[NSLayoutConstraint activateConstraints:@[
		[content.topAnchor constraintEqualToAnchor:document.topAnchor],
		[content.leadingAnchor constraintEqualToAnchor:document.leadingAnchor],
		[content.trailingAnchor constraintEqualToAnchor:document.trailingAnchor],
		[content.bottomAnchor constraintEqualToAnchor:document.bottomAnchor],
		[document.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
		[document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
		[document.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
	]];
	return scroll;
}

// Arc's General tab is the member's page here, as its Account tab was: the card on top, and General's own settings under it.
static NSString *ArcModCardLabel(void) {
	NSString *name = ArcModMemberName();
	return name.length > 16 ? [name componentsSeparatedByString:@" "].firstObject : name;
}

// The name is on that tab in every open Settings window, whichever tab is in front.
static void ArcModShowMemberName(void) {
	if (!ArcModMemberCardAvailable()) return;
	for (NSWindow *window in NSApp.windows) {
		NSToolbar *toolbar = window.toolbar;
		if (![toolbar.delegate isKindOfClass:NSViewController.class] || ((NSViewController *)toolbar.delegate).view.window != window) continue;
		BOOL ours = NO;
		for (NSToolbarItem *item in toolbar.items) ours = ours || [item.itemIdentifier isEqualToString:ArcModSettingsItem];
		if (!ours) continue;
		for (NSToolbarItem *item in toolbar.items) if ([item.itemIdentifier isEqualToString:@"general"]) item.label = item.paletteLabel = ArcModCardLabel();
		if ([toolbar.selectedItemIdentifier isEqualToString:@"general"]) window.title = ArcModMemberName();
	}
}

static void ArcModExtendGeneralPane(NSWindow *window) {
	NSToolbar *toolbar = window.toolbar;
	NSViewController *tabs = [toolbar.delegate isKindOfClass:NSViewController.class] ? (NSViewController *)toolbar.delegate : nil;
	if (gSettingsPane || !tabs.view.window || ![toolbar.selectedItemIdentifier isEqualToString:@"general"] || !ArcModMemberCardAvailable()) return;
	if (ArcModMemberPageWindow() == tabs.view.window) return;
	NSDate *checked = [NSUserDefaults.standardUserDefaults objectForKey:ArcModLastUpdateCheckKey];
	ArcModMemberRows rows = {
		.updatesOn = ArcModAutomaticUpdateChecks(), .updatesAllowed = ArcModChecksForUpdates(), .importAllowed = ArcModIsEverydayBuild(),
		.sources = ArcModUpdateSources(),
		.checked = [checked isKindOfClass:NSDate.class] ? checked : nil,
	};
	if (ArcModOpenMemberPage(tabs.view, ArcModBuildMemberPane(rows, gSettingsTarget))) ArcModShowMemberName();
}

static void ArcModShowSettingsPaneIn(NSToolbar *toolbar) {
	NSViewController *tabs = [toolbar.delegate isKindOfClass:NSViewController.class] ? (NSViewController *)toolbar.delegate : nil;
	if (!tabs.view.window || !tabs.view.subviews.count) {
		ArcModLog(@"settings: no Arc pane to show ArcMod's over");
		return;
	}
	NSView *pane = ArcModBuildSettingsPane();
	// Every Arc view goes under the pane (General, and an outgoing pane if a crossfade is still running).
	gSettingsHidden = [NSMutableArray new];
	for (NSView *view in tabs.view.subviews)
		if (view != gSettingsPane && !view.hidden) {
			view.hidden = YES;
			[gSettingsHidden addObject:view];
		}
	pane.translatesAutoresizingMaskIntoConstraints = NO;
	[tabs.view addSubview:pane];
	[NSLayoutConstraint activateConstraints:@[
		[pane.topAnchor constraintEqualToAnchor:tabs.view.topAnchor],
		[pane.bottomAnchor constraintEqualToAnchor:tabs.view.bottomAnchor],
		[pane.leadingAnchor constraintEqualToAnchor:tabs.view.leadingAnchor],
		[pane.trailingAnchor constraintEqualToAnchor:tabs.view.trailingAnchor],
	]];
	gSettingsPane = pane;
	toolbar.selectedItemIdentifier = ArcModSettingsItem;
	tabs.view.window.title = @"ArcMod";
}

@implementation ArcModSettingsTarget
- (void)showPane:(id)sender {
	// From the toolbar, or from its overflow menu when the window is narrow (the sender is then a menu item).
	NSToolbar *toolbar = [sender isKindOfClass:NSToolbarItem.class] ? ((NSToolbarItem *)sender).toolbar : NSApp.keyWindow.toolbar;
	if (!toolbar) return;
	if (gSettingsPane.window && gSettingsPane.window == ((NSViewController *)toolbar.delegate).view.window) {
		// Already showing: rebuild it so it shows the current settings.
		ArcModHideSettingsPane();
		ArcModShowSettingsPaneIn(toolbar);
		return;
	}
	ArcModHideSettingsPane();
	// Arc's General pane through its own action, so the package's active tab, view and constraints stay its own.
	gPickingOwnPane = YES;
	for (NSToolbarItem *general in toolbar.items)
		if ([general.itemIdentifier isEqualToString:@"general"]) [NSApp sendAction:general.action to:general.target from:general];
	gPickingOwnPane = NO;
	// The tab transition can finish on the next turn of the run loop.
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModShowSettingsPaneIn(toolbar); });
}
- (void)setSidebarMarker:(NSSwitch *)sender { ArcModSetSidebarMarkerShown(sender.state == NSControlStateValueOn); }
- (void)setIconBadge:(NSSwitch *)sender { ArcModSetIconBadgeShown(sender.state == NSControlStateValueOn); }
- (void)setMenuShown:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state != NSControlStateValueOn forKey:ArcModHideMenuKey];
	ArcModInstallMenu();
}
- (void)chooseBrowser:(NSButton *)sender {
	if (!gMenuTarget) gMenuTarget = [ArcModMenuTarget new];
	[ArcModBrowsersMenu() popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(sender.bounds) + 4) inView:sender];
}
- (void)showWelcome:(id)sender {
	ArcModImportOfferDone();
	ArcModShowOnboarding(ArcModIsEverydayBuild(), YES);
}
- (void)setOneLittleArc:(NSSwitch *)sender { ArcModSetOneLittleArc(sender.state == NSControlStateValueOn); }
- (void)setAutoPicture:(NSSwitch *)sender { ArcModSetAutoPictureOn(sender.state == NSControlStateValueOn); }
- (void)setFairPlay:(NSPopUpButton *)sender { [NSUserDefaults.standardUserDefaults setBool:sender.indexOfSelectedItem == 0 forKey:ArcModFairPlayKey]; }
- (void)setSafariStreaming:(NSSwitch *)sender {
	ArcModSetSafariStreamingOn(sender.state == NSControlStateValueOn);
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModRefreshSettingsPane(); }); // the services' menus follow this
}
- (void)pickLayer:(NSPopUpButton *)sender {
	ArcModPickLayer(sender.selectedTag, sender.identifier);
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModRefreshSettingsPane(); });
}
- (void)resetStreamingSites:(id)sender {
	(void)sender;
	ArcModResetStreaming();
	ArcModRefreshSettingsPane();
}
- (void)addStreamingSite:(id)sender {
	(void)sender;
	NSAlert *alert = [NSAlert new];
	alert.messageText = @"Open a site in WebKit";
	alert.informativeText = @"A site like disneyplus.com. Its subdomains count too.";
	NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
	field.placeholderString = @"example.com";
	alert.accessoryView = field;
	[alert addButtonWithTitle:@"Add"];
	[alert addButtonWithTitle:@"Cancel"];
	alert.window.initialFirstResponder = field;
	if ([alert runModal] != NSAlertFirstButtonReturn) return;
	NSString *site = ArcModStreamingSiteFrom(field.stringValue);
	if (site) ArcModPickLayer(ArcModLayerSafari, site);
	else ArcModAlert(@"That isn't a site", @"A site looks like disneyplus.com.");
	ArcModRefreshSettingsPane();
}
- (void)setCommand:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:ArcModCommandKey];
	// Off in Max ends arcmod too (tools/agent-tools-setting.ts), so turning this on has to allow it again.
	if (sender.state == NSControlStateValueOn) [NSUserDefaults.standardUserDefaults setBool:YES forKey:ArcModAgentToolsKey];
	ArcModUpdateCommand(YES, NO);
}
// Check Again never asks for the password. If it's needed, the button becomes Install….
- (void)changeCommand:(id)sender { ArcModUpdateCommand(YES, gCommandLinks.state == ArcModCommandNeedsPassword); }
- (void)setSkill:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:sender.identifier];
	if (ArcModWhyNoLinks()) return;
	NSString *home = ArcModLinksHome(), *switchedOff = sender.state == NSControlStateValueOn ? nil : sender.identifier;
	dispatch_async(ArcModLinksQueue(), ^{ ArcModUpdateSkills(home, switchedOff); });
}
- (void)removeAgent:(NSButton *)sender {
	Class engine = NSClassFromString(@"ArcWebContents");
	SEL remove = NSSelectorFromString(@"arcmodRemoveAllowedAgent:");
	if ([engine respondsToSelector:remove]) ((void (*)(id, SEL, NSString *))objc_msgSend)(engine, remove, sender.identifier);
}
- (void)setAppleScriptJavaScript:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:ArcModAppleScriptJavaScriptKey];
}
- (void)setDeveloperMenu:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:ArcModDeveloperMenuKey];
}
- (void)setAutomaticUpdates:(NSSwitch *)sender {
	ArcModSetAutomaticUpdateChecks(sender.state == NSControlStateValueOn);
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModRefreshSettingsPane(); }); // installing by itself needs the check
}
- (void)chooseStreamingSites:(NSButton *)sender {
	NSWindow *window = sender.window;
	if (!window || window.attachedSheet) return;
	ArcModStreamingSheet *sheet = ArcModMakeStreamingSheet();
	gStreamingSheet = sheet;
	[window beginSheet:sheet completionHandler:nil];
}
- (void)chooseGoogleAccounts:(NSButton *)sender { ArcModChooseGoogleAccounts(sender.window); }
- (void)setLowData:(NSPopUpButton *)sender { ArcModSetDataLevel(sender.indexOfSelectedItem); }
- (void)setInstallsUpdates:(NSSwitch *)sender {
	[NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:ArcModInstallUpdatesKey];
	ArcModInstallInBackground(); // if the last check found one
}
- (void)rename:(id)sender { if (self.nameField) ArcModRename(self.nameField.stringValue); }
- (void)importFromArc:(id)sender { ArcModImportFromArc(); }
- (void)update:(id)sender { ArcModUpdate(ArcModBaseSource()); }
- (void)updateTweaks:(id)sender { ArcModUpdate(ArcModTweaksSource()); }
@end

// After a setting changes elsewhere (the ArcMod menu, an update check), show its new state in the pane.
static void ArcModRefreshSettingsPane(void) {
	[gStreamingSheet fill];
	NSToolbar *toolbar = gSettingsPane.window.toolbar;
	if (!toolbar) {
		// An update check changes the member's page too.
		NSWindow *window = ArcModMemberPageWindow();
		if (window) ArcModCloseMemberPage(), ArcModExtendGeneralPane(window);
		return;
	}
	ArcModHideSettingsPane();
	ArcModShowSettingsPaneIn(toolbar);
}

typedef NSArray *(*ToolbarIdentifiersIMP)(id, SEL, NSToolbar *);
static ToolbarIdentifiersIMP gOriginalAllowedIdentifiers, gOriginalDefaultIdentifiers, gOriginalSelectableIdentifiers;
static NSArray *ArcModWithSettingsItem(NSArray *identifiers) {
	return [identifiers containsObject:ArcModSettingsItem] ? identifiers : [identifiers arrayByAddingObject:ArcModSettingsItem];
}
static NSArray *ArcModAllowedIdentifiers(id self, SEL command, NSToolbar *toolbar) {
	return ArcModWithSettingsItem(gOriginalAllowedIdentifiers(self, command, toolbar));
}
static NSArray *ArcModDefaultIdentifiers(id self, SEL command, NSToolbar *toolbar) {
	return ArcModWithSettingsItem(gOriginalDefaultIdentifiers(self, command, toolbar));
}
static NSArray *ArcModSelectableIdentifiers(id self, SEL command, NSToolbar *toolbar) {
	return ArcModWithSettingsItem(gOriginalSelectableIdentifiers(self, command, toolbar));
}

typedef NSToolbarItem *(*ToolbarItemIMP)(id, SEL, NSToolbar *, NSToolbarItemIdentifier, BOOL);
static ToolbarItemIMP gOriginalToolbarItem;
static NSToolbarItem *ArcModToolbarItem(id self, SEL command, NSToolbar *toolbar, NSToolbarItemIdentifier identifier, BOOL inserted) {
	if (![identifier isEqualToString:ArcModSettingsItem]) {
		NSToolbarItem *item = gOriginalToolbarItem(self, command, toolbar, identifier, inserted);
		if ([identifier isEqualToString:@"general"] && ArcModMemberCardAvailable()) {
			item.label = item.paletteLabel = ArcModCardLabel();
			item.toolTip = @"Your Arc Card and general settings";
			item.image = [[NSImage imageWithSystemSymbolName:@"person.text.rectangle" accessibilityDescription:@"General"]
				imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightLight]];
		}
		return item;
	}
	// A new item every time, like the package's own; same symbol recipe as Arc's General item.
	NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ArcModSettingsItem];
	item.label = @"ArcMod";
	item.paletteLabel = @"ArcMod";
	item.toolTip = @"ArcMod's own settings";
	NSImage *symbol = [NSImage imageWithSystemSymbolName:@"wrench.and.screwdriver" accessibilityDescription:@"ArcMod"];
	item.image = [symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightLight]];
	item.target = gSettingsTarget;
	item.action = @selector(showPane:);
	return item;
}

static NSWindow *ArcModWindowWithToolbar(NSToolbar *toolbar) {
	for (NSWindow *window in NSApp.windows) if (toolbar && window.toolbar == toolbar) return window;
	return nil;
}

typedef void (*ItemSelectedIMP)(id, SEL, id);
static ItemSelectedIMP gOriginalItemSelected;
static void ArcModItemSelected(id self, SEL command, id item) {
	BOOL own = gPickingOwnPane;
	ArcModHideSettingsPane();
	gOriginalItemSelected(self, command, item);
	// Arc's view for the pane is in the window from the next turn of the run loop.
	NSWindow *window = [item isKindOfClass:NSToolbarItem.class] ? ArcModWindowWithToolbar(((NSToolbarItem *)item).toolbar) : NSApp.keyWindow;
	dispatch_async(dispatch_get_main_queue(), ^{
		ArcModExtendMaxPane(window);
		if (!own) ArcModExtendGeneralPane(window);
		ArcModExtendLinksPane(window);
	});
}

typedef void (*ShowWindowIMP)(id, SEL, id);
static ShowWindowIMP gOriginalSettingsShowWindow;
static void ArcModSettingsShowWindow(id self, SEL command, id sender) {
	NSWindow *window = [self isKindOfClass:NSWindowController.class] ? ((NSWindowController *)self).window : nil;
	NSString *selected = window.toolbar.selectedItemIdentifier;
	if (![selected isEqualToString:ArcModSettingsItem] && (gSettingsPane || ![selected isEqualToString:@"general"])) ArcModHideSettingsPane();
	gOriginalSettingsShowWindow(self, command, sender);
	dispatch_async(dispatch_get_main_queue(), ^{ ArcModExtendMaxPane(window); ArcModExtendGeneralPane(window); ArcModExtendLinksPane(window); }); // Arc can open Settings on Max directly
}

// How far macOS moved the app itself in memory. It isn't always the first image: the live tests load their probe before it,
// and with the probe's own place this found no method where it should be, so the pane was never there to test.
static intptr_t ArcModAppSlide(void) {
	for (uint32_t i = 0; i < _dyld_image_count(); i++) {
		const struct mach_header *header = _dyld_get_image_header(i);
		if (header && header->filetype == MH_EXECUTE) return _dyld_get_image_vmaddr_slide(i);
	}
	return 0;
}

// Arc 1.168.0's implementations of the methods wrapped here (Ghidra addresses); anything else skips the pane.
static BOOL ArcModMethodAt(Class owner, SEL selector, uint64_t address) {
	Method method = owner ? class_getInstanceMethod(owner, selector) : NULL;
	return method && (uint64_t)method_getImplementation(method) - (uint64_t)ArcModAppSlide() == address;
}

static void ArcModInstallSettingsPane(void) {
	Class tabs = NSClassFromString(@"_TtC8Settings25SettingsTabViewController");
	Class style = NSClassFromString(@"_TtC8Settings30ToolbarItemStyleViewController");
	Class controller = NSClassFromString(@"_TtC8Settings24SettingsWindowController");
	SEL itemFor = @selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:);
	SEL selected = NSSelectorFromString(@"toolbarItemSelected:");
	if (!controller || !ArcModMethodAt(tabs, @selector(toolbarAllowedItemIdentifiers:), 0x101f428dc) ||
		!ArcModMethodAt(tabs, @selector(toolbarDefaultItemIdentifiers:), 0x101f428d8) ||
		!ArcModMethodAt(tabs, @selector(toolbarSelectableItemIdentifiers:), 0x101f42544) ||
		!ArcModMethodAt(tabs, itemFor, 0x101f425bc) || !ArcModMethodAt(style, selected, 0x101f44440)) {
		ArcModLog(@"settings: Arc's Settings window isn't the expected build; no ArcMod pane");
		return;
	}
	gSettingsTarget = [ArcModSettingsTarget new];
	gOriginalAllowedIdentifiers = (ToolbarIdentifiersIMP)ArcModReplaceMethod(tabs, @selector(toolbarAllowedItemIdentifiers:), (IMP)ArcModAllowedIdentifiers);
	gOriginalDefaultIdentifiers = (ToolbarIdentifiersIMP)ArcModReplaceMethod(tabs, @selector(toolbarDefaultItemIdentifiers:), (IMP)ArcModDefaultIdentifiers);
	gOriginalSelectableIdentifiers = (ToolbarIdentifiersIMP)ArcModReplaceMethod(tabs, @selector(toolbarSelectableItemIdentifiers:), (IMP)ArcModSelectableIdentifiers);
	gOriginalToolbarItem = (ToolbarItemIMP)ArcModReplaceMethod(tabs, itemFor, (IMP)ArcModToolbarItem);
	gOriginalItemSelected = (ItemSelectedIMP)ArcModReplaceMethod(style, selected, (IMP)ArcModItemSelected);
	gOriginalSettingsShowWindow = (ShowWindowIMP)ArcModReplaceMethod(controller, @selector(showWindow:), (IMP)ArcModSettingsShowWindow);
	// From the engine, also after Remove. The pane is rebuilt after the click that caused it has ended.
	[NSNotificationCenter.defaultCenter addObserverForName:@"ArcModAllowedAgentsChanged" object:nil queue:nil usingBlock:^(__unused NSNotification *note) { dispatch_async(dispatch_get_main_queue(), ^{ ArcModRefreshSettingsPane(); }); }];
	// The answer to a question about a service is one of the pane's choices.
	[NSNotificationCenter.defaultCenter addObserverForName:ArcModMemberNameChanged object:nil queue:nil usingBlock:^(__unused NSNotification *note) { ArcModShowMemberName(); }];
	[NSNotificationCenter.defaultCenter addObserverForName:ArcModStreamingAnswerSavedNotification object:nil queue:nil usingBlock:^(__unused NSNotification *note) { ArcModRefreshSettingsPane(); }];
	ArcModLog(@"settings: ArcMod pane installed");
}

// ArcMod menu → ArcMod Settings…: open Settings, then pick the ArcMod item once the window is up.
static void ArcModSelectSettingsPane(int attempts) {
	for (NSWindow *window in NSApp.windows) {
		if (!window.isVisible) continue;
		for (NSToolbarItem *item in window.toolbar.items)
			if ([item.itemIdentifier isEqualToString:ArcModSettingsItem]) {
				[gSettingsTarget showPane:item];
				return;
			}
	}
	if (attempts > 0)
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{ ArcModSelectSettingsPane(attempts - 1); });
}

static void ArcModOpenSettingsPane(void) {
	if (!gSettingsTarget) return;
	[NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:nil from:nil];
	ArcModSelectSettingsPane(30);
}

static BOOL ArcModSettingsPaneShown(void) { return gSettingsPane.window.isVisible; }

// Chromium switches ArcMod needs from the first moment: Arc's hosts resolve to nowhere, and no sync or
// background networking. The everyday ArcMod keeps cookies and passwords under Arc's own Keychain item
// ("Arc Safe Storage"), like Arc, and never runs with --use-mock-keychain: that key is Chromium's fixed test
// key, readable by anything that can read the data folder. A preview build (--preview) does the same, in its own
// data folder. Test and agent builds hold only disposable data
// and use it, so they never ask for the Keychain.
// Arc's app hands Chromium its arguments through ArcBrowserApplicationConfiguration (the same initializer in
// Arc's engine and in Arc Engine), so they're added there; that lets ArcMod open like any app (Finder, Dock,
// Spotlight). tools/run-mod.sh passes the same ones, and a switch that's already there isn't added twice.
// Chromium drops the spaces around an argument before it reads it, so " --use-mock-keychain" counts too.
static NSString *ArcModTrimmed(NSString *argument) {
	return [argument stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n\v\f\r"]];
}

// Literally, as Chromium looks for it: otherwise "=" and a combining character after it count as another character.
static NSRange ArcModEquals(NSString *argument) {
	return [argument rangeOfString:@"=" options:NSLiteralSearch];
}

// The switch's name, with Chromium's one- or two-dash forms treated alike.
static NSString *ArcModSwitchName(NSString *argument) {
	NSString *name = ArcModTrimmed(argument);
	NSRange equals = ArcModEquals(name);
	if (equals.location != NSNotFound) name = [name substringToIndex:equals.location];
	while ([name hasPrefix:@"-"]) name = [name substringFromIndex:1];
	return name;
}

// Inserted right after the program name (Chromium stops reading switches at a bare "--"). A host-resolver-rules
// switch that's already there is merged with ArcMod's rules rather than replacing them.
static NSArray<NSString *> *ArcModWithLaunchSwitches(NSArray<NSString *> *argv) {
	NSString *rules = [NSBundle.mainBundle objectForInfoDictionaryKey:@"ArcModHostResolverRules"];
	if (![rules isKindOfClass:NSString.class]) rules = @"";
	NSMutableArray<NSString *> *result = [NSMutableArray new];
	NSMutableSet<NSString *> *present = [NSMutableSet new];
	const BOOL keychain = ArcModUsesKeychain();
	BOOL switches = YES;
	for (id given in argv) {
		if (![given isKindOfClass:NSString.class]) continue;
		NSString *argument = result.count ? ArcModTrimmed(given) : given;
		if ([argument isEqualToString:@"--"]) switches = NO;
		if (switches && result.count && [argument hasPrefix:@"-"]) {
			NSString *name = ArcModSwitchName(argument);
			if (keychain && [name isEqualToString:@"use-mock-keychain"]) continue;
			[present addObject:name];
			NSRange equals = ArcModEquals(argument);
			NSString *value = equals.location == NSNotFound ? @"" : [argument substringFromIndex:NSMaxRange(equals)];
			if ([name isEqualToString:@"host-resolver-rules"] && rules.length && ![[value stringByAppendingString:@","] hasPrefix:[rules stringByAppendingString:@","]]) {
				[result addObject:[NSString stringWithFormat:@"--host-resolver-rules=%@%@%@", rules, value.length ? @", " : @"", value]];
				continue;
			}
			if ([name isEqualToString:@"enable-features"] && ArcModFairPlayOn() && ![value containsString:@"ArcFairPlay"]) {
				[result addObject:[NSString stringWithFormat:@"--enable-features=%@%@ArcFairPlay", value, value.length ? @"," : @""]];
				continue;
			}
		}
		[result addObject:argument];
	}
	if (!result.count) [result addObject:NSProcessInfo.processInfo.arguments.firstObject ?: @"Arc"];
	NSMutableArray<NSString *> *wanted = [@[@"--no-default-browser-check", @"--disable-sync"] mutableCopy];
	// Only for agents' quiet test runs: it also stops extension updates and Safe Browsing's lists.
	if (ArcModAgentSession().length) [wanted addObject:@"--disable-background-networking"];
	if (!keychain) [wanted insertObject:@"--use-mock-keychain" atIndex:0];
	if (ArcModFairPlayOn()) [wanted addObject:@"--enable-features=ArcFairPlay"];
	if (rules.length) [wanted addObject:[@"--host-resolver-rules=" stringByAppendingString:rules]];
	NSUInteger insertAt = 1;
	for (NSString *argument in wanted)
		if (![present containsObject:ArcModSwitchName(argument)]) [result insertObject:argument atIndex:insertAt++];
	return result;
}

// An init method: it consumes self and returns a retained object.
typedef id (*ConfigurationInitIMP)(__attribute__((ns_consumed)) id, SEL, int, NSArray *, NSString *, NSUInteger, BOOL, NSUInteger,
	BOOL, BOOL, NSString *) __attribute__((ns_returns_retained));
static ConfigurationInitIMP gOriginalConfigurationInit;
static id ArcModConfigurationInit(__attribute__((ns_consumed)) id self, SEL command, __unused int argc, NSArray *argv, NSString *profilePath,
		NSUInteger applicationID, BOOL isProduction, NSUInteger restorationPolicy, BOOL loadAllProfiles, BOOL quitRunLoop,
		NSString *suiteName) __attribute__((ns_returns_retained)) {
	NSArray<NSString *> *extended = ArcModWithLaunchSwitches(argv);
	if (![extended isEqualToArray:argv]) ArcModLog(@"launch switches: added %lu", (unsigned long)(extended.count - argv.count));
	return gOriginalConfigurationInit(self, command, (int)extended.count, extended, profilePath, applicationID, isProduction,
		restorationPolicy, loadAllProfiles, quitRunLoop, suiteName);
}

static void ArcModAddLaunchSwitches(void) {
	Class configuration = NSClassFromString(@"ArcBrowserApplicationConfiguration");
	SEL init = NSSelectorFromString(@"init:argv:profilePath:applicationID:isProduction:sessionRestorationPolicy:"
		@"shouldLoadAllProfilesAtStartup:quitRunLoopOnTermination:userDefaultsSuiteName:");
	Method method = configuration ? class_getInstanceMethod(configuration, init) : NULL;
	if (method && strcmp(method_getTypeEncoding(method), "@72@0:8i16@20@28Q36B44Q48B56B60@64") == 0) {
		gOriginalConfigurationInit = (ConfigurationInitIMP)method_setImplementation(method, (IMP)ArcModConfigurationInit);
		return;
	}
	// Fail closed: without these switches Chromium would reach Arc's hosts, the everyday ArcMod could run on the
	// test key, and a test build could ask for the Keychain. If the engine's initializer isn't the expected one,
	// restart this process with them.
	NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
	NSMutableSet<NSString *> *present = [NSMutableSet new];
	for (NSString *argument in arguments) [present addObject:ArcModSwitchName(argument)];
	NSMutableSet<NSString *> *required = [NSMutableSet setWithArray:@[@"no-default-browser-check", @"disable-sync",
		@"host-resolver-rules"]];
	const BOOL keychain = ArcModUsesKeychain();
	if (!keychain) [required addObject:@"use-mock-keychain"];
	if ([required isSubsetOfSet:present] && !(keychain && [present containsObject:@"use-mock-keychain"])) return;
	NSArray<NSString *> *extended = ArcModWithLaunchSwitches(arguments);
	if (getenv("ARCMOD_RELAUNCHED_WITH_SWITCHES")) {
		fputs("ArcMod: couldn't add its launch switches; refusing to start without them\n", stderr);
		exit(1);
	}
	ArcModLog(@"launch switches: engine initializer not found; restarting with the switches");
	setenv("ARCMOD_RELAUNCHED_WITH_SWITCHES", "1", 1);
	char **argv = calloc(extended.count + 1, sizeof(char *));
	if (!argv) exit(1);
	for (NSUInteger i = 0; i < extended.count; i++) argv[i] = strdup(extended[i].UTF8String);
	execv(NSBundle.mainBundle.executablePath.fileSystemRepresentation, argv);
	exit(1);
}

// One ArcMod per bundle ID: two copies (say an installed one and a --debug build) share one data folder, and
// Finder, the Dock and Spotlight don't stop a second launch. Hand over to the running copy instead.
static void ArcModEnsureSingleInstance(void) {
	pid_t me = getpid();
	for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier]) {
		if (other.processIdentifier == me) continue;
		// A copy that's still quitting (Chromium can take a few seconds) gets time to finish first.
		for (int i = 0; i < 50 && kill(other.processIdentifier, 0) == 0; i++) usleep(100000);
		if (kill(other.processIdentifier, 0) != 0) continue;
		ArcModLog(@"another copy is running (pid %d, %@); switching to it", other.processIdentifier, other.bundleURL.path);
		[other activateWithOptions:NSApplicationActivateAllWindows];
		exit(0);
	}
}

// The everyday ArcMod keeps cookies and passwords under the Keychain's "Arc Safe Storage" key. A data folder from
// before that is under Chromium's test key, and Chromium deletes saved passwords it can't decrypt, so Chromium
// must not open it until tools/keychain-profile.ts has moved it over with ArcMod closed. The tool leaves a
// marker in User Data; a new data folder starts on the Keychain and gets the marker right away. While the tool
// runs (its lock names a live pid) or has a backup, the data folder isn't touched here.
static void ArcModEnsureKeychainProfile(void) {
	if (!ArcModIsEverydayBuild()) return;
	NSFileManager *files = NSFileManager.defaultManager;
	NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
	// The unlocalized name: Rename App only changes the localized one, and Arc names the data folder after this.
	NSString *folder = [support stringByAppendingPathComponent:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]];
	NSString *userData = [folder stringByAppendingPathComponent:@"User Data"];
	if ([files fileExistsAtPath:[userData stringByAppendingPathComponent:@".arcmod-keychain"]]) return;
	NSString *lock = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"keychain-move.lock"] encoding:NSUTF8StringEncoding error:nil];
	char holder[64] = {0};
	if (lock.intValue > 0 && proc_name(lock.intValue, holder, sizeof holder) > 0 && strcmp(holder, "bun") == 0) exit(0);
	BOOL leftovers = NO;
	for (NSString *suffix in @[@".keychain-backup", @".keychain-backup.partial", @".keychain-aside"])
		leftovers |= [files fileExistsAtPath:[userData stringByAppendingString:suffix]];
	if (!leftovers && ![files fileExistsAtPath:userData] &&
		[files createDirectoryAtPath:userData withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil] &&
		[@"new data folder\n" writeToFile:[userData stringByAppendingPathComponent:@".arcmod-keychain"] atomically:YES
			encoding:NSUTF8StringEncoding error:nil])
		return;
	ArcModLog(@"keychain: %@ is still under Chromium's test key; moving it to the Keychain in Terminal", userData);
	NSString *repository = NSBundle.mainBundle.infoDictionary[@"ArcModRepository"];
	NSString *command = [NSString stringWithFormat:@"bun tools/keychain-profile.ts --relaunch --app %@", ArcModShellQuoted(NSBundle.mainBundle.bundlePath)];
	BOOL tool = [repository isKindOfClass:NSString.class] &&
		[files fileExistsAtPath:[repository stringByAppendingPathComponent:@"tools/keychain-profile.ts"]];
	if (!tool || !ArcModOpenInTerminal(repository, command, @"arcmod-keychain", NULL)) {
		// No app yet: CFUserNotification shows an alert without NSApplication.
		NSString *message = [NSString stringWithFormat:@"ArcMod's saved cookies and passwords still use Chromium's test key and need to move "
			@"to the Keychain before ArcMod opens. In ArcMod's source folder, run:\n\nbun tools/keychain-profile.ts\n\n"
			@"or, to delete them and sign in again:\n\nbun tools/keychain-profile.ts --discard"];
		CFUserNotificationDisplayAlert(0, kCFUserNotificationStopAlertLevel, NULL, NULL, NULL, CFSTR("ArcMod can't open yet"),
			(__bridge CFStringRef)message, NULL, NULL, NULL, NULL);
	}
	exit(0);
}

// AppleScript's "execute javascript". Arc answers the command (with no result) before it pauses it, so the script
// waited for an answer that had already gone. ArcMod keeps that early answer until Arc has paused the command, then
// gives it, with an error instead of a hang. When the engine runs the script (Arc Engine since its errorStatus is nil
// for a live page), Arc answers later with the result. It runs only while "Let apps run JavaScript in tabs" is on.
typedef void (*ExecuteJavascriptIMP)(id, SEL, NSScriptCommand *);
typedef void (*ResumeCommandIMP)(id, SEL, id);
static ExecuteJavascriptIMP gOriginalExecuteJavascript;
static ResumeCommandIMP gOriginalResumeCommand;
// Main thread only: AppleScript commands and their handlers run there.
static NSScriptCommand *gJavaScriptCommand;
// Set on an execute javascript command that's waiting for its answer, then to YES once it has it.
static const void *const ArcModJavaScriptAnsweredKey = &ArcModJavaScriptAnsweredKey;
static BOOL gJavaScriptAnsweredEarly;
static id gJavaScriptEarlyResult;

static void ArcModResumeCommand(NSScriptCommand *self, SEL command, id result) {
	if (self != nil && self == gJavaScriptCommand) {
		gJavaScriptAnsweredEarly = YES;
		gJavaScriptEarlyResult = result;
		return;
	}
	if (self && objc_getAssociatedObject(self, ArcModJavaScriptAnsweredKey))
		objc_setAssociatedObject(self, ArcModJavaScriptAnsweredKey, @YES, OBJC_ASSOCIATION_RETAIN);
	gOriginalResumeCommand(self, command, result);
}

static void ArcModFailJavaScript(NSScriptCommand *script) {
	script.scriptErrorNumber = -10004; // errAEPrivilegeError
	script.scriptErrorString = @"ArcMod couldn't run JavaScript in this tab. It may not be loaded yet: select it, then try again.";
}

static void ArcModExecuteJavascript(id self, SEL command, NSScriptCommand *script) {
	if (!ArcModAppleScriptJavaScriptOn()) {
		script.scriptErrorNumber = -10004; // errAEPrivilegeError
		script.scriptErrorString = @"Running JavaScript from AppleScript is off. Turn on \"Let apps run JavaScript in tabs\" "
			@"in ArcMod's Settings → ArcMod.";
		return;
	}
	// Saved and put back, in case Arc runs another script command inside this one.
	NSScriptCommand *outerCommand = gJavaScriptCommand;
	BOOL outerAnswered = gJavaScriptAnsweredEarly;
	id outerResult = gJavaScriptEarlyResult;
	gJavaScriptCommand = script;
	gJavaScriptAnsweredEarly = NO;
	gJavaScriptEarlyResult = nil;
	gOriginalExecuteJavascript(self, command, script);
	const BOOL answered = gJavaScriptAnsweredEarly;
	id result = gJavaScriptEarlyResult;
	gJavaScriptCommand = outerCommand;
	gJavaScriptAnsweredEarly = outerAnswered;
	gJavaScriptEarlyResult = outerResult;
	if (!answered) {
		// Arc has a path that pauses the command and never answers. This ends one that is still waiting after 20 s.
		objc_setAssociatedObject(script, ArcModJavaScriptAnsweredKey, @NO, OBJC_ASSOCIATION_RETAIN);
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			if ([objc_getAssociatedObject(script, ArcModJavaScriptAnsweredKey) boolValue]) return;
			ArcModFailJavaScript(script);
			[script resumeExecutionWithResult:nil];
		});
		return;
	}
	if (!result) ArcModFailJavaScript(script);
	ArcModLog(@"applescript: answered execute javascript after Arc paused it (%@)", result ? @"result" : @"no result");
	// Sent, not called directly, so anything else watching commands sees the answer too.
	dispatch_async(dispatch_get_main_queue(), ^{ [script resumeExecutionWithResult:result]; });
}

// "set URL of tab to "javascript:…"" runs the script in the page too, so it's held to the same setting. Chrome checks
// its "Allow JavaScript from Apple Events" there as well.
typedef void (*SetURLIMP)(id, SEL, NSString *);
static SetURLIMP gOriginalSetURL;

static void ArcModSetTabURL(id self, SEL command, NSString *url) {
	NSString *trimmed = [url isKindOfClass:NSString.class]
		? [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
	if (trimmed && [trimmed.lowercaseString hasPrefix:@"javascript:"] && !ArcModAppleScriptJavaScriptOn()) {
		NSScriptCommand *script = NSScriptCommand.currentCommand;
		script.scriptErrorNumber = -10004; // errAEPrivilegeError
		script.scriptErrorString = @"Running JavaScript from AppleScript is off. Turn on \"Let apps run JavaScript in tabs\" "
			@"in ArcMod's Settings → ArcMod.";
		return;
	}
	gOriginalSetURL(self, command, url);
}

// Quit did nothing while a "Save password?" (or address, card or extension) offer was open: Arc shows these as sheets
// of its own class, and AppKit cancels Quit while a sheet whose window "prevents application termination when modal",
// the default, is open. Arc never turns that off, so Quit only beeps, on Arc's own engine too. ArcMod turns it off for
// that class: Quit reaches Arc's usual path ("Warn before quitting", downloads in progress), and an offer left
// unanswered is dropped, like "Not now".
static BOOL ArcModSheetDoesntBlockQuit(__unused id self, __unused SEL command) { return NO; }

static void ArcModInstallSheetQuitFix(void) {
	Class sheet = NSClassFromString(@"_TtC7DialogsP33_D3E23F5C4A9395F588C0F2B6C5FBC04C11SheetWindow");
	SEL prevents = NSSelectorFromString(@"preventsApplicationTerminationWhenModal");
	if (!sheet || ![sheet isSubclassOfClass:NSWindow.class] || ![NSWindow instancesRespondToSelector:prevents]) {
		ArcModLog(@"sheets: Arc's sheet class or AppKit's property not found; Quit still waits for open offers");
		return;
	}
	// Only a method of its own: one inherited from NSWindow is replaced for this class, not for every window.
	if (!class_addMethod(sheet, prevents, (IMP)ArcModSheetDoesntBlockQuit, "B16@0:8"))
		ArcModLog(@"sheets: Arc's sheet class already decides this; left as is");
}

static void ArcModInstallAppleScriptFix(void) {
	Class tab = NSClassFromString(@"Arc.AppleScriptTabWrapper");
	Method execute = tab ? class_getInstanceMethod(tab, NSSelectorFromString(@"executeJavascript:")) : NULL;
	Method resume = class_getInstanceMethod(NSScriptCommand.class, @selector(resumeExecutionWithResult:));
	if (!execute || !resume || strcmp(method_getTypeEncoding(execute), "v24@0:8@16") != 0) {
		ArcModLog(@"applescript: execute javascript not found; left as is");
		return;
	}
	if (gOriginalExecuteJavascript) return;
	gOriginalResumeCommand = (ResumeCommandIMP)method_setImplementation(resume, (IMP)ArcModResumeCommand);
	gOriginalExecuteJavascript = (ExecuteJavascriptIMP)method_setImplementation(execute, (IMP)ArcModExecuteJavascript);
	Method setURL = class_getInstanceMethod(tab, @selector(setURL:));
	if (setURL && strcmp(method_getTypeEncoding(setURL), "v24@0:8@16") == 0)
		gOriginalSetURL = (SetURLIMP)method_setImplementation(setURL, (IMP)ArcModSetTabURL);
	else
		ArcModLog(@"applescript: a tab's set URL not found; javascript: addresses aren't held to the setting");
}

// A test build never becomes the Mac's default browser, also when the welcome's page for that is answered with yes.
static void ArcModKeepDefaultBrowser(__unused NSWorkspace *workspace, __unused SEL command, __unused NSURL *app, __unused NSString *scheme, void (^done)(NSError *)) {
	ArcModLogLine(@"test build", @"the default browser stays as it is");
	if (done) done(nil);
}
static void ArcModProtectDefaultBrowser(void) {
	if (ArcModIsEverydayBuild()) return;
	Method method = class_getInstanceMethod(NSWorkspace.class, @selector(setDefaultApplicationAtURL:toOpenURLsWithScheme:completionHandler:));
	if (method) method_setImplementation(method, (IMP)ArcModKeepDefaultBrowser);
}

__attribute__((constructor)) static void ArcModInit(void) {
	ArcModEnsureSingleInstance();
	ArcModProtectDefaultBrowser();
	ArcModNoteNewInstall();
	if (gOfferImport) ArcModCurtainClose();
	ArcModInstallUpdateCard();
	ArcModWatchKey();
	ArcModEnsureKeychainProfile();
	ArcModSettleFairPlay();
	ArcModAddLaunchSwitches();
	ArcModInstallSettingsPane();
	ArcModInstallTidyTabs();
	ArcModInstallCommandBarAI();
	ArcModInstallInstantLinks();
	ArcModInstallInstantOpenRow();
	ArcModInstallBrowseForMe();
	ArcModInstallLiveCalendar();
	ArcModInstallAskPage();
	ArcModInstallHoverPages();
	ArcModInstallHoverShift();
	ArcModInstallSafariStreaming();
	ArcModInstallServicePolicy();
	ArcModInstallAppIconHooks();
	ArcModInstallExtensionIconFix();
	ArcModInstallSiteMenuScroll();
	ArcModInstallAutoPicture();
	ArcModInstallClipImage();
	ArcModInstallNotes();
	ArcModInstallAgents();
	ArcModInstallLowData();
	ArcModInstallReader(); // before the menus
	ArcModWatchDataLevel(^{ ArcModRefreshSettingsPane(); });
	ArcModInstallAddressRoutes(); // last, so that the others see where an address goes
	ArcModWatchLaunch();
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	ArcModApplyFlagOverrides(defaults);
	[defaults setBool:NO forKey:@"composableArchitectureTracingInChromiumEnabled"];
	for (NSString *key in @[@"cloudKitSyncEnabled", @"firebaseSyncEnabled", @"shouldShareUsageData", @"arcMaxAutoOptInEnabled",
		@"instantLinksEnabled", @"askOnPageEnabled", @"hoverCardsEnabled",
		@"renameDownloadsEnabled"])
		[defaults setBool:NO forKey:key];
	ArcModTurnOnAppPreviews(defaults);
	[defaults setBool:YES forKey:@"hasTurnedOffGithubLiveFolder"];
	// Arc reopens your windows only when its "restore windows from previous session" setting is on. On first
	// launch Arc copies that from macOS's "Close windows when quitting an application", which is on by default,
	// so it starts off. Turn it on once (Arc's Settings can turn it off), with the per-app AppKit preference Arc
	// sets alongside it. Agent builds keep Arc's default; their tests expect fresh windows.
	if (!ArcModAgentSession().length && ![defaults boolForKey:@"ArcModRestoreWindowsDefaulted"]) {
		[defaults setBool:YES forKey:@"arc_quitAlwaysKeepsWindows"];
		[defaults setBool:YES forKey:@"NSQuitAlwaysKeepsWindows"];
		[defaults setBool:YES forKey:@"ArcModRestoreWindowsDefaulted"];
	}
	[defaults setBool:NO forKey:@"shouldSkipUnboxingVideo"]; // the start of the welcome (Onboarding.m)
	// Little Arc can become key/main but is absent from Arc's AppleScript window
	// inventory. Route external links through ordinary windows for agent sessions.
	// Otherwise on by default, once: Arc's Settings can turn it off.
	if (ArcModAgentSession().length) [defaults setBool:NO forKey:@"openExternalLinksInLittleBrowserEnabled"];
	else if (![defaults boolForKey:@"ArcModLittleArcLinksDefaulted"]) {
		[defaults setBool:YES forKey:@"openExternalLinksInLittleBrowserEnabled"];
		[defaults setBool:YES forKey:@"ArcModLittleArcLinksDefaulted"];
	}
	[defaults setDouble:0 forKey:@"datadogTracesSamplingRate"];
	ArcModLog(@"loaded into %@ (main image slide 0x%lx)", NSBundle.mainBundle.executablePath, (unsigned long)ArcModAppSlide());
	[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		ArcModLog(@"didFinishLaunching, NSApp class = %@", NSStringFromClass([NSApp class]));
		ArcModInstallHooks();
		ArcModInstallReopenHook();
		ArcModInstallPlayerWindowFix();
		// Before the AppleScript switch, which holds other apps to a setting and mustn't decide about ArcMod.
		NSString *noActions = ArcModInstallBrowserActions(ArcModOpenSettingsPane, ArcModSettingsPaneShown);
		if (noActions) ArcModLog(@"actions: left out, %@", noActions);
		ArcModInstallAppleScriptFix();
		ArcModInstallSheetQuitFix();
		ArcModRefreshAppIcon(NO);
		ArcModKeepIconAfterQuit();
		ArcModApplyAppName();
		ArcModShowAppName();
		ArcModUpdateCommand(NO, NO);
		// At most one release check a day: 15 s after launch, then whenever the hourly timer finds the last one stale.
		void (^checkIfDue)(void) = ^{
			NSDate *checked = [NSUserDefaults.standardUserDefaults objectForKey:ArcModLastUpdateCheckKey];
			if (ArcModAutomaticUpdateChecks() && !ArcModSavesData() && (![checked isKindOfClass:NSDate.class] || -checked.timeIntervalSinceNow > 20 * 60 * 60))
				ArcModCheckForUpdates(nil);
		};
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), checkIfDue);
		[NSTimer scheduledTimerWithTimeInterval:60 * 60 repeats:YES block:^(__unused NSTimer *timer) { checkIfDue(); }];
		// In low data mode, updates and previews wait. An update that was found before is fetched afterwards.
		ArcModPreviewsWait = ArcModSavesData;
		ArcModPreviewsWaitChanged();
		ArcModWatchDataLevel(^{
			ArcModPreviewsWaitChanged();
			if (!ArcModSavesData()) { checkIfDue(); ArcModInstallInBackground(); }
		});
		gLaunchedAt = CFAbsoluteTimeGetCurrent();
		gLaunch.launched = YES;
		gLaunch.plain = [note.userInfo[NSApplicationLaunchIsDefaultLaunchKey] boolValue];
		ArcModLaunchChanged();
		// Every other launch: a link or a restored window opens its own window, and may still be loading. With "restore
		// windows" on, give Arc more time first, so a slow launch doesn't get an extra window.
		int64_t fallback = [NSUserDefaults.standardUserDefaults boolForKey:@"arc_quitAlwaysKeepsWindows"] ? 3 : 1;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, fallback * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			if (!gLaunchWindowOpened) ArcModLog(@"launch: still waiting (%@, %@, %@)", gLaunch.plain ? @"a plain launch" : @"not a plain launch",
				gLaunch.restored ? @"done restoring" : @"not done restoring", gLaunch.connected ? @"engine ready" : @"engine not ready");
			ArcModEnsureLocalWindow(NO);
			gLaunchWindowChecked = YES;
		});
		// Arc rebuilds its main menu after launch; install once it has settled, and again later as a fallback.
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ArcModInstallMenu(); ArcModInstallWindowBadges(); });
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ArcModInstallMenu(); ArcModInstallWindowBadges(); });
		[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(__unused NSNotification *quit) { gQuitting = YES; ArcModCloseOnboarding(); ArcModFinishSavingBoosts(); }];
		ArcModOfferImport(30 * 60 * 10);
		[[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *event) {
			ArcModInstallWindowBadge(event.object);
		}];
	}];
}
