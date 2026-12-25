#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Audio session guard for the host process ("returning to the
/// foreground must not interrupt music").
///
/// install replaces three instance methods, keeping the original IMPs:
///   -[AVAudioSession setActive:withOptions:error:]
///       While the deactivation guard is on, a deactivation request is
///       skipped entirely (reported as success) when other audio is
///       playing, and the NotifyOthersOnDeactivation option is
///       stripped when it is not, so neither path can interrupt or
///       duck the user's music. Activation passes through unchanged.
///   -[AVAudioSession setCategory:withOptions:error:]
///       Pass-through, logged for diagnosis.
///   -[AppSceneViewController _performActionsForUIScene:...]
///       Pass-through, logged when the lifecycle action type is
///       non-zero. Installed only after verifying the private
///       signature (8 arguments, integer action type).
/// It also observes app/audio lifecycle notifications and logs them.
/// Every log entry is enriched with the current category, category
/// options, other-audio state and application state.
///
/// Preference (module "LCFloatingMenu", read through LCOrbitStorage):
///   audioGuardEnabled  BOOL, default YES
///
/// Host process only: in a guest process install marks itself done
/// without hooking or observing anything.
@interface LCOrbitAudioGuard : NSObject

+ (void)install;
+ (void)notification:(NSNotification *)notification;
+ (BOOL)deactivationGuardEnabled;

@end

NS_ASSUME_NONNULL_END
