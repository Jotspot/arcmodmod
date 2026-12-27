#import <Foundation/Foundation.h>

/// Easels: Arc's own window, sidebar and editor, on files in ArcMod's data folder (tools/documents-bridge.ts and LocalLibrary.swift). A tab from before
/// that, at notes.arcmod.invalid/easel/<ID>, has the editor over its page.
void ArcModInstallEasels(void);
/// NO when this isn't the Arc whose editor is known. Easels are then left as they were.
BOOL ArcModEaselsWork(void);
/// The ID in such an address, or nil.
NSString *ArcModEaselInAddress(NSURL *url);
/// For the Library: { id, title, changed (Arc's time), created }, the last changed first.
NSArray<NSDictionary *> *ArcModEasels(void);
