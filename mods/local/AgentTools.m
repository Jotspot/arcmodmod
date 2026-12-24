#import "AgentTools.h"
#import "TidyTabs.h"

// tools/agent-session.ts reads the first key before it opens a browser; without it, tools added by hand may.
static NSString *const kAllowedKey = @"ArcModAgentToolsEnabled", *const kAddedKey = @"ArcModAgentToolsAdded"; // the agents it was added to
static NSString *const kServer = @"arcmod";
static BOOL gFailed;

// The checkout this was built in holds the server. A release build has none.
static NSString *ServerPath(void) {
#ifdef ARCMOD_TOOLS
	NSString *path = [@ARCMOD_TOOLS stringByAppendingPathComponent:@"agent-mcp.ts"];
	return [NSFileManager.defaultManager fileExistsAtPath:path] ? path : nil;
#else
	return nil;
#endif
}
static NSArray<NSString *> *Added(void) {
	id added = [NSUserDefaults.standardUserDefaults objectForKey:kAddedKey];
	return [added isKindOfClass:NSArray.class] ? added : @[];
}
BOOL ArcModAgentToolsAvailable(void) { return ServerPath() && ArcModFindTool(@"bun"); }
BOOL ArcModAgentToolsOn(void) { return Added().count > 0 && [NSUserDefaults.standardUserDefaults boolForKey:kAllowedKey]; }

static BOOL Run(NSString *agent, NSArray<NSString *> *arguments) {
	NSString *tool = ArcModFindTool(agent);
	if (!tool) return NO;
	NSTask *task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:tool];
	task.arguments = arguments;
	task.environment = ArcModToolEnvironment();
	task.currentDirectoryURL = [NSURL fileURLWithPath:NSTemporaryDirectory()];
	task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	task.terminationHandler = ^(__unused NSTask *finished) { dispatch_semaphore_signal(done); };
	if (![task launchAndReturnError:NULL]) return NO;
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC))) { [task terminate]; return NO; }
	return task.terminationStatus == 0;
}
static BOOL Remove(NSString *agent) {
	return Run(agent, [agent isEqual:ArcModAgentClaude] ? @[@"mcp", @"remove", @"-s", @"user", kServer] : @[@"mcp", @"remove", kServer]);
}
static BOOL Add(NSString *agent) {
	NSArray<NSString *> *command = @[ArcModFindTool(@"bun"), ServerPath()];
	if ([agent isEqual:ArcModAgentClaude]) {
		Remove(agent); // it refuses to replace one
		return Run(agent, [@[@"mcp", @"add", @"-s", @"user", kServer, @"--"] arrayByAddingObjectsFromArray:command]);
	}
	return Run(agent, [([agent isEqual:ArcModAgentCodex] ? @[@"mcp", @"add", kServer, @"--"] : @[@"mcp", @"add", kServer]) arrayByAddingObjectsFromArray:command]);
}

void ArcModSetAgentToolsOn(BOOL on, void (^done)(void)) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("arcmod.agent-tools", DISPATCH_QUEUE_SERIAL); });
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	// Off counts at once, also for agents that are open and still have the tools.
	[defaults setBool:on forKey:kAllowedKey];
	dispatch_async(queue, ^{
		NSMutableArray<NSString *> *added = [Added() mutableCopy];
		BOOL failed = NO;
		for (NSString *agent in ArcModAgentOrder()) {
			if (on ? !ArcModAgentInstalled(agent) || !ArcModAgentToolsAvailable() : ![added containsObject:agent]) continue;
			BOOL worked = on ? Add(agent) : Remove(agent);
			failed |= !worked;
			if (worked || !on) [added removeObject:agent];
			if (worked && on) [added addObject:agent];
		}
		[defaults setObject:added forKey:kAddedKey];
		dispatch_async(dispatch_get_main_queue(), ^{
			gFailed = failed || (on && !added.count);
			done();
		});
	});
}

NSString *ArcModAgentToolsDetail(void) {
	if (!ServerPath()) return @"Needs ArcMod\u2019s source on this Mac, and this build came without it.";
	if (!ArcModFindTool(@"bun")) return @"Needs Bun (bun.sh) on this Mac.";
	if (ArcModAgentToolsOn()) {
		NSMutableArray<NSString *> *names = [NSMutableArray new];
		for (NSString *agent in Added()) if (ArcModAgentName(agent)) [names addObject:ArcModAgentName(agent)];
		return [NSString stringWithFormat:@"Added to %@%@. New chats there can open their own browser in the background, without your tabs or sign-ins.",
			[NSListFormatter localizedStringByJoiningStrings:names], gFailed ? @" (the others didn\u2019t take it)" : @""];
	}
	return gFailed ? @"Couldn\u2019t change your agents\u2019 settings. Try again, or add tools/agent-mcp.ts to them yourself."
		: @"Adds an MCP server to your coding agents, so they can open their own browser in the background, without your tabs or sign-ins.";
}
