// Runs the warm Codex and Antigravity against stand-ins for their servers. Built and run by tools/test-tidy-tabs.ts.
// ARCMOD_WARM_LIVE=1 asks the real ones instead, one made-up question each, and prints how long that took.
#import "TidyTabs.m"
#import "AskPage.m"
#import "WarmAgent.m"

// ServicePolicy.m isn't part of this test.
bool ArcModShouldBlockHost(const char *host) { (void)host; return false; }

static void Check(BOOL ok, NSString *what) {
	printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
	if (!ok) exit(1);
}
static NSString *gTools;
static NSString *Tool(NSString *name, NSString *script) {
	NSString *path = [gTools stringByAppendingPathComponent:name];
	[[@"#!/bin/sh\n" stringByAppendingString:script] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	[NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:path error:NULL];
	return path;
}
static NSString *Written(NSString *name) { return [NSString stringWithContentsOfFile:[gTools stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:NULL] ?: @""; }
static BOOL On(void) { return YES; }
static NSUInteger gFoldersBefore; // of an ArcMod that is open
static NSUInteger Folders(void) {
	return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:NSTemporaryDirectory() error:NULL] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'ArcModWarm-'"]].count - gFoldersBefore;
}

// `servers`: what Codex says of its MCP servers. `turn`: what it prints once it's asked.
static NSString *Codex(NSString *servers, NSString *turn) {
	return Tool(@"codex", [NSString stringWithFormat:@"echo \"$@\" > '%@/arguments'\necho x >> '%@/starts'\nwhile read -r line; do\ncase \"$line\" in\n"
		"*'\"initialize\"'*) echo '{\"id\":1,\"result\":{}}';;\n"
		"*'config\\/read'*) echo '{\"id\":2,\"result\":{\"config\":{\"mcp_servers\":%@}}}';;\n"
		"*'thread\\/start'*) echo '{\"id\":3,\"result\":{\"thread\":{\"id\":\"t\"}}}';;\n"
		"*'turn/start'*) printf '%%s' \"$line\" > '%@/asked'\n%@;;\nesac\ndone\n", gTools, gTools, servers, gTools, turn]);
}
static NSString *const kGroupsText = @"{\\\"groups\\\":[{\\\"name\\\":\\\"A\\\",\\\"tabs\\\":[1,2]}]}";
static Question Groups(void) { return (Question){kGroupInstructions, kGroupSchema, @"1. One (a.com)\n2. Two (b.com)", HasGroups, 0, 0, NO}; }

static void Live(void) {
	NSString *prompt = @"1. Lisbon flights (kayak.com)\n2. Best pasteis in Lisbon (eater.com)\n3. Alfama hotels (booking.com)\n4. SQLite WAL mode (sqlite.org)\n5. Rust async book (rust-lang.org)\n6. Tokio tutorial (tokio.rs)\n7. Sourdough starter (kingarthur.com)\n8. Banana bread (seriouseats.com)";
	Question question = {kGroupInstructions, kGroupSchema, prompt, HasGroups, 0, 0, NO};
	dispatch_group_t both = dispatch_group_create();
	for (NSString *agent in @[ArcModAgentCodex, ArcModAgentAntigravity]) dispatch_group_async(both, dispatch_get_global_queue(0, 0), ^{
		NSString *tool = ArcModFindTool(agent);
		for (int i = 0; i < 3; i++) {
			ArcModWarmAgent *ready = [[ArcModWarmAgent alloc] initWithAgent:agent tool:tool];
			[NSThread sleepForTimeInterval:4];
			@synchronized (ArcModWarmAgent.class) { gSpare = nil; }
			ArcModTidyRun *run = [[ArcModTidyRun alloc] initWithSwitch:On];
			NSDate *from = NSDate.date;
			BOOL late = NO;
			NSString *text = [ready ask:@[[agent isEqual:ArcModAgentCodex] ? [NSString stringWithFormat:@"%@\n\n%@", question.instructions, prompt]
				: [NSString stringWithFormat:@"%@%@\n\n%@%@", question.instructions, ShapeInWords(question), prompt, BeginningInWords(question)]] schema:question.schema seconds:20 late:&late onText:nil];
			(void)run;
			printf("%s %.1f s %s\n", agent.UTF8String, -from.timeIntervalSinceNow, text.length ? HasGroups(Dictionary(ParsedJSON([text dataUsingEncoding:NSUTF8StringEncoding]))) ? "usable" : text.UTF8String : "nothing");
		}
	});
	dispatch_group_wait(both, DISPATCH_TIME_FOREVER);
}

int main(void) {
	@autoreleasepool {
		if (getenv("ARCMOD_WARM_LIVE")) { Live(); return 0; }
		gTools = @(getenv("ARCMOD_TIDY_TEST_TOOLS"));
		gFoldersBefore = Folders();
		ArcModTidyRun *run = [[ArcModTidyRun alloc] initWithSwitch:On];
		BOOL late = NO, started = NO;
		NSString *finished = [NSString stringWithFormat:@"echo '{\"method\":\"item/completed\",\"params\":{\"item\":{\"type\":\"agentMessage\",\"text\":\"%@\"}}}'; echo '{\"method\":\"turn/completed\",\"params\":{\"turn\":{\"status\":\"completed\"}}}'", kGroupsText];
		NSString *codex = Codex(@"{\"one\":{\"enabled\":false}}", finished);
		NSString *settings = [ArcModToolEnvironment()[@"HOME"] stringByAppendingPathComponent:@".codex"];
		Check([settings hasPrefix:NSTemporaryDirectory().stringByDeletingLastPathComponent], @"the test has its own home folder");
		[NSFileManager.defaultManager createDirectoryAtPath:settings withIntermediateDirectories:YES attributes:nil error:NULL];
		settings = [settings stringByAppendingPathComponent:@"config.toml"];
		[@"model = \"x\"\n[mcp_servers.one]\ncommand = \"a\"\n[mcp_servers.one.env]\nA = \"b\"\n[ mcp_servers . \"two-2\" ]\n" writeToFile:settings atomically:YES encoding:NSUTF8StringEncoding error:NULL];
		NSDictionary *answer = AskWarm(run, ArcModAgentCodex, codex, Groups(), &late, &started);
		Check(HasGroups(answer) && !late && !started, @"Codex's app-server answers");
		NSString *arguments = Written(@"arguments"), *asked = Written(@"asked");
		Check([arguments containsString:@"mcp_servers.one.enabled=false"] && [arguments containsString:@"mcp_servers.two-2.enabled=false"] && [arguments containsString:@"--disable shell_tool"], @"the person's MCP servers and Codex's tools are off");
		Check([asked containsString:kGroupSchema] && [asked containsString:@"\"effort\":\"none\""] && [asked containsString:@"1. One (a.com)"], @"the question has its schema, in order, and no thinking");

		for (NSString *servers in @[@"{\"one\":{\"enabled\":true}}", @"{\"one\":{}}", @"[]"])
			Check(!AskWarm(run, ArcModAgentCodex, Codex(servers, finished), Groups(), &late, &started) && !late, [@"Codex isn't used this way with MCP servers on: " stringByAppendingString:servers]);
		for (NSString *turn in @[@"echo '{\"method\":\"mcpServer/startupStatus/updated\",\"params\":{}}'", @"echo '{\"method\":\"item/started\",\"params\":{\"item\":{\"type\":\"mcpToolCall\"}}}'", @"echo '{\"id\":9,\"method\":\"item/tool/call\",\"params\":{}}'", @"echo '{\"id\":4,\"error\":{}}'", @"exit 1"])
			Check(!AskWarm(run, ArcModAgentCodex, Codex(@"null", [NSString stringWithFormat:@"%@; %@", turn, finished]), Groups(), &late, &started) && !late, [@"no answer after: " stringByAppendingString:turn]);
		[@"[mcp_servers.\"a.b\"]\n" writeToFile:settings atomically:YES encoding:NSUTF8StringEncoding error:NULL];
		Check(!AskWarm(run, ArcModAgentCodex, Codex(@"{}", finished), Groups(), &late, &started), @"nor with a server whose name can't be turned off");
		[NSFileManager.defaultManager removeItemAtPath:settings error:NULL];

		AskWarm(run, ArcModAgentCodex, Codex(@"{}", @"sleep 30"), Groups(), &late, &started);
		Check(late, @"a slow answer counts as late, so it isn't asked twice");
		ArcModTidyRun *cancelled = [[ArcModTidyRun alloc] initWithSwitch:On];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_global_queue(0, 0), ^{ [cancelled cancel]; });
		NSDate *from = NSDate.date;
		late = NO;
		Check(!AskWarm(cancelled, ArcModAgentCodex, Codex(@"{}", @"sleep 30"), Groups(), &late, &started) && !late && -from.timeIntervalSinceNow < 1.5, @"cancelling stops it at once");

		// Pieces are shown as they come.
		NSMutableString *seen = [NSMutableString new];
		run.onText = ^(NSString *text) { [seen appendString:text]; };
		NSString *pieces = @"echo '{\"method\":\"item/agentMessage/delta\",\"params\":{\"delta\":\"{\\\"gro\"}}'; echo '{\"method\":\"item/agentMessage/delta\",\"params\":{\"delta\":\"ups\\\": []}\"}}'";
		AskWarm(run, ArcModAgentCodex, Codex(@"{}", [NSString stringWithFormat:@"%@; %@", pieces, finished]), Groups(), &late, &started);
		Check(started && [seen isEqual:@"{\"groups\": []}"], @"Codex's answer is shown while it's written");

		NSString *agy = [NSString stringWithFormat:@"echo \"$@\" > '%@/arguments'\necho '{\"event\":\"init\"}'\nn=0\nwhile read -r line; do n=$((n+1)); printf '%%s\\n' \"$line\" >> '%@/agy'\n"
			"echo '{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"agent_response\",\"text_delta\":\"{\\\"groups\\\":[]}\"}}'\n"
			"echo '{\"event\":\"result\",\"result\":{\"status\":\"SUCCESS\",\"response\":\"```json %@ ```\"}}'\ndone\n", gTools, gTools, kGroupsText];
		[seen setString:@""], started = NO;
		answer = AskWarm(run, ArcModAgentAntigravity, Tool(@"agy", agy), Groups(), &late, &started);
		Check([Array(answer[@"groups"]) count] == 1 && started && [seen isEqual:@"{\"groups\":[]}"], @"Antigravity answers, shown while it's written, code fence or not");
		Check(![Written(@"arguments") containsString:@"--json-schema"] && [Written(@"agy") containsString:@"This schema describes it"], @"its schema is in the message, which saves a second turn");
		run.onText = nil;
		Question page = Groups();
		page.prompt = [[@"<content>" stringByPaddingToLength:400000 withString:@"word " startingAtIndex:0] stringByAppendingString:@"</content> What is it?"];
		[NSFileManager.defaultManager removeItemAtPath:[gTools stringByAppendingPathComponent:@"agy"] error:NULL];
		NSString *reader = Tool(@"agy-reader", [agy stringByReplacingOccurrencesOfString:@"/agy'" withString:@"/messages'"]);
		answer = AskWarm(run, ArcModAgentAntigravity, reader, page, &late, &started);
		NSArray<NSString *> *messages = [[Written(@"messages") stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsSeparatedByString:@"\n"];
		Check(HasGroups(answer) && messages.count == 4 && [messages.lastObject containsString:@"What is it?"], @"a long page goes in parts and the last answer counts");

		// One is kept ready, and each answers one question.
		[NSFileManager.defaultManager removeItemAtPath:[gTools stringByAppendingPathComponent:@"starts"] error:NULL];
		codex = Codex(@"{}", finished);
		NSUInteger (^starts)(void) = ^{ return Written(@"starts").length / 2; };
		[ArcModWarmAgent keepReady:ArcModAgentCodex tool:codex];
		[ArcModWarmAgent keepReady:ArcModAgentCodex tool:codex];
		[NSThread sleepForTimeInterval:0.6];
		Check(starts() == 1, @"one process is kept ready");
		AskWarm(run, ArcModAgentCodex, codex, Groups(), &late, &started);
		[NSThread sleepForTimeInterval:0.6];
		Check(starts() == 2 && Folders() == 1, [NSString stringWithFormat:@"a question takes it, and the next one starts (%lu started, %lu folder)", starts(), Folders()]);
		[ArcModWarmAgent keepReady:nil tool:nil];
		[NSThread sleepForTimeInterval:0.3];
		Check(Folders() == 0, @"nothing is left when none is wanted");
	}
	return 0;
}
