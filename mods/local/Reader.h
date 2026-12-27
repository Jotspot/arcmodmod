#import <AppKit/AppKit.h>

/// Reader: the article in front by itself, with Yab's finder, page and themes (ReaderPage.swift, ReaderThemes.swift). ⌥⌘R, the View menu and the site settings
/// menu open it; so does pressing them again to leave, or Esc. Its icon in the address bar changes how it looks.
void ArcModInstallReader(void);
BOOL ArcModReaderAvailable(void);
/// Whether the page in front in a window can be asked for its article, and whether it's being read.
BOOL ArcModReaderCanOpen(NSWindow *window);
BOOL ArcModReaderIsOpen(NSWindow *window);
void ArcModToggleReader(NSWindow *window);
