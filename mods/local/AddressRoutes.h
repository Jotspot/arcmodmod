#import <AppKit/AppKit.h>

/// Where some addresses go instead, when Arc opens one (a link from another app, a pinned tab, the Command Bar, a help button). Links
/// clicked inside a page stay as they are, so switching accounts on Google's own page still works.
void ArcModInstallAddressRoutes(void);

/// Arc's help and release notes, which ArcMod doesn't let the engine reach (resources/local-service-policy.json): the Internet Archive's
/// copy, or our own page on GitHub for release notes and support. nil for any other address.
NSURL *ArcModHelpRoute(NSURL *url);
/// The same address with the account the user chose for that Google app, as in gemini.google.com/u/1/app. nil if it stays as it is.
/// `accounts` has a number for each app that has one, by ArcModGoogleApps' keys.
NSURL *ArcModGoogleRoute(NSURL *url, NSDictionary<NSString *, NSNumber *> *accounts);

/// Which account each Google app opens with, as a sheet. For the ArcMod tab.
void ArcModChooseGoogleAccounts(NSWindow *window);
/// A row for it under Air Traffic Control in Settings → Links, once that tab has settled.
void ArcModExtendLinksPane(NSWindow *settings);
