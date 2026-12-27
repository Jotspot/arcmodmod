#import "AgentProcesses.h"
#import "TidyTabs.h"
#include <arpa/inet.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>

static const NSUInteger kLongestLine = 32 * 1024 * 1024, kErrorsKept = 4000;

/// Bytes in, whole lines out.
@interface ArcModAgentLines : NSObject {
	NSMutableData *_rest;
}
/// Nil when a line is too long.
- (NSArray<NSString *> *)add:(NSData *)data;
@end
@implementation ArcModAgentLines
- (NSArray<NSString *> *)add:(NSData *)data {
	if (!_rest) _rest = [NSMutableData new];
	[_rest appendData:data];
	NSMutableArray<NSString *> *lines = [NSMutableArray new];
	NSUInteger from = 0, searched = _rest.length - data.length;
	NSData *end = [NSData dataWithBytes:"\n" length:1];
	for (;;) {
		NSUInteger start = MAX(from, searched);
		NSRange found = [_rest rangeOfData:end options:0 range:NSMakeRange(start, _rest.length - start)];
		if (found.location == NSNotFound) break;
		NSString *line = [[NSString alloc] initWithData:[_rest subdataWithRange:NSMakeRange(from, found.location - from)] encoding:NSUTF8StringEncoding];
		if (line.length) [lines addObject:line];
		from = NSMaxRange(found);
	}
	[_rest replaceBytesInRange:NSMakeRange(0, from) withBytes:NULL length:0];
	return _rest.length > kLongestLine ? nil : lines;
}
@end

/// A file descriptor that is written to in order, away from the main thread, and closed after the last of it.
@interface ArcModAgentPipe : NSObject
- (instancetype)initWithFile:(int)file;
- (void)write:(NSString *)text;
- (void)close;
@end
@implementation ArcModAgentPipe {
	int _file;
	dispatch_queue_t _queue;
}
- (instancetype)initWithFile:(int)file {
	if ((self = [super init])) {
		_file = file;
		_queue = dispatch_queue_create("arcmod.agents.write", DISPATCH_QUEUE_SERIAL);
		(void)fcntl(file, F_SETNOSIGPIPE, 1);
	}
	return self;
}
- (void)write:(NSString *)text {
	NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
	dispatch_async(_queue, ^{
		const char *bytes = data.bytes;
		for (NSUInteger left = data.length; left && self->_file >= 0;) {
			ssize_t wrote = write(self->_file, bytes, left);
			if (wrote < 0 && errno == EINTR) continue;
			if (wrote <= 0) return; // it has ended, which is heard elsewhere
			bytes += wrote, left -= (NSUInteger)wrote;
		}
	});
}
- (void)close {
	dispatch_async(_queue, ^{
		if (self->_file >= 0) close(self->_file);
		self->_file = -1;
	});
}
@end

@interface ArcModAgentConnection : NSObject
@property (nonatomic) NSString *token;
@property (nonatomic) ArcModAgentPipe *output;
@property (nonatomic) dispatch_source_t input;
@property (nonatomic) ArcModAgentLines *lines;
@end
@implementation ArcModAgentConnection
@end

@implementation ArcModAgentProcesses {
	void (^_event)(NSString *, NSDictionary *);
	NSMutableDictionary<NSNumber *, NSTask *> *_tasks;
	NSMutableDictionary<NSNumber *, ArcModAgentPipe *> *_inputs;
	NSMutableDictionary<NSNumber *, NSMutableArray<dispatch_block_t> *> *_waiting; // for a process to have ended
	NSMutableDictionary<NSNumber *, ArcModAgentConnection *> *_connections;
	NSMutableSet<NSString *> *_tokens;
	NSInteger _count;
	dispatch_source_t _listener;
	int _port;
}

- (instancetype)initWithFolder:(NSString *)folder event:(void (^)(NSString *, NSDictionary *))event {
	if (!(self = [super init])) return nil;
	_event = [event copy];
	_tasks = [NSMutableDictionary new], _inputs = [NSMutableDictionary new], _waiting = [NSMutableDictionary new];
	_connections = [NSMutableDictionary new], _tokens = [NSMutableSet new];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:NULL];
	_folder = folder.stringByResolvingSymlinksInPath;
	return self;
}

- (BOOL)busy { return _tasks.count > 0; }

- (BOOL)run:(NSString *)name data:(NSDictionary *)data reply:(void (^)(id, NSString *))reply {
	if ([name hasPrefix:@"file."]) [self file:[name substringFromIndex:5] data:data reply:reply];
	else if ([name isEqual:@"find"]) reply([self tool:data[@"name"]], nil);
	else if ([name isEqual:@"environment"]) reply(ArcModToolEnvironment(), nil);
	else if ([name isEqual:@"spawn"]) [self spawn:data reply:reply];
	else if ([name hasPrefix:@"process."]) [self process:[name substringFromIndex:8] data:data reply:reply];
	else if ([name hasPrefix:@"relay."]) [self relay:[name substringFromIndex:6] data:data reply:reply];
	else if ([name isEqual:@"claude.forget"]) [self forget:data[@"session"] reply:reply];
	else if ([name isEqual:@"agy.keychain"]) [self linkKeychain:reply];
	else return NO;
	return YES;
}

- (void)stop {
	for (NSTask *task in _tasks.allValues) if (task.running) kill(task.processIdentifier, SIGKILL);
	for (ArcModAgentPipe *input in _inputs.allValues) [input close];
	[_inputs removeAllObjects];
	for (NSNumber *connection in _connections.allKeys) [self drop:connection];
	[_tokens removeAllObjects];
}

#pragma mark - Files, only in the agents' own folder

// Nil for anywhere else. Antigravity's home in there has a link to the login keychain, so links are followed before looking.
- (NSString *)path:(id)asked {
	if (![asked isKindOfClass:NSString.class] || ![asked isAbsolutePath]) return nil;
	NSString *path = [asked stringByStandardizingPath];
	if ([path isEqual:_folder]) return path;
	NSString *parent = path.stringByDeletingLastPathComponent, *name = path.lastPathComponent, *rest = @"";
	// What isn't there yet can't be a link.
	while (parent.length > 1 && ![NSFileManager.defaultManager fileExistsAtPath:parent]) {
		rest = [parent.lastPathComponent stringByAppendingPathComponent:rest];
		parent = parent.stringByDeletingLastPathComponent;
	}
	parent = parent.stringByResolvingSymlinksInPath;
	if (![parent isEqual:_folder] && ![parent hasPrefix:[_folder stringByAppendingString:@"/"]]) return nil;
	return [[parent stringByAppendingPathComponent:rest] stringByAppendingPathComponent:name];
}

- (void)file:(NSString *)what data:(NSDictionary *)data reply:(void (^)(id, NSString *))reply {
	NSFileManager *files = NSFileManager.defaultManager;
	NSString *path = [self path:data[@"path"]];
	NSError *error = nil;
	if (!path) return reply(nil, @"That file isn't the agents' own.");
	if ([what isEqual:@"read"]) {
		NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
		return reply(text, text ? nil : @"The file couldn't be read.");
	}
	if ([what isEqual:@"list"]) {
		NSMutableArray *paths = [NSMutableArray new];
		for (NSString *name in [files contentsOfDirectoryAtPath:path error:NULL]) [paths addObject:[path stringByAppendingPathComponent:name]];
		return reply(paths, nil);
	}
	if ([what isEqual:@"folder"]) {
		[files createDirectoryAtPath:path withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:&error];
		return reply(@YES, error ? @"The folder couldn't be made." : nil);
	}
	if ([what isEqual:@"remove"]) {
		if ([path isEqual:_folder]) return reply(nil, @"That folder stays.");
		[files removeItemAtPath:path error:&error]; // a link itself goes, not what it leads to
		return reply(@YES, error && [files attributesOfItemAtPath:path error:NULL] ? @"The file couldn't be deleted." : nil);
	}
	if (![what isEqual:@"write"] || ![data[@"text"] isKindOfClass:NSString.class]) return reply(nil, @"Unknown.");
	[files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:NULL];
	// Never in a file others can read, not even for a moment.
	NSString *fresh = [path stringByAppendingString:@".tmp"];
	unlink(fresh.fileSystemRepresentation);
	mode_t mode = [data[@"mode"] intValue] & 0700;
	int file = open(fresh.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode ?: 0600);
	if (file < 0) return reply(nil, @"The file couldn't be written.");
	NSData *bytes = [data[@"text"] dataUsingEncoding:NSUTF8StringEncoding];
	NSFileHandle *handle = [[NSFileHandle alloc] initWithFileDescriptor:file closeOnDealloc:YES];
	BOOL done = [handle writeData:bytes error:NULL] && [handle closeAndReturnError:NULL] && rename(fresh.fileSystemRepresentation, path.fileSystemRepresentation) == 0;
	if (!done) unlink(fresh.fileSystemRepresentation);
	reply(@YES, done ? nil : @"The file couldn't be written.");
}

// Claude Code's own copy of a deleted chat.
- (void)forget:(id)session reply:(void (^)(id, NSString *))reply {
	if (![session isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:session]) return reply(nil, @"That isn't a session.");
	NSString *work = [_folder stringByAppendingPathComponent:@"work"];
	NSString *project = [work stringByReplacingOccurrencesOfString:@"[^a-zA-Z0-9]" withString:@"-" options:NSRegularExpressionSearch range:NSMakeRange(0, work.length)];
	NSString *copy = [NSString stringWithFormat:@"%@/.claude/projects/%@/%@.jsonl", ArcModToolEnvironment()[@"HOME"], project, session];
	[NSFileManager.defaultManager removeItemAtPath:copy error:NULL];
	reply(@YES, nil);
}

// Antigravity's sign-in is in the login keychain, which it looks for in its home.
- (void)linkKeychain:(void (^)(id, NSString *))reply {
	NSString *library = [_folder stringByAppendingPathComponent:@"agy/Library"], *link = [library stringByAppendingPathComponent:@"Keychains"];
	NSFileManager *files = NSFileManager.defaultManager;
	[files createDirectoryAtPath:library withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:NULL];
	if (![files attributesOfItemAtPath:link error:NULL])
		[files createSymbolicLinkAtPath:link withDestinationPath:[ArcModToolEnvironment()[@"HOME"] stringByAppendingPathComponent:@"Library/Keychains"] error:NULL];
	reply(@YES, nil);
}

#pragma mark - The CLIs

- (NSString *)tool:(id)name { return [@[ArcModAgentClaude, ArcModAgentCodex, ArcModAgentAntigravity] containsObject:name ?: @""] ? ArcModFindTool(name) : nil; }

- (void)spawn:(NSDictionary *)data reply:(void (^)(id, NSString *))reply {
	NSString *command = data[@"command"], *folder = [self path:data[@"cwd"]];
	NSArray *arguments = data[@"args"];
	NSDictionary *environment = data[@"env"];
	BOOL known = NO;
	for (NSString *agent in @[ArcModAgentClaude, ArcModAgentCodex, ArcModAgentAntigravity]) known |= [command isEqual:[self tool:agent]];
	if (!known) return reply(nil, @"Only Claude Code, Codex and Antigravity can be started.");
	if (!folder || ![arguments isKindOfClass:NSArray.class] || ![environment isKindOfClass:NSDictionary.class]) return reply(nil, @"It couldn't be started.");
	NSTask *task = [NSTask new];
	NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe], *errors = [NSPipe pipe];
	task.executableURL = [NSURL fileURLWithPath:command];
	task.arguments = arguments, task.environment = environment;
	task.currentDirectoryURL = [NSURL fileURLWithPath:folder isDirectory:YES];
	task.standardInput = input, task.standardOutput = output, task.standardError = errors;
	NSNumber *identifier = @(++_count);
	ArcModAgentLines *lines = [ArcModAgentLines new];
	NSMutableString *said = [NSMutableString new];
	dispatch_group_t ended = dispatch_group_create();
	__weak typeof(self) weakSelf = self;
	__weak NSTask *weakTask = task;
	dispatch_group_enter(ended);
	output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
		NSData *piece = handle.availableData;
		NSArray<NSString *> *whole = [lines add:piece];
		dispatch_async(dispatch_get_main_queue(), ^{
			typeof(self) strong = weakSelf;
			if (strong) for (NSString *line in whole) strong->_event(@"process", @{@"id": identifier, @"line": line});
		});
		if (!whole) [weakTask terminate];
		if (piece.length) return;
		handle.readabilityHandler = nil;
		dispatch_group_leave(ended);
	};
	dispatch_group_enter(ended);
	errors.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
		NSData *piece = handle.availableData;
		if (!piece.length) {
			handle.readabilityHandler = nil;
			dispatch_group_leave(ended);
			return;
		}
		@synchronized (said) {
			[said appendString:[[NSString alloc] initWithData:piece encoding:NSUTF8StringEncoding] ?: @""];
			if (said.length > kErrorsKept) [said deleteCharactersInRange:NSMakeRange(0, said.length - kErrorsKept)];
		}
	};
	task.terminationHandler = ^(NSTask *done) {
		// A process it left behind can hold its output open.
		dispatch_group_wait(ended, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
		int code = done.terminationStatus;
		dispatch_async(dispatch_get_main_queue(), ^{
			typeof(self) strong = weakSelf;
			if (!strong) return;
			[strong->_inputs[identifier] close];
			strong->_inputs[identifier] = nil, strong->_tasks[identifier] = nil;
			NSString *words;
			@synchronized (said) { words = [said copy]; }
			strong->_event(@"process", @{@"id": identifier, @"code": @(code), @"stderr": words});
			NSArray<dispatch_block_t> *waiting = strong->_waiting[identifier];
			strong->_waiting[identifier] = nil;
			for (dispatch_block_t each in waiting) each();
		});
	};
	if (![task launchAndReturnError:NULL]) {
		output.fileHandleForReading.readabilityHandler = errors.fileHandleForReading.readabilityHandler = nil;
		return reply(nil, @"It couldn't be started.");
	}
	_tasks[identifier] = task;
	_inputs[identifier] = [[ArcModAgentPipe alloc] initWithFile:fcntl(input.fileHandleForWriting.fileDescriptor, F_DUPFD_CLOEXEC, 0)];
	[input.fileHandleForWriting closeAndReturnError:NULL];
	reply(identifier, nil);
}

- (void)process:(NSString *)what data:(NSDictionary *)data reply:(void (^)(id, NSString *))reply {
	NSNumber *identifier = [data[@"id"] isKindOfClass:NSNumber.class] ? data[@"id"] : @0;
	if ([what isEqual:@"write"]) [_inputs[identifier] write:[data[@"text"] isKindOfClass:NSString.class] ? data[@"text"] : @""];
	else if ([what isEqual:@"end"]) {
		[_inputs[identifier] close];
		_inputs[identifier] = nil;
	} else if ([what isEqual:@"kill"]) {
		NSTask *task = _tasks[identifier];
		if (!task) return reply(@YES, nil);
		if (!_waiting[identifier]) _waiting[identifier] = [NSMutableArray new];
		[_waiting[identifier] addObject:^{ reply(@YES, nil); }];
		[task terminate];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (task.running) kill(task.processIdentifier, SIGKILL); });
		return;
	}
	reply(@YES, nil);
}

#pragma mark - The agent's tools

// A port that only this Mac can reach. Each CLI's relay begins with a random token of its own; a connection that doesn't is closed.
- (BOOL)listen {
	if (_listener) return YES;
	int server = socket(AF_INET, SOCK_STREAM, 0);
	struct sockaddr_in place = {.sin_len = sizeof place, .sin_family = AF_INET, .sin_port = 0, .sin_addr = {htonl(INADDR_LOOPBACK)}};
	socklen_t size = sizeof place;
	if (server < 0) return NO;
	(void)fcntl(server, F_SETFD, FD_CLOEXEC);
	(void)fcntl(server, F_SETFL, O_NONBLOCK);
	if (bind(server, (struct sockaddr *)&place, size) || listen(server, 8) || getsockname(server, (struct sockaddr *)&place, &size)) {
		close(server);
		return NO;
	}
	_port = ntohs(place.sin_port);
	_listener = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)server, 0, dispatch_get_main_queue());
	__weak typeof(self) weakSelf = self;
	dispatch_source_set_event_handler(_listener, ^{
		int file = accept(server, NULL, NULL);
		if (file >= 0) [weakSelf accept:file];
	});
	dispatch_source_set_cancel_handler(_listener, ^{ close(server); });
	dispatch_resume(_listener);
	return YES;
}

- (void)accept:(int)file {
	(void)fcntl(file, F_SETFD, FD_CLOEXEC);
	(void)fcntl(file, F_SETFL, 0);
	NSNumber *identifier = @(++_count);
	ArcModAgentConnection *connection = [ArcModAgentConnection new];
	connection.lines = [ArcModAgentLines new];
	connection.output = [[ArcModAgentPipe alloc] initWithFile:file];
	int reading = fcntl(file, F_DUPFD_CLOEXEC, 0);
	dispatch_source_t input = connection.input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)reading, 0, dispatch_get_main_queue());
	__weak typeof(self) weakSelf = self;
	dispatch_source_set_event_handler(input, ^{
		NSMutableData *piece = [NSMutableData dataWithLength:65536];
		ssize_t got = read(reading, piece.mutableBytes, piece.length);
		if (got < 0 && errno == EINTR) return;
		if (got <= 0) return [weakSelf drop:identifier];
		piece.length = (NSUInteger)got;
		[weakSelf connection:identifier heard:piece];
	});
	dispatch_source_set_cancel_handler(input, ^{ close(reading); });
	_connections[identifier] = connection;
	dispatch_resume(input);
	// One that never says its token doesn't stay.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		typeof(self) strong = weakSelf;
		if (strong && strong->_connections[identifier] && !strong->_connections[identifier].token) [strong drop:identifier];
	});
}

- (void)connection:(NSNumber *)identifier heard:(NSData *)piece {
	ArcModAgentConnection *connection = _connections[identifier];
	NSArray<NSString *> *lines = [connection.lines add:piece];
	if (!lines) return [self drop:identifier];
	for (NSString *line in lines) {
		if (connection.token) _event(@"relay", @{@"token": connection.token, @"connection": identifier, @"line": line});
		else if ([_tokens containsObject:line]) connection.token = line;
		else return [self drop:identifier];
	}
}

- (void)drop:(NSNumber *)identifier {
	ArcModAgentConnection *connection = _connections[identifier];
	if (!connection) return;
	_connections[identifier] = nil;
	dispatch_source_cancel(connection.input);
	[connection.output close];
}

- (void)relay:(NSString *)what data:(NSDictionary *)data reply:(void (^)(id, NSString *))reply {
	if ([what isEqual:@"open"]) {
		if (![self listen]) return reply(nil, @"The agent's tools couldn't be set up.");
		unsigned char bytes[32];
		arc4random_buf(bytes, sizeof bytes);
		NSMutableString *token = [NSMutableString new];
		for (size_t at = 0; at < sizeof bytes; at++) [token appendFormat:@"%02x", bytes[at]];
		[_tokens addObject:token];
		return reply(@{@"port": @(_port), @"token": token}, nil);
	}
	if ([what isEqual:@"close"] && [data[@"token"] isKindOfClass:NSString.class]) {
		[_tokens removeObject:data[@"token"]];
		for (NSNumber *identifier in _connections.allKeys) if ([_connections[identifier].token isEqual:data[@"token"]]) [self drop:identifier];
	}
	if ([what isEqual:@"send"] && [data[@"line"] isKindOfClass:NSString.class]) {
		[_connections[data[@"connection"] ?: @0].output write:[data[@"line"] stringByAppendingString:@"\n"]];
	}
	reply(@YES, nil);
}

- (void)dealloc {
	if (_listener) dispatch_source_cancel(_listener);
}
@end
