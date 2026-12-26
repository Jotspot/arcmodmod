// Picture in picture on changing windows, with stand-ins for the engine's page. Nothing is shown.
// clang -fobjc-arc -framework AppKit -framework WebKit -o /tmp/t mods/local/AutoPicture.test.m && /tmp/t
#import "AutoPicture.m"

@interface Position : NSObject <ArcModMediaPosition>
@property (nonatomic) double playbackRate;
@property (nonatomic) BOOL endOfMedia;
@end
@implementation Position
@end
@interface Session_ : NSObject <ArcModMediaSession>
@property (nonatomic, strong) Position *position;
@property (nonatomic) BOOL out, music;
@property (nonatomic) int asked, closed;
@end
@implementation Session_
- (BOOL)requestPictureInPicture:(__unused NSError **)error { self.asked++; if (self.music || self.out) return NO; return self.out = YES; }
- (BOOL)exitPictureInPicture:(BOOL)pause error:(__unused NSError **)error { if (pause) abort(); self.closed++; BOOL was = self.out; self.out = NO; return was; }
@end
@interface Page : NSObject <ArcModMediaPage>
@property (nonatomic, strong) Session_ *mediaSession;
@property (nonatomic) BOOL full;
@end
@implementation Page
- (instancetype)init { if ((self = [super init])) { _mediaSession = [Session_ new]; _mediaSession.position = [Position new]; _mediaSession.position.playbackRate = 1; } return self; }
- (void)executeJavascript:(__unused NSString *)script completion:(void (^)(NSString *, BOOL))completion { completion(self.full ? @"true" : @"false", YES); }
@end
@interface BrowserWindow : NSWindow
@end
@implementation BrowserWindow
@end
static NSMapTable *gPages;
id ArcModPageInFront(NSWindow *window) { return window ? [gPages objectForKey:window] : nil; }
WKWebView *ArcModWebKitPage(__unused id contents) { return nil; }

static int gFailed;
static void Check(BOOL ok, const char *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what); gFailed += !ok; }
static void Turn(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]]; }

int main(void) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		gPages = [NSMapTable strongToStrongObjectsMapTable];
		NSWindow *a = [BrowserWindow new], *b = [BrowserWindow new];
		a.releasedWhenClosed = b.releasedWhenClosed = NO;
		Page *film = [Page new], *text = [Page new];
		text.mediaSession.position = nil;
		[gPages setObject:film forKey:a];
		[gPages setObject:text forKey:b];
		Leave(a); Turn();
		Check(film.mediaSession.out, "a playing video goes out");
		Return(b); Turn();
		Check(film.mediaSession.out, "it stays out in another window");
		Return(a); Turn();
		Check(!film.mediaSession.out && film.mediaSession.closed == 1, "it goes back with its page, without a pause");
		Leave(a); Return(a); Turn();
		Check(!film.mediaSession.out, "back before it went out: it stays in the page");
		film.full = YES; Leave(a); Turn();
		Check(!film.mediaSession.out, "a video in full screen is left alone");
		film.full = NO; film.mediaSession.position.playbackRate = 0; Leave(a); Turn();
		Check(film.mediaSession.asked == 1, "a paused one too");
		film.mediaSession.position.playbackRate = 1; film.mediaSession.music = YES; Leave(a); Turn(); Return(a);
		Check(film.mediaSession.closed == 1, "music has nothing to close");
		film.mediaSession.music = NO; film.mediaSession.out = YES; Leave(a); Turn(); Return(a);
		Check(film.mediaSession.out, "a picture the user opened isn't closed");
		film.mediaSession.out = NO; Leave(b); Turn();
		Check(text.mediaSession.asked == 0, "a page without media is left alone");
		// The picture is used from another app.
		film.mediaSession.out = NO, gWatched = a, gAway = NO;
		See(NO, a); Turn();
		Check(film.mediaSession.out, "another app in front: the video goes out");
		UsePicture(YES); See(YES, a); Turn();
		Check(film.mediaSession.out, "a click on the picture leaves it out");
		See(YES, a); See(NO, a); Turn();
		Check(film.mediaSession.out && !gHandling, "and so does going on in the other app");
		UsePicture(YES); See(YES, a); UsePicture(NO); See(YES, a); Turn();
		Check(!film.mediaSession.out, "a press in the browser window brings it back");
		See(NO, a); Turn(); See(YES, a); Turn();
		Check(!film.mediaSession.out, "coming back by the Dock too");
		See(NO, a); Turn(); UsePicture(YES); See(YES, b); Turn();
		Check(film.mediaSession.out && !gHandling && gWatched == b, "another browser window counts as one");
		See(YES, a); Turn();
		Check(!film.mediaSession.out, "and then back at its page it goes in");
		[NSUserDefaults.standardUserDefaults setVolatileDomain:@{kOffKey: @YES} forName:NSArgumentDomain];
		int asked = film.mediaSession.asked; Leave(a); Turn();
		Check(film.mediaSession.asked == asked, "nothing with the setting off");
	}
	return gFailed > 0;
}
