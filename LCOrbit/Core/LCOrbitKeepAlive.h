#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Background keep-alive for the host process: a looping silent
/// AVAudioPlayer under the Playback category with MixWithOthers, so it
/// neither interrupts other audio nor conflicts with the host's own
/// mixed silent-audio keep-alive. Playback only runs while the app is
/// in the background, the preference is on, and the configured minute
/// limit has not elapsed; a watchdog timer revives playback if the
/// player stops and stops everything once the limit is reached.
///
/// Preferences (module "LCFloatingMenu", read through LCOrbitStorage):
///   keepAliveEnabled  BOOL, default NO
///   keepAliveMinutes  NSInteger, default 30, clamped to at least 5
@interface LCOrbitKeepAlive : NSObject

/// Shared instance. Creating it installs the lifecycle/audio observers;
/// playback itself starts on entering the background (or from
/// refreshConfiguration while already backgrounded).
+ (instancetype)shared;

@property (nonatomic, readonly) BOOL running;
/// Seconds since the current background session started; 0 when idle.
@property (nonatomic, readonly) NSTimeInterval elapsed;

- (BOOL)enabled;
- (NSInteger)limitMinutes;
/// Re-apply the preferences: start (or keep) playback when enabled and
/// backgrounded, stop otherwise. Call after the settings change.
- (void)refreshConfiguration;

- (void)installObservers;
- (void)didEnterBackground:(NSNotification *)notification;
- (void)willEnterForeground:(NSNotification *)notification;
- (void)audioInterrupted:(NSNotification *)notification;
- (void)mediaServicesReset:(NSNotification *)notification;

/// Configure the audio session and (re)start the silent player.
/// Returns the player's play result.
- (BOOL)startPlayback;
/// Stop the player, invalidate the watchdog and deactivate the session
/// (deactivation goes through LCOrbitAudioGuard's setActive hook).
- (void)stop;
- (void)armWatchdog;
- (void)tick:(NSTimer *)timer;

@end

NS_ASSUME_NONNULL_END
