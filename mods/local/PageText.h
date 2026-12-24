#import <Foundation/Foundation.h>

/// Reads downloaded web pages, for Browse for Me and 5-Second Previews.

/// Its text as HTML, in the encoding it says it's in. nil when it isn't text.
NSString *ArcModDecodedPage(NSData *data, NSString *encodingName);
/// The words on a page, without its scripts, menus, header and footer, with a new line for each block.
NSString *ArcModPageText(NSString *html);
/// The value of the first of these <meta> names that's there, whether it's a name or a property. In plain text.
NSString *ArcModPageMeta(NSString *html, NSArray<NSString *> *names);
/// The page's own title, in plain text.
NSString *ArcModPageTitle(NSString *html);
/// The picture that stands for a page: the one it names for sharing, or else its first large one.
NSURL *ArcModPagePicture(NSString *html, NSURL *address);
/// HTML's entities as characters.
NSString *ArcModWithoutEntities(NSString *text);
