#import "WarmAgent.h"
#import "TidyTabs.h"
#import "Log.h"
#include <fcntl.h>
#include <signal.h>

// `codex exec` and `agy -p` load everything again for each question: 4-10 s, where the model itself needs 2-3. Both can also run as a
// server on their standard input: Codex's app-server, and agy's stream-json. (2026-12-24: Codex 2.0-3.7 s, agy 2.3-3.2 s.)
//
// Codex's app-server has no --ignore-user-config, so it would start the person's own MCP servers and offer them to a model that reads
// websites. They're turned off by name, Codex is asked what it made of that, and one that still has any is not used.

static const NSTimeInterval kOldest = 30 * 60; // its connection may be gone after that, or after the Mac slept

@implementation ArcModWarmAgent {
	NSString *_agent, *_tool, *_folder, *_thread;
	NSTask *_task;
	int _input;
	NSCondition *_changed;
	NSMutableData *_unread;
	BOOL _ended, _stopped, _usable;
	dispatch_semaphore_t _prepared;
	NSDate *_started;
}

static NSDictionary *AsDictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static NSString *AsString(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }
static NSString *JSON(id value) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:NULL];
	return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

#pragma mark - The one kept ready

static ArcModWarmAgent *gSpare;
static NSString *gKeptAgent, *gKeptTool;

+ (void)keepReady:(NSString *)agent tool:(NSString *)tool {
	ArcModWarmAgent *old = nil;
	@synchronized (ArcModWarmAgent.class) {
		gKeptAgent = [agent copy], gKeptTool = [tool copy];
		if (gSpare && ![gSpare fits:agent tool:tool]) old = gSpare, gSpare = nil;
		if (agent && tool && !gSpare) gSpare = [[self alloc] initWithAgent:agent tool:tool];
	}
	[old stop];
}

+ (instancetype)takeAgent:(NSString *)agent tool:(NSString *)tool {
	ArcModWarmAgent *taken = nil, *old = nil;
	@synchronized (ArcModWarmAgent.class) {
		if ([gSpare fits:agent tool:tool]) taken = gSpare, gSpare = nil;
		else if ([gKeptAgent isEqual:agent]) old = gSpare, gSpare = nil;
		if (!gSpare && gKeptAgent && gKeptTool) gSpare = [[self alloc] initWithAgent:gKeptAgent tool:gKeptTool];
	}
	[old stop];
	return taken ?: [[self alloc] initWithAgent:agent tool:tool];
}

- (BOOL)fits:(NSString *)agent tool:(NSString *)tool {
	[_changed lock];
	BOOL gone = _ended || _stopped;
	[_changed unlock];
	return !gone && [_agent isEqual:agent] && [_tool isEqual:tool] && -_started.timeIntervalSinceNow < kOldest;
}

#pragma mark - The process

- (instancetype)initWithAgent:(NSString *)agent tool:(NSString *)tool {
	if (!(self = [super init])) return nil;
	_agent = [agent copy], _tool = [tool copy], _started = NSDate.date;
	_changed = [NSCondition new], _unread = [NSMutableData new], _input = -1;
	_prepared = dispatch_semaphore_create(0);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		self->_usable = [self launch] && [self prepare];
		dispatch_semaphore_signal(self->_prepared);
		if (!self->_usable) [self stop];
	});
	return self;
}

- (void)dealloc { [self stop]; }

/// The names of the MCP servers in Codex's settings, or nil if there's one whose name -c can't take.
static NSArray<NSString *> *CodexServers(void) {
	NSString *folder = [ArcModToolEnvironment()[@"HOME"] stringByAppendingPathComponent:@".codex/config.toml"];
	NSString *settings = [NSString stringWithContentsOfFile:folder encoding:NSUTF8StringEncoding error:NULL];
	NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet new];
	NSRegularExpression *heading = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\[\\s*mcp_servers\\s*\\.\\s*(\"[^\"]*\"|'[^']*'|[A-Za-z0-9_-]+)" options:NSRegularExpressionAnchorsMatchLines error:NULL];
	for (NSTextCheckingResult *match in [heading matchesInString:settings ?: @"" options:0 range:NSMakeRange(0, settings.length)]) {
		NSString *name = [[settings substringWithRange:[match rangeAtIndex:1]] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
		if (!name.length || [name rangeOfString:@"[^A-Za-z0-9_-]" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
		[names addObject:name];
	}
	return names.array;
}

- (BOOL)isCodex { return [_agent isEqual:ArcModAgentCodex]; }

- (NSArray<NSString *> *)arguments {
	if (!self.isCodex) return @[@"--model", @"Gemini Helium (Low)", @"--disable-slash-commands", @"--input-format", @"stream-json", @"--output-format", @"stream-json", @"-p="];
	NSArray<NSString *> *servers = CodexServers();
	if (!servers) return nil;
	NSMutableArray<NSString *> *arguments = [@[@"app-server", @"-c", @"model_verbosity=low", @"-c", @"analytics.enabled=false", @"-c", @"project_doc_max_bytes=0", @"-c", @"web_search=\"disabled\""] mutableCopy];
	for (NSString *server in servers) [arguments addObjectsFromArray:@[@"-c", [NSString stringWithFormat:@"mcp_servers.%@.enabled=false", server]]];
	for (NSString *feature in @[@"shell_tool", @"unified_exec", @"apps", @"plugins", @"multi_agent", @"memories", @"hooks", @"browser_use", @"computer_use", @"image_generation"])
		[arguments addObjectsFromArray:@[@"--disable", feature]];
	return arguments;
}

- (BOOL)launch {
	NSArray<NSString *> *arguments = [self arguments];
	NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"ArcModWarm-" stringByAppendingString:NSUUID.UUID.UUIDString]];
	if (!arguments || ![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions: @0700} error:NULL]) return NO;
	NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
	NSTask *task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:_tool];
	task.arguments = arguments;
	task.currentDirectoryURL = [NSURL fileURLWithPath:folder];
	task.environment = ArcModToolEnvironment();
	task.standardInput = input;
	task.standardOutput = output;
	task.standardError = NSFileHandle.fileHandleWithNullDevice;
	__weak ArcModWarmAgent *weakSelf = self;
	output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
		NSData *more = handle.availableData;
		if (!more.length) handle.readabilityHandler = nil;
		[weakSelf received:more];
	};
	[_changed lock];
	_folder = folder;
	// Its own copy of the pipe's end, which doesn't kill ArcMod with a signal when the process is gone.
	_input = fcntl(input.fileHandleForWriting.fileDescriptor, F_DUPFD_CLOEXEC, 0);
	fcntl(_input, F_SETNOSIGPIPE, 1);
	BOOL launched = !_stopped && [task launchAndReturnError:NULL];
	if (launched) _task = task;
	[_changed unlock];
	[input.fileHandleForWriting closeFile];
	if (!launched) output.fileHandleForReading.readabilityHandler = nil;
	return launched;
}

- (void)received:(NSData *)more {
	[_changed lock];
	if (more.length) [_unread appendData:more];
	else _ended = YES;
	[_changed broadcast];
	[_changed unlock];
}

- (void)stop {
	[_changed lock];
	NSTask *task = _task;
	NSString *folder = _folder;
	int input = _input;
	_task = nil, _folder = nil, _input = -1, _stopped = YES;
	[_changed broadcast];
	[_changed unlock];
	if (input >= 0) close(input);
	pid_t pid = task.processIdentifier;
	if (pid > 1) {
		// The group, so a wrapper script's real CLI stops too.
		if (kill(-pid, SIGTERM) != 0 && task.running) kill(pid, SIGTERM);
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ if (task.running) { kill(-pid, SIGKILL); kill(pid, SIGKILL); } });
	}
	if (folder) [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
}

- (BOOL)send:(NSString *)line {
	NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
	[_changed lock];
	int input = _input >= 0 ? fcntl(_input, F_DUPFD_CLOEXEC, 0) : -1; // `stop` may close the other one meanwhile
	[_changed unlock];
	if (input < 0) return NO;
	fcntl(input, F_SETNOSIGPIPE, 1);
	const char *bytes = data.bytes;
	size_t left = data.length;
	while (left) {
		ssize_t written = write(input, bytes, left);
		if (written < 0 && errno == EINTR) continue;
		if (written <= 0) break;
		bytes += written, left -= (size_t)written;
	}
	close(input);
	return !left;
}

/// The next event, or nil when it's stopped, gone or too late.
- (NSDictionary *)nextBefore:(NSDate *)end {
	for (;;) {
		[_changed lock];
		NSData *line = nil;
		for (;;) {
			NSRange stop = _stopped ? NSMakeRange(NSNotFound, 0) : [_unread rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, _unread.length)];
			if (stop.location != NSNotFound) {
				line = [_unread subdataWithRange:NSMakeRange(0, stop.location)];
				[_unread replaceBytesInRange:NSMakeRange(0, NSMaxRange(stop)) withBytes:NULL length:0];
				break;
			}
			if (_ended || _stopped || ![_changed waitUntilDate:end]) break;
		}
		[_changed unlock];
		if (!line) return nil;
		NSDictionary *event = line.length ? AsDictionary([NSJSONSerialization JSONObjectWithData:line options:0 error:NULL]) : nil;
		if (event) return event; // anything else it prints isn't for us
	}
}

#pragma mark - Codex's app-server (JSON-RPC) and agy's stream-json

- (NSDictionary *)call:(NSString *)method number:(int)number parameters:(NSDictionary *)parameters before:(NSDate *)end {
	if (![self send:JSON(@{@"id": @(number), @"method": method, @"params": parameters})]) return nil;
	for (NSDictionary *event; (event = [self nextBefore:end]);) {
		if ([self startsServer:event]) return nil;
		if (!event[@"method"] && [event[@"id"] isEqual:@(number)]) return AsDictionary(event[@"result"]);
	}
	return nil;
}

- (BOOL)startsServer:(NSDictionary *)event {
	if (![AsString(event[@"method"]) hasPrefix:@"mcpServer/"]) return NO;
	ArcModLogLine(@"agents", @"codex started an MCP server; not used this way");
	return YES;
}

- (BOOL)prepare {
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:15];
	if (!self.isCodex) {
		NSDictionary *event;
		while ((event = [self nextBefore:end])) if ([event[@"event"] isEqual:@"init"]) return YES;
		return NO;
	}
	if (![self call:@"initialize" number:1 parameters:@{@"clientInfo": @{@"name": @"arcmod", @"version": @"1"}} before:end]) return NO;
	[self send:JSON(@{@"method": @"initialized"})];
	NSDictionary *settings = AsDictionary([self call:@"config/read" number:2 parameters:@{@"includeLayers": @NO} before:end][@"config"]);
	if (!settings) return NO;
	id servers = settings[@"mcp_servers"];
	if (servers && servers != NSNull.null && !AsDictionary(servers)) return NO;
	for (id server in AsDictionary(servers).allValues) if (![AsDictionary(server)[@"enabled"] isEqual:@NO]) return NO;
	NSDictionary *started = [self call:@"thread/start" number:3 parameters:@{@"model": @"gpt-6-luna", @"cwd": _folder ?: @"/", @"ephemeral": @YES, @"sandbox": @"read-only", @"approvalPolicy": @"never",
		@"baseInstructions": @"You answer the message with one JSON object and nothing else. You have no tools."} before:end];
	_thread = AsString(AsDictionary(started[@"thread"])[@"id"]);
	return _thread != nil;
}

- (NSString *)ask:(NSArray<NSString *> *)messages schema:(NSString *)schema seconds:(NSTimeInterval)seconds late:(BOOL *)late onText:(void (^)(NSString *))onText {
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
	NSString *answer = nil;
	if (dispatch_semaphore_wait(_prepared, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) == 0) {
		dispatch_semaphore_signal(_prepared);
		if (_usable) answer = self.isCodex ? [self askCodex:messages.lastObject schema:schema before:end onText:onText] : [self askAgy:messages before:end onText:onText];
	}
	*late = !answer && end.timeIntervalSinceNow <= 0;
	[self stop];
	return answer;
}

- (NSString *)askCodex:(NSString *)prompt schema:(NSString *)schema before:(NSDate *)end onText:(void (^)(NSString *))onText {
	NSString *message = JSON(prompt);
	if (!message) return nil;
	// The schema goes in as text: the answer's keys come in its order, which a dictionary would lose.
	NSString *line = [NSString stringWithFormat:@"{\"id\":4,\"method\":\"turn/start\",\"params\":{\"threadId\":%@,\"input\":[{\"type\":\"text\",\"text\":%@}],\"effort\":\"none\",\"outputSchema\":%@}}", JSON(_thread), message, schema];
	if (![self send:line]) return nil;
	NSString *answer = nil;
	for (NSDictionary *event; (event = [self nextBefore:end]);) {
		NSString *method = AsString(event[@"method"]);
		NSDictionary *parameters = AsDictionary(event[@"params"]), *item = AsDictionary(parameters[@"item"]);
		if (event[@"error"] || [self startsServer:event]) return nil;
		if (method && event[@"id"]) return nil; // it asks for something, such as an approval
		if (item && ![@[@"userMessage", @"agentMessage", @"reasoning"] containsObject:AsString(item[@"type"]) ?: @""]) return nil; // a tool
		if ([method isEqual:@"item/agentMessage/delta"] && onText && AsString(parameters[@"delta"])) onText(parameters[@"delta"]);
		if ([method isEqual:@"item/completed"] && [item[@"type"] isEqual:@"agentMessage"]) answer = AsString(item[@"text"]);
		if ([method isEqual:@"turn/completed"]) return [AsDictionary(parameters[@"turn"])[@"status"] isEqual:@"completed"] ? answer : nil;
	}
	return nil;
}

- (NSString *)askAgy:(NSArray<NSString *> *)messages before:(NSDate *)end onText:(void (^)(NSString *))onText {
	for (NSUInteger i = 0; i < messages.count; i++) {
		BOOL last = i + 1 == messages.count;
		NSString *line = JSON(@{@"event": @"user", @"message": @{@"role": @"user", @"content": messages[i]}});
		if (!line || ![self send:line]) return nil;
		NSMutableString *text = [NSMutableString new];
		for (NSDictionary *event;;) {
			if (!(event = [self nextBefore:end])) return nil;
			NSDictionary *step = AsDictionary(event[@"step_update"]), *result = AsDictionary(event[@"result"]);
			if (last && [step[@"step_type"] isEqual:@"agent_response"] && AsString(step[@"text_delta"])) {
				[text appendString:step[@"text_delta"]];
				if (onText) onText(step[@"text_delta"]);
			}
			if (!result) continue;
			if (![result[@"status"] isEqual:@"SUCCESS"]) return nil;
			if (last) return AsString(result[@"response"]) ?: text;
			break;
		}
	}
	return nil;
}
@end
