#import "LCOrbitKeepAlive.h"
#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"
#import <AVFAudio/AVFAudio.h>
#import <UIKit/UIKit.h>

@interface LCOrbitKeepAlive ()
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSTimer *watchdog;
@property (nonatomic, strong) NSDate *startedAt;
@property (nonatomic) NSUInteger tickCount;
@end

// 0.5 seconds of 44.1 kHz mono 16-bit silence as an in-memory WAV
// (44100 data bytes), built once and looped by the player.
static NSData *LCOrbitKeepAliveSilentData(void) {
    static NSData *data;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint32_t riffSize = 44136;      // 36 + data size
        uint32_t fmtSize = 16;
        uint16_t audioFormat = 1;       // PCM
        uint16_t channels = 1;
        uint32_t sampleRate = 44100;
        uint32_t byteRate = 88200;      // sampleRate * channels * bits/8
        uint16_t blockAlign = 2;        // channels * bits/8
        uint16_t bitsPerSample = 16;
        uint32_t dataSize = 44100;
        NSMutableData *wav = [NSMutableData dataWithCapacity:44144];
        [wav appendBytes:"RIFF" length:4];
        [wav appendBytes:&riffSize length:4];
        [wav appendBytes:"WAVEfmt " length:8];
        [wav appendBytes:&fmtSize length:4];
        [wav appendBytes:&audioFormat length:2];
        [wav appendBytes:&channels length:2];
        [wav appendBytes:&sampleRate length:4];
        [wav appendBytes:&byteRate length:4];
        [wav appendBytes:&blockAlign length:2];
        [wav appendBytes:&bitsPerSample length:2];
        [wav appendBytes:"data" length:4];
        [wav appendBytes:&dataSize length:4];
        [wav appendData:[NSMutableData dataWithLength:dataSize]];
        data = [wav copy];
    });
    return data;
}

static id LCOrbitKeepAlivePreference(NSString *key) {
    return [[LCOrbitStorage preferences]
        objectForKey:[LCOrbitStorage key:key forModule:@"LCFloatingMenu"]];
}

@implementation LCOrbitKeepAlive

+ (instancetype)shared {
    static LCOrbitKeepAlive *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [LCOrbitKeepAlive new];
        [shared installObservers];
    });
    return shared;
}

- (BOOL)running {
    return self.player.isPlaying;
}

- (NSTimeInterval)elapsed {
    return self.startedAt ? -self.startedAt.timeIntervalSinceNow : 0;
}

- (void)installObservers {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(didEnterBackground:)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(willEnterForeground:)
                   name:UIApplicationWillEnterForegroundNotification object:nil];
    [center addObserver:self selector:@selector(audioInterrupted:)
                   name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(mediaServicesReset:)
                   name:AVAudioSessionMediaServicesWereResetNotification object:nil];
}

- (BOOL)enabled {
    id value = LCOrbitKeepAlivePreference(@"keepAliveEnabled");
    return value ? [value boolValue] : NO;
}

- (NSInteger)limitMinutes {
    id value = LCOrbitKeepAlivePreference(@"keepAliveMinutes");
    if (!value) return 30;
    NSInteger minutes = [value integerValue];
    return minutes > 5 ? minutes : 5;
}

- (void)refreshConfiguration {
    if (self.enabled &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
        if (!self.running) {
            if (!self.startedAt) self.startedAt = NSDate.date;
            [self startPlayback];
        }
        [self armWatchdog];
    } else {
        [self stop];
    }
}

- (void)didEnterBackground:(NSNotification *)notification {
    if (!self.enabled) return;
    self.startedAt = NSDate.date;
    self.tickCount = 0;
    BOOL playing = [self startPlayback];
    [self armWatchdog];
    [LCOrbitLog appendEvent:@"keepalive-start"
                    details:@{@"playing": @(playing),
                              @"minutes": @(self.limitMinutes)}
                       kind:@"runtime"];
}

- (void)willEnterForeground:(NSNotification *)notification {
    if (self.watchdog) {
        [LCOrbitLog appendEvent:@"keepalive-stop"
                        details:@{@"reason": @"foreground"} kind:@"runtime"];
    }
    [self stop];
}

- (void)audioInterrupted:(NSNotification *)notification {
    // Only resume when the interruption ends; a began interruption
    // leaves the player paused for the watchdog to revive if needed.
    NSInteger type = [notification.userInfo[AVAudioSessionInterruptionTypeKey] integerValue];
    if (type != AVAudioSessionInterruptionTypeEnded) return;
    if (!self.enabled) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
    [self startPlayback];
    [self armWatchdog];
}

- (void)mediaServicesReset:(NSNotification *)notification {
    // The old player is unusable after a media services reset; drop it
    // so startPlayback builds a fresh one.
    self.player = nil;
    if (!self.enabled) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) return;
    [self startPlayback];
}

- (BOOL)startPlayback {
    if (!self.player) {
        NSError *error = nil;
        self.player = [[AVAudioPlayer alloc] initWithData:LCOrbitKeepAliveSilentData()
                                                    error:&error];
        if (!self.player) {
            [LCOrbitLog appendEvent:@"keepalive-player-failed"
                            details:error.localizedDescription
                               kind:@"runtime"];
            return NO;
        }
        self.player.numberOfLoops = -1;
        self.player.volume = 0;
        [self.player prepareToPlay];
    }
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    // Playback + MixWithOthers: silent keep-alive that coexists with
    // the host's own mixed silent-audio keep-alive and with the user's
    // music instead of interrupting either.
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&error];
    [session setActive:YES error:&error];
    if (error) {
        [LCOrbitLog appendEvent:@"keepalive-session-failed"
                        details:error.localizedDescription
                           kind:@"runtime"];
    }
    return [self.player play];
}

- (void)stop {
    [self.watchdog invalidate];
    self.watchdog = nil;
    if (self.player.isPlaying) [self.player stop];
    self.player = nil;
    // Options 0 on purpose: LCOrbitAudioGuard decides whether this
    // deactivation may notify other audio (it strips the notify flag
    // and skips deactivation entirely while other audio is playing).
    [AVAudioSession.sharedInstance setActive:NO
                                withOptions:0
                                      error:nil];
    self.startedAt = nil;
}

- (void)armWatchdog {
    if (self.watchdog) return;
    self.watchdog = [NSTimer scheduledTimerWithTimeInterval:30
                                                      target:self
                                                    selector:@selector(tick:)
                                                    userInfo:nil
                                                     repeats:YES];
    self.watchdog.tolerance = 5;
}

- (void)tick:(NSTimer *)timer {
    if (!self.enabled ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) {
        [self stop];
        return;
    }
    NSTimeInterval elapsed = self.elapsed;
    if (elapsed >= self.limitMinutes * 60) {
        [LCOrbitLog appendEvent:@"keepalive-limit"
                        details:@{@"elapsed": @((NSInteger)elapsed),
                                  @"minutes": @(self.limitMinutes)}
                           kind:@"runtime"];
        [self stop];
        return;
    }
    if (!self.running) {
        self.player = nil;
        [self startPlayback];
        [LCOrbitLog appendEvent:@"keepalive-revive"
                        details:@{@"elapsed": @((NSInteger)elapsed)}
                           kind:@"runtime"];
    }
    // Check less often the longer the session has been alive.
    NSTimeInterval interval = elapsed < 300 ? 30 : (elapsed < 600 ? 45 : 60);
    if (fabs(timer.timeInterval - interval) > 0.5) {
        [timer invalidate];
        self.watchdog = [NSTimer scheduledTimerWithTimeInterval:interval
                                                          target:self
                                                        selector:@selector(tick:)
                                                        userInfo:nil
                                                         repeats:YES];
        self.watchdog.tolerance = 5;
    }
    self.tickCount++;
}

@end
