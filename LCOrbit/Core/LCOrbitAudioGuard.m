#import "LCOrbitAudioGuard.h"
#import "LCOrbitHost.h"
#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"
#import <AVFAudio/AVFAudio.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <string.h>

typedef BOOL (*LCOrbitAudioSetActiveIMP)(id, SEL, BOOL, AVAudioSessionSetActiveOptions, NSError **);
typedef BOOL (*LCOrbitAudioSetCategoryIMP)(id, SEL, AVAudioSessionCategory, AVAudioSessionCategoryOptions, NSError **);
typedef void (*LCOrbitAudioLifecycleIMP)(id, SEL, id, id, id, id, id, unsigned int);

static LCOrbitAudioSetActiveIMP LCOrbitAudioOrigSetActive;
static LCOrbitAudioSetCategoryIMP LCOrbitAudioOrigSetCategory;
static LCOrbitAudioLifecycleIMP LCOrbitAudioOrigLifecycle;
static BOOL LCOrbitAudioGuardInstalled;

// Replace an instance method with a C function, remembering the
// original IMP. No-op when the class/method is missing or the hook
// is already in place.
static void LCOrbitAudioGuardReplaceMethod(Class cls, NSString *selectorName,
                                           IMP replacement, IMP *original) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!cls) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || *original) return;
    *original = method_getImplementation(method);
    class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(method));
}

// "ImageName+0xoffset" for a return address, cached per address.
static NSString *LCOrbitAudioGuardCaller(void *address) {
    if (!address) return @"unknown";
    static NSMutableDictionary<NSNumber *, NSString *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary new]; });
    NSNumber *key = @((unsigned long)address);
    @synchronized (cache) {
        NSString *cached = cache[key];
        if (cached) return cached;
        NSString *caller = @"unknown";
        Dl_info info;
        if (dladdr(address, &info) && info.dli_fname && info.dli_fbase) {
            NSString *image = [NSString stringWithUTF8String:info.dli_fname].lastPathComponent;
            caller = [NSString stringWithFormat:@"%@+0x%llx", image,
                      (unsigned long long)((uintptr_t)address - (uintptr_t)info.dli_fbase)];
        }
        cache[key] = caller;
        return caller;
    }
}

// Log one audio event with the session state attached. Logging must
// never break the audio path, so failures are swallowed.
static void LCOrbitAudioGuardLog(NSString *event, NSDictionary *details) {
    @try {
        AVAudioSession *session = AVAudioSession.sharedInstance;
        NSMutableDictionary *enriched =
            [NSMutableDictionary dictionaryWithDictionary:details ?: @{}];
        enriched[@"category"] = session.category ?: @"";
        enriched[@"categoryOptions"] = @(session.categoryOptions);
        enriched[@"otherAudioPlaying"] = @(session.isOtherAudioPlaying);
        enriched[@"appState"] = @(NSThread.isMainThread
            ? UIApplication.sharedApplication.applicationState : -1);
        [LCOrbitLog appendEvent:event details:enriched kind:@"runtime"];
    } @catch (NSException *exception) {
    }
}

static BOOL LCOrbitAudioGuardSetActive(id self, SEL _cmd, BOOL active,
                                       AVAudioSessionSetActiveOptions options,
                                       NSError **error) {
    BOOL guard = [LCOrbitAudioGuard deactivationGuardEnabled];
    BOOL stripped = NO;
    BOOL skipped = NO;
    BOOL ok;
    BOOL hasError = NO;
    if (!active && guard &&
        AVAudioSession.sharedInstance.isOtherAudioPlaying) {
        // Other audio is playing: deactivating (even without the
        // notify option) would interrupt it, so pretend success and
        // leave the session alone.
        if (error) *error = nil;
        skipped = YES;
        ok = YES;
        hasError = error != NULL;
    } else {
        stripped = !active && guard &&
            (options & AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation) != 0;
        if (stripped) {
            options &= ~AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation;
        }
        if (LCOrbitAudioOrigSetActive) {
            ok = LCOrbitAudioOrigSetActive(self, _cmd, active, options, error);
            hasError = error != NULL;
        } else {
            ok = NO;
            hasError = error != NULL;
        }
    }
    LCOrbitAudioGuardLog(@"audio-set-active", @{
        @"active": @(active),
        @"options": @(options),
        @"stripped": @(stripped),
        @"skipped": @(skipped),
        @"caller": LCOrbitAudioGuardCaller(__builtin_return_address(0)),
        @"ok": @(ok),
        @"error": (hasError && *error) ? (*error).localizedDescription : @"",
    });
    return ok;
}

static BOOL LCOrbitAudioGuardSetCategory(id self, SEL _cmd,
                                         AVAudioSessionCategory category,
                                         AVAudioSessionCategoryOptions options,
                                         NSError **error) {
    BOOL ok = LCOrbitAudioOrigSetCategory
        ? LCOrbitAudioOrigSetCategory(self, _cmd, category, options, error)
        : NO;
    LCOrbitAudioGuardLog(@"audio-set-category", @{
        @"requested": category ?: @"",
        @"requestedOptions": @(options),
        @"caller": LCOrbitAudioGuardCaller(__builtin_return_address(0)),
        @"ok": @(ok),
    });
    return ok;
}

// Private scene lifecycle forwarding on the host's scene view
// controller. Observed only; the original always runs.
static void LCOrbitAudioGuardLifecycle(id self, SEL _cmd, id scene, id fbsScene,
                                       id settingsDiff, id fromSettings,
                                       id transitionContext, unsigned int actionType) {
    if (actionType != 0) {
        LCOrbitAudioGuardLog(@"audio-lifecycle-forward", @{
            @"actionType": @(actionType),
            @"caller": LCOrbitAudioGuardCaller(__builtin_return_address(0)),
        });
    }
    if (LCOrbitAudioOrigLifecycle) {
        LCOrbitAudioOrigLifecycle(self, _cmd, scene, fbsScene, settingsDiff,
                                  fromSettings, transitionContext, actionType);
    }
}

@implementation LCOrbitAudioGuard

+ (BOOL)deactivationGuardEnabled {
    id value = [[LCOrbitStorage preferences]
        objectForKey:[LCOrbitStorage key:@"audioGuardEnabled"
                               forModule:@"LCFloatingMenu"]];
    return value ? [value boolValue] : YES;
}

+ (void)install {
    @synchronized (self) {
        if (LCOrbitAudioGuardInstalled) return;
        if (![LCOrbitHost isHostUI]) {
            // Guest process: no hooks, no observers.
            LCOrbitAudioGuardInstalled = YES;
            return;
        }
        LCOrbitAudioGuardReplaceMethod(AVAudioSession.class,
            @"setActive:withOptions:error:",
            (IMP)LCOrbitAudioGuardSetActive,
            (IMP *)&LCOrbitAudioOrigSetActive);
        LCOrbitAudioGuardReplaceMethod(AVAudioSession.class,
            @"setCategory:withOptions:error:",
            (IMP)LCOrbitAudioGuardSetCategory,
            (IMP *)&LCOrbitAudioOrigSetCategory);

        // The lifecycle hook targets a private method; verify its
        // shape (8 arguments, integer action type) before replacing.
        Class sceneController = NSClassFromString(@"AppSceneViewController");
        NSString *lifecycleSelector =
            @"_performActionsForUIScene:withUpdatedFBSScene:settingsDiff:"
            @"fromSettings:transitionContext:lifecycleActionType:";
        Method lifecycle = sceneController
            ? class_getInstanceMethod(sceneController,
                                      NSSelectorFromString(lifecycleSelector))
            : NULL;
        if (lifecycle) {
            NSMethodSignature *signature = [NSMethodSignature
                signatureWithObjCTypes:method_getTypeEncoding(lifecycle)];
            const char *actionType = NULL;
            if (signature && signature.numberOfArguments == 8) {
                actionType = [signature getArgumentTypeAtIndex:7];
            }
            if (actionType && memchr("IiQqLl", actionType[0], 6)) {
                LCOrbitAudioGuardReplaceMethod(sceneController, lifecycleSelector,
                    (IMP)LCOrbitAudioGuardLifecycle,
                    (IMP *)&LCOrbitAudioOrigLifecycle);
            }
        }

        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        NSArray<NSNotificationName> *names = @[
            UIApplicationWillEnterForegroundNotification,
            UIApplicationDidBecomeActiveNotification,
            UIApplicationWillResignActiveNotification,
            UIApplicationDidEnterBackgroundNotification,
            AVAudioSessionInterruptionNotification,
            AVAudioSessionRouteChangeNotification,
            AVAudioSessionMediaServicesWereResetNotification,
        ];
        for (NSNotificationName name in names) {
            [center addObserver:self selector:@selector(notification:)
                           name:name object:nil];
        }

        LCOrbitAudioGuardLog(@"audio-guard-installed", @{
            @"role": @"host",
            @"deactivationGuard": @(self.deactivationGuardEnabled),
            @"lifecycleForwardHook": @(LCOrbitAudioOrigLifecycle != NULL ? 1 : 0),
        });
        LCOrbitAudioGuardInstalled = YES;
    }
}

+ (void)notification:(NSNotification *)notification {
    NSMutableDictionary *details = [NSMutableDictionary
        dictionaryWithObject:notification.name ?: @"" forKey:@"name"];
    id interruptionType = notification.userInfo[AVAudioSessionInterruptionTypeKey];
    if (interruptionType) details[@"interruptionType"] = interruptionType;
    id interruptionOptions = notification.userInfo[AVAudioSessionInterruptionOptionKey];
    if (interruptionOptions) details[@"interruptionOptions"] = interruptionOptions;
    id routeReason = notification.userInfo[AVAudioSessionRouteChangeReasonKey];
    if (routeReason) details[@"routeReason"] = routeReason;
    LCOrbitAudioGuardLog(@"audio-lifecycle", details);
}

@end
