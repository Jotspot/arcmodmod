#import <Foundation/Foundation.h>

// Boosts without an account. Arc kept them in its makers' Firebase; it also has a store in memory, which tools/patch-local-mode.ts
// picks instead. The patches tell these functions when that store is made and when it changes, and they keep it in a file.
NSString *ArcModBoostsFile(void); // "ArcMod Boosts/Boosts.json" in ArcMod's data folder
void ArcModLoadBoosts(void *store);
void ArcModSaveBoosts(void *store);
void ArcModFinishSavingBoosts(void); // waits for a write that's under way, when quitting
