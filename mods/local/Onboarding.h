#import <AppKit/AppKit.h>

/// ArcMod's welcome: Arc's own onboarding, without its account step (Onboarding.m). Showing it again starts over.
/// `importsAllowed` is no in test builds, whose import buttons stay off. `asked` is no when it comes up by itself on a first launch.
void ArcModShowOnboarding(BOOL importsAllowed, BOOL asked);
void ArcModCloseOnboarding(void);
BOOL ArcModOnboardingAvailable(void); // Arc's onboarding is the expected one
