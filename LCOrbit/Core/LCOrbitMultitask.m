#import "LCOrbitMultitask.h"
#import "LCOrbitHost.h"
#import "LCOrbitStorage.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

NSString *const LCOrbitMultitaskLaunchFailedNotification=@"LCOrbitMultitaskLaunchFailed";
NSString *const LCOrbitMultitaskMenuRequestedNotification=@"LCOrbitMultitaskMenuRequested";
NSString *const LCOrbitMultitaskConfigurationChangedNotification=@"LCOrbitMultitaskConfigurationChanged";
static NSString *const EnabledKey=@"LCFloatingMenu.fullscreenMultitask";
static NSString *const SystemMenuKey=@"LCFloatingMenu.systemMultitaskMenu";
// One atomic preference chooses the new mode; absent values retain legacy behavior.
static NSString *const SwitcherModeKey=@"LCFloatingMenu.taskSwitcherMode";
static NSString *const SwitcherPresentationKey=@"LCFloatingMenu.taskSwitcherPresentation";
static NSString *const PreviousModeKey=@"LCFloatingMenu.previousMultitaskMode";
static NSString *const AutoPiPKey=@"LCFloatingMenu.autoPiPApps";

@interface LCOrbitTaskWindow : NSObject
@property(nonatomic,weak) id window;
@property(nonatomic,copy) NSString *bundle, *container;
@property(nonatomic,copy) NSString *folder;
@property(nonatomic,copy) NSString *token;
@property(nonatomic) BOOL closing;
@end
@implementation LCOrbitTaskWindow @end

static NSMutableArray<LCOrbitTaskWindow *> *TaskWindows;
static __weak id ActiveWindow;
static NSUUID *PendingLaunch;
static NSDictionary *PendingGuest;
// Plugin-side bookkeeping for the native task most recently
// brought to front through this plugin (launch/activate);
// showHome/close clear it. This is only the fallback: the
// foreground scene scan below is authoritative when it can
// decide, so system-gesture scene switches are reflected too.
static NSString *ActiveNativeContainer;

static id Call(id object,NSString *name) {
    SEL selector=NSSelectorFromString(name);
    return [object respondsToSelector:selector]?((id(*)(id,SEL))objc_msgSend)(object,selector):nil;
}
static NSUserDefaults *SharedDefaults(void) { return Call(NSUserDefaults.class,@"lcSharedDefaults"); }
static BOOL Fail(NSError **error,NSString *message) {
    if(error) *error=[NSError errorWithDomain:@"LCOrbitMultitask" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}
static Class NativeWindowManager(void) {
    return NSClassFromString(@"MultitaskWindowManager") ?:
        NSClassFromString(@"LiveContainerSwiftUI.MultitaskWindowManager");
}
static Class NativeTaskManager(void) {
    return NSClassFromString(@"MultitaskManager");
}
// LiveStore native-window surface (LS naming, plugin adapts): the
// running-task registry and single-task query on MultitaskManager,
// window open/activate on MultitaskWindowManager. Hosts without the
// full surface (older LiveStore, LiveContainer) report unsupported
// and the adaptive switcher takes over.
static BOOL LSHasNativeInterfaces(void) {
    Class manager=NativeTaskManager(),window=NativeWindowManager();
    return [manager respondsToSelector:NSSelectorFromString(@"registeredContainers")] &&
        [manager respondsToSelector:NSSelectorFromString(@"runningTaskInfoWithContainer:")] &&
        [manager respondsToSelector:NSSelectorFromString(@"terminateAppWithContainer:")] &&
        [window respondsToSelector:NSSelectorFromString(@"openAppWindowWithDisplayName:dataUUID:bundleId:pidCallback:")] &&
        [window respondsToSelector:NSSelectorFromString(@"openExistingAppWindowWithDataUUID:")];
}
static BOOL LSNativeSupported(void) {
    if(!LSHasNativeInterfaces()) return NO;
    id application=Call(NSClassFromString(@"UIApplication"),@"sharedApplication");
    SEL scenes=NSSelectorFromString(@"supportsMultipleScenes");
    return [application respondsToSelector:scenes] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(application,scenes);
}
// This file is also compiled by the host-side tests against the
// macOS SDK with a stub UIKit, so UIKit is reached dynamically
// (NSClassFromString / objc_msgSend) like the rest of the file.
// UISceneActivationState: foregroundActive 0, foregroundInactive 1.
// UIWindowLevelNormal is 0.
static id SharedApplication(void) {
    return Call(NSClassFromString(@"UIApplication"),@"sharedApplication");
}
static NSInteger IntegerCall(id object,NSString *name) {
    SEL selector=NSSelectorFromString(name);
    return [object respondsToSelector:selector]?
        ((NSInteger(*)(id,SEL))objc_msgSend)(object,selector):0;
}
static double DoubleCall(id object,NSString *name) {
    SEL selector=NSSelectorFromString(name);
    return [object respondsToSelector:selector]?
        ((double(*)(id,SEL))objc_msgSend)(object,selector):0;
}
static BOOL BoolCall(id object,NSString *name) {
    SEL selector=NSSelectorFromString(name);
    return [object respondsToSelector:selector] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(object,selector);
}
// A native task scene hosts its AppSceneViewController directly
// (SwiftUI representable); a virtual task hosts it inside a
// DecoratedAppSceneViewController in the main scene. Only the
// former identifies a native scene / native active container.
static id FindNativeAppSceneVC(id controller) {
    if(!controller) return nil;
    Class decorated=NSClassFromString(@"DecoratedAppSceneViewController");
    if(decorated && [controller isKindOfClass:decorated]) return nil;
    Class sceneClass=NSClassFromString(@"AppSceneViewController");
    if(sceneClass && [controller isKindOfClass:sceneClass]) return controller;
    for(id child in Call(controller,@"childViewControllers")) {
        id found=FindNativeAppSceneVC(child);
        if(found) return found;
    }
    return FindNativeAppSceneVC(Call(controller,@"presentedViewController"));
}
static id NativeAppSceneVCInScene(id scene) {
    for(id window in Call(scene,@"windows")) {
        id found=FindNativeAppSceneVC(Call(window,@"rootViewController"));
        if(found) return found;
    }
    return nil;
}
// Authoritative native-active query, plugin-side only: scan the
// foreground-active window scene and map it to a container through
// the native AppSceneViewController's own dataUUID. Returns the
// container, @"" when the foreground scene is definitively not a
// native task scene (host home / virtual guest), or nil when the
// scan cannot decide (no foreground scene, host class absent) and
// the caller must fall back to bookkeeping.
static NSString *ForegroundNativeContainer(void) {
    if(!NSThread.isMainThread) return nil;
    if(!NSClassFromString(@"AppSceneViewController")) return nil;
    Class windowSceneClass=NSClassFromString(@"UIWindowScene");
    BOOL sawForeground=NO;
    for(id scene in Call(SharedApplication(),@"connectedScenes")) {
        if(!windowSceneClass || ![scene isKindOfClass:windowSceneClass] ||
           IntegerCall(scene,@"activationState")!=0) continue;
        sawForeground=YES;
        id appScene=NativeAppSceneVCInScene(scene);
        if(!appScene) continue;
        id container=Call(appScene,@"dataUUID");
        if([container isKindOfClass:NSString.class] && [container length])
            return container;
        return nil;
    }
    return sawForeground ? @"" : nil;
}
// The host home scene is the window scene that hosts no native
// task and has a normal-level window with a root controller
// (plugin overlay/settings windows sit above normal level).
static id HostHomeScene(void) {
    if(!NSThread.isMainThread) return nil;
    Class windowSceneClass=NSClassFromString(@"UIWindowScene");
    id best=nil;
    NSInteger bestScore=-1;
    for(id scene in Call(SharedApplication(),@"connectedScenes")) {
        if(!windowSceneClass || ![scene isKindOfClass:windowSceneClass]) continue;
        if(NativeAppSceneVCInScene(scene)) continue;
        NSInteger score=0;
        BOOL hasRoot=NO;
        for(id window in Call(scene,@"windows")) {
            if(DoubleCall(window,@"windowLevel")!=0 ||
               !Call(window,@"rootViewController"))
                continue;
            hasRoot=YES;
            if(BoolCall(window,@"isKeyWindow")) score+=2;
        }
        if(!hasRoot) continue;
        if(IntegerCall(scene,@"activationState")==1) score+=1;
        if(score>bestScore) { bestScore=score;best=scene; }
    }
    return best;
}
static void DismissTaskOverview(void) {
    Class switcher=NSClassFromString(@"LCOrbitTaskSwitcher");SEL dismiss=NSSelectorFromString(@"dismiss");
    if([switcher respondsToSelector:dismiss]) ((void(*)(id,SEL))objc_msgSend)(switcher,dismiss);
}
static NSString *CanonicalFolder(NSString *path);
static NSDictionary *NativeTask(NSDictionary *guest) {
    if(![guest isKindOfClass:NSDictionary.class] || ![guest[@"path"] isKindOfClass:NSString.class] ||
       ![guest[@"uuid"] isKindOfClass:NSString.class] || ![guest[@"folder"] isKindOfClass:NSString.class])
        return nil;
    if(!LSHasNativeInterfaces()) return nil;
    SEL query=NSSelectorFromString(@"runningTaskInfoWithContainer:");
    id info=((id(*)(id,SEL,id))objc_msgSend)(NativeTaskManager(),query,guest[@"uuid"]);
    // Virtual-window guests are registered too but carry no native
    // window registration (no bundleId); only native tasks match here.
    if(![info isKindOfClass:NSDictionary.class] || ![info[@"bundleId"] isKindOfClass:NSString.class])
        return nil;
    // The synthesized descriptor carries the guest's folder, so scope
    // must be verified against the host's own bundle resolution first;
    // otherwise a same-name guest in another scope would match and
    // could close the real task.
    Class sharedUtils=NSClassFromString(@"LCSharedUtils");
    SEL resolve=NSSelectorFromString(@"findBundleWithBundleId:isSharedAppOut:");
    if([sharedUtils respondsToSelector:resolve]) {
        bool shared=false;
        id resolved=((id(*)(id,SEL,id,bool*))objc_msgSend)(sharedUtils,resolve,guest[@"path"],&shared);
        if(![CanonicalFolder(Call(resolved,@"bundlePath")) isEqual:CanonicalFolder(guest[@"folder"])])
            return nil;
    }
    // Token must be stable across calls yet change on restart: pid
    // distinguishes generations when the host has registered it.
    NSString *token=[info[@"pid"] isKindOfClass:NSNumber.class]?
        [NSString stringWithFormat:@"ls-native-%@-%@",guest[@"uuid"],info[@"pid"]]:
        [NSString stringWithFormat:@"ls-native-%@",guest[@"uuid"]];
    // Active: the foreground-scene scan decides when it can (it
    // sees system-gesture switches the plugin did not orchestrate);
    // bookkeeping / a host-reported flag are only the fallback for
    // an inconclusive scan.
    NSString *foreground=ForegroundNativeContainer();
    BOOL active=foreground ? [foreground isEqual:guest[@"uuid"]] :
        ([ActiveNativeContainer isEqual:guest[@"uuid"]] ||
         [info[@"active"] boolValue]);
    return @{@"bundle":guest[@"path"],@"container":guest[@"uuid"],
        @"folder":guest[@"folder"],@"running":@YES,@"active":@(active),@"token":token};
}
static NSArray<NSDictionary *> *LSNativeTasks(NSArray<NSDictionary *> *inventory) {
    if(!LSHasNativeInterfaces()) return @[];
    id containers=Call(NativeTaskManager(),@"registeredContainers");
    if(![containers isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *tasks=[NSMutableArray array];
    for(id container in containers) {
        if(![container isKindOfClass:NSString.class]) continue;
        for(NSDictionary *guest in inventory) {
            if([guest[@"builtin"] boolValue] || ![guest[@"uuid"] isEqual:container]) continue;
            NSDictionary *native=NativeTask(guest);
            if(native) [tasks addObject:native];
            break;
        }
    }
    return tasks;
}
static BOOL TaskPathComponent(id value) {
    return [value isKindOfClass:NSString.class] && [value length] &&
        ![value isEqualToString:@"."] && ![value isEqualToString:@".."] &&
        [value rangeOfString:@"/"].location==NSNotFound && [value rangeOfString:@"\\"].location==NSNotFound;
}
static NSString *CanonicalFolder(id path) {
    if(![path isKindOfClass:NSString.class] || ![path length]) return nil;
    return [[path stringByStandardizingPath] stringByResolvingSymlinksInPath];
}
static BOOL MatchingNativeTask(NSDictionary *guest,NSDictionary *task) {
    NSString *folder=CanonicalFolder(guest[@"folder"]);
    return folder.length && [task[@"running"] boolValue] && [task[@"bundle"] isEqual:guest[@"path"]] &&
        [task[@"container"] isEqual:guest[@"uuid"]] && [folder isEqual:CanonicalFolder(task[@"folder"])];
}
static NSString *AutomaticPiPIdentity(NSDictionary *guest) {
    if(![guest isKindOfClass:NSDictionary.class] || [guest[@"builtin"] boolValue]) return nil;
    id identity=guest[@"identity"];
    if(![identity isKindOfClass:NSString.class]) return nil;
    NSArray *parts=[identity componentsSeparatedByString:@"/"];
    if(parts.count!=2 || ![@[@"private",@"shared"] containsObject:parts[0]] ||
       !TaskPathComponent(parts[1]) || ![parts[1] isEqual:guest[@"path"]]) return nil;
    return identity;
}
static void RefreshAutomaticPiP(void) {
    Class automatic=NSClassFromString(@"LCOrbitAutomaticPiP");
    SEL refresh=NSSelectorFromString(@"refresh");
    if([automatic respondsToSelector:refresh]) ((void(*)(id,SEL))objc_msgSend)(automatic,refresh);
}
static void SetVisible(id window,BOOL visible) {
    id scene=Call(window,@"appSceneVC");
    SEL pip=NSSelectorFromString(@"shouldIgnoreSceneUpdates");
    if([scene respondsToSelector:pip] && ((BOOL(*)(id,SEL))objc_msgSend)(scene,pip)) return;
    SEL selector=NSSelectorFromString(@"orbit_setVisible:");
    if([window respondsToSelector:selector]) ((void(*)(id,SEL,BOOL))objc_msgSend)(window,selector,visible);
}
static void FinishLaunch(NSUUID *token,NSNumber *pid,NSError *error) {
    if(PendingLaunch!=token) return;
    PendingLaunch=nil;
    PendingGuest=nil;
    if(!error && pid.intValue>0) { RefreshAutomaticPiP();return; }
    if(!error) Fail(&error,@"LC 未返回有效的多任务进程，请从 LC 检查应用。 ");
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskLaunchFailedNotification
        object:LCOrbitMultitask.class userInfo:@{@"error":error}];
}
@implementation LCOrbitMultitask
+ (BOOL)isEnabled {
    LCOrbitPreferences *defaults=[LCOrbitStorage preferences];
    id module=[defaults objectForKey:@"LCOrbit.module.FloatingMenu.enabled"];
    return [LCOrbitHost isHostUI] && (!module || [module boolValue]) && [defaults boolForKey:EnabledKey];
}
+ (BOOL)isManagingWindows {
    return [self isEnabled] && ![self usesSystemMenu] && SharedDefaults() &&
        ([self usesAdaptiveSwitcher]?![self usesNativeTaskWindows]:[SharedDefaults() integerForKey:@"LCMultitaskMode"]==0);
}
+ (BOOL)usesAdaptiveSwitcher { return [[LCOrbitStorage preferences] integerForKey:SwitcherModeKey]==2; }
+ (BOOL)usesNativeTaskWindows {
    if(![self usesAdaptiveSwitcher]||[self taskSwitcherPresentation]!=1) return NO;
    return LSNativeSupported();
}
+ (NSInteger)taskSwitcherPresentation {
    id presentation=[[LCOrbitStorage preferences] objectForKey:SwitcherPresentationKey];
    if(presentation) return [presentation integerValue]==1?1:0;
    // Existing installs keep device-based behavior until the user chooses.
    Class device=NSClassFromString(@"UIDevice");
    id current=[device respondsToSelector:@selector(currentDevice)]?((id(*)(id,SEL))objc_msgSend)(device,@selector(currentDevice)):nil;
    NSInteger idiom=[current respondsToSelector:@selector(userInterfaceIdiom)]?
        ((NSInteger(*)(id,SEL))objc_msgSend)(current,@selector(userInterfaceIdiom)):0;
    return idiom==1?1:0;
}
+ (BOOL)setTaskSwitcherPresentation:(NSInteger)presentation error:(NSError **)error {
    if(presentation!=0&&presentation!=1) return Fail(error,@"未知的任务切换呈现方式。");
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return Fail(error,@"请在 LC 主界面选择任务切换呈现方式。");
    [[LCOrbitStorage preferences] setInteger:presentation forKey:SwitcherPresentationKey];
    NSError *writeError=[LCOrbitStorage lastError];
    if(writeError) { if(error) *error=writeError;return NO; }
    DismissTaskOverview();
    if([self respondsToSelector:@selector(refreshPresentation)]) [self refreshPresentation];
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification object:self];
    return YES;
}
+ (BOOL)usesSystemMenu {
    id mode=[[LCOrbitStorage preferences] objectForKey:SwitcherModeKey];
    return mode?[mode integerValue]==0:[[LCOrbitStorage preferences] boolForKey:SystemMenuKey];
}
+ (BOOL)shouldShowFloatingMenu {
    id module=[[LCOrbitStorage preferences] objectForKey:@"LCOrbit.module.FloatingMenu.enabled"];
    return (!module || [module boolValue]) && !([self isEnabled] && [self usesSystemMenu]);
}
+ (BOOL)setUseSystemMenu:(BOOL)system error:(NSError **)error {
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return Fail(error,@"请在 LC 主界面选择多任务菜单。");
    if(PendingLaunch) return Fail(error,@"应用正在启动，请稍后再选择多任务模式。");
    [[LCOrbitStorage preferences] setInteger:system?0:1 forKey:SwitcherModeKey];
    NSError *writeError=[LCOrbitStorage lastError];
    if(writeError) { if(error) *error=writeError;return NO; }
    DismissTaskOverview();
    if([self respondsToSelector:@selector(refreshPresentation)]) [self refreshPresentation];
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification object:self];
    RefreshAutomaticPiP();
    return YES;
}
+ (BOOL)setUseAdaptiveSwitcher:(BOOL)enabled error:(NSError **)error {
    if(!enabled) return [self setUseSystemMenu:NO error:error];
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return Fail(error,@"请在 LC 主界面选择多任务菜单。");
    if(PendingLaunch) return Fail(error,@"应用正在启动，请稍后再选择多任务模式。");
    [[LCOrbitStorage preferences] setInteger:2 forKey:SwitcherModeKey];
    NSError *writeError=[LCOrbitStorage lastError];
    if(writeError) { if(error) *error=writeError;return NO; }
    DismissTaskOverview();
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification object:self];
    if([self respondsToSelector:@selector(refreshPresentation)]) [self refreshPresentation];
    RefreshAutomaticPiP();
    return YES;
}
+ (BOOL)setEnabled:(BOOL)enabled error:(NSError **)error {
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return Fail(error,@"请在 LC 主界面调整全屏多任务。");
    if(PendingLaunch) return Fail(error,@"应用正在启动，请稍后再调整多任务模式。");
    DismissTaskOverview();
    LCOrbitPreferences *defaults=[LCOrbitStorage preferences];
    if(enabled) {
        if(!SharedDefaults() || ![self respondsToSelector:@selector(installHooksWithError:)])
            return Fail(error,@"当前 LC 未提供可用的多任务接口。");
        if(![self installHooksWithError:error]) return NO;
        [defaults setBool:YES forKey:EnabledKey];
        NSError *writeError=[LCOrbitStorage lastError];
        if(writeError) { if(error) *error=writeError;return NO; }
    } else {
        [defaults setBool:NO forKey:EnabledKey];
        NSError *writeError=[LCOrbitStorage lastError];
        if(writeError) { if(error) *error=writeError;return NO; }
        // Restore window presentation without changing user-owned LC preferences.
        if([self respondsToSelector:@selector(refreshPresentation)]) [self refreshPresentation];
    }
    // Old releases forced LC's backend and saved a snapshot. Its provenance is
    // ambiguous after manual edits; never replay it over the user's current value.
    [[LCOrbitHost hostDefaults] removeObjectForKey:PreviousModeKey];
    if(enabled && [self respondsToSelector:@selector(refreshPresentation)]) [self refreshPresentation];
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification object:self];
    RefreshAutomaticPiP();
    return YES;
}
+ (BOOL)automaticPiPEnabledForGuest:(NSDictionary *)guest {
    NSString *identity=AutomaticPiPIdentity(guest);
    id apps=[[LCOrbitStorage preferences] objectForKey:AutoPiPKey];
    return identity && [apps isKindOfClass:NSArray.class] && [apps containsObject:identity];
}
+ (BOOL)setAutomaticPiPEnabled:(BOOL)enabled forGuest:(NSDictionary *)guest error:(NSError **)error {
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return Fail(error,@"请在 LC 应用管理中设置自动画中画。");
    NSString *identity=AutomaticPiPIdentity(guest);
    if(!identity) return Fail(error,@"该项目不是可设置的 App。");
    id stored=[[LCOrbitStorage preferences] objectForKey:AutoPiPKey];
    NSMutableArray *apps=[stored isKindOfClass:NSArray.class]?[stored mutableCopy]:[NSMutableArray array];
    [apps removeObject:identity];
    if(enabled) [apps addObject:identity];
    [[LCOrbitStorage preferences] setObject:apps forKey:AutoPiPKey];
    NSError *writeError=[LCOrbitStorage lastError];
    if(writeError) { if(error) *error=writeError;return NO; }
    RefreshAutomaticPiP();
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification object:self];
    return YES;
}
+ (NSDictionary *)activeGuestForAutomaticPiP {
    if(!NSThread.isMainThread || ![self isEnabled]) return nil;
    id window=[self activeWindow],scene=Call(window,@"appSceneVC");
    SEL running=NSSelectorFromString(@"isAppRunning");
    if(![scene respondsToSelector:running] || !((BOOL(*)(id,SEL))objc_msgSend)(scene,running)) return nil;
    NSArray *inventory=Call(NSClassFromString(@"LCOrbitGuestService"),@"installedApps");
    for(LCOrbitTaskWindow *entry in TaskWindows) if(entry.window==window && entry.folder.length) {
        for(NSDictionary *guest in inventory) {
            if(AutomaticPiPIdentity(guest) && [entry.bundle isEqual:guest[@"path"]] &&
               [entry.folder isEqual:CanonicalFolder(guest[@"folder"])]) {
                // Settings belong to the App; the selected live window may use
                // a different container from the inventory's configured default.
                NSMutableDictionary *active=[guest mutableCopy];
                active[@"uuid"]=entry.container;
                return active;
            }
        }
    }
    return nil;
}
+ (NSArray *)windows {
    NSMutableArray *windows=[NSMutableArray array];
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        id window=entry.window;
        if(window) [windows addObject:window]; else [TaskWindows removeObject:entry];
    }
    return windows;
}
+ (NSArray<NSDictionary *> *)runningTasks {
    if(!NSThread.isMainThread || ![self isEnabled]) return @[];
    NSArray *inventory=Call(NSClassFromString(@"LCOrbitGuestService"),@"installedApps");
    return [self runningTasksForApps:inventory?:@[]];
}
+ (NSArray<NSDictionary *> *)runningTasksForApps:(NSArray<NSDictionary *> *)inventory {
    if(!NSThread.isMainThread || ![self isEnabled]) return @[];
    NSMutableArray *tasks=[NSMutableArray array];
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        id window=entry.window,scene=Call(window,@"appSceneVC");
        SEL running=NSSelectorFromString(@"isAppRunning");
        if(entry.closing || !window || ![scene respondsToSelector:running] || !((BOOL(*)(id,SEL))objc_msgSend)(scene,running)) continue;
        for(NSDictionary *guest in inventory) {
            if([guest[@"builtin"] boolValue] || ![entry.bundle isEqual:guest[@"path"]] ||
               ![entry.folder isEqual:CanonicalFolder(guest[@"folder"])]) continue;
            NSMutableDictionary *task=[guest mutableCopy];
            task[@"uuid"]=entry.container;task[@"window"]=window;task[@"token"]=entry.token;
            task[@"active"]=@(window==ActiveWindow);task[@"native"]=@NO;
            [tasks addObject:task];
            break;
        }
    }
    id nativeTasks=LSNativeTasks(inventory);
    if([nativeTasks isKindOfClass:NSArray.class]) for(NSDictionary *native in nativeTasks) {
        if(![native isKindOfClass:NSDictionary.class] || ![native[@"token"] isKindOfClass:NSString.class]) continue;
        for(NSDictionary *guest in inventory) {
            NSMutableDictionary *task=[guest mutableCopy];
            if(!TaskPathComponent(native[@"container"])) continue;
            task[@"uuid"]=native[@"container"];
            if([guest[@"builtin"] boolValue] || !MatchingNativeTask(task,native)) continue;
            task[@"native"]=@YES;task[@"active"]=@([native[@"active"] boolValue]);task[@"token"]=native[@"token"];
            if([native[@"sceneIdentifier"] isKindOfClass:NSString.class]) task[@"sceneIdentifier"]=native[@"sceneIdentifier"];
            [tasks addObject:task];break;
        }
    }
    return tasks;
}
+ (NSDictionary *)currentTaskMatchingHandle:(NSDictionary *)handle {
    if(![handle isKindOfClass:NSDictionary.class] || ![handle[@"token"] isKindOfClass:NSString.class]) return nil;
    for(NSDictionary *task in [self runningTasks]) {
        if([task[@"token"] isEqual:handle[@"token"]] && [task[@"path"] isEqual:handle[@"path"]] &&
           [task[@"uuid"] isEqual:handle[@"uuid"]] && [CanonicalFolder(task[@"folder"]) isEqual:CanonicalFolder(handle[@"folder"])] &&
           [task[@"native"] isEqual:handle[@"native"]] && task[@"window"]==handle[@"window"]) return task;
    }
    return nil;
}
+ (BOOL)activateTask:(NSDictionary *)handle error:(NSError **)error {
    NSDictionary *task=[self currentTaskMatchingHandle:handle];
    if(!task) return Fail(error,@"这个任务已退出或重新启动，请重新打开任务切换。");
    DismissTaskOverview();
    if([task[@"native"] boolValue]) {
        Class manager=NativeWindowManager();SEL activate=NSSelectorFromString(@"openExistingAppWindowWithDataUUID:");
        if([manager respondsToSelector:activate] && ((BOOL(*)(id,SEL,id))objc_msgSend)(manager,activate,task[@"uuid"])) {
            ActiveNativeContainer=[task[@"uuid"] copy];return YES;
        }
    } else {
        id window=task[@"window"];SEL activate=NSSelectorFromString(@"orbit_activate");
        if([window respondsToSelector:activate]) { ((void(*)(id,SEL))objc_msgSend)(window,activate);return YES; }
    }
    return Fail(error,@"应用窗口暂不可激活，请稍后重试。");
}
+ (BOOL)closeTask:(NSDictionary *)handle error:(NSError **)error {
    NSDictionary *task=[self currentTaskMatchingHandle:handle];
    return task?[self closeGuest:task error:error]:Fail(error,@"这个任务已退出或重新启动，没有关闭其他任务。");
}
+ (BOOL)closeTaskFromOverview:(NSDictionary *)handle error:(NSError **)error {
    NSDictionary *task=[self currentTaskMatchingHandle:handle];
    if(!task || [task[@"native"] boolValue]) return Fail(error,@"这个任务已退出或发生变化。");
    return [self closeGuest:task dismissOverview:NO error:error];
}
+ (id)activeWindow { return [self isEnabled]?ActiveWindow:nil; }
+ (void)recordWindow:(id)window bundle:(NSString *)bundle container:(NSString *)container {
    if(!window || !TaskPathComponent(bundle) || !TaskPathComponent(container)) return;
    if(!TaskWindows) TaskWindows=[NSMutableArray array];
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        if(!entry.window) [TaskWindows removeObject:entry];
        else if(entry.window==window) return;
    }
    LCOrbitTaskWindow *entry=[LCOrbitTaskWindow new];entry.window=window;entry.token=NSUUID.UUID.UUIDString;
    if([PendingGuest[@"path"] isEqual:bundle] && [PendingGuest[@"uuid"] isEqual:container])
        entry.folder=CanonicalFolder(PendingGuest[@"folder"]);
    if(!entry.folder) {
        Class utils=NSClassFromString(@"LCSharedUtils");
        SEL find=NSSelectorFromString(@"findBundleWithBundleId:isSharedAppOut:");
        if([utils respondsToSelector:find]) {
            bool shared=false;
            NSBundle *bundleInfo=((id(*)(id,SEL,id,bool*))objc_msgSend)(utils,find,bundle,&shared);
            entry.folder=CanonicalFolder(bundleInfo.bundlePath);
        }
    }
    entry.bundle=bundle;entry.container=container;[TaskWindows addObject:entry];
}
+ (void)forgetWindow:(id)window {
    BOOL changed=NO;
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        if(!entry.window || entry.window==window) {
            [TaskWindows removeObject:entry];
            changed=YES;
        }
    }
    if(ActiveWindow==window) { ActiveWindow=nil;changed=YES; }
    // Module shutdown calls forgetWindow:nil even if no weak entry expired.
    // Reconcile the auto-PiP opt-in immediately in that case as well.
    RefreshAutomaticPiP();
    if(changed) {
        // Scene cleanup may still be running. Redraw after LC finishes it.
        dispatch_async(dispatch_get_main_queue(), ^{
            NSDictionary *info=window?@{@"exitedWindow":window}:nil;
            [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskConfigurationChangedNotification
                object:self userInfo:info];
        });
    }
}
+ (void)didActivateWindow:(id)window {
    if(![self isEnabled]) return;
    if([self isManagingWindows]) for(id other in [self windows]) if(other!=window) SetVisible(other,NO);
    ActiveWindow=window;
    RefreshAutomaticPiP();
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskMenuRequestedNotification
        object:self userInfo:@{@"expanded":@NO}];
}
+ (void)didHideWindow:(id)window {
    if(ActiveWindow!=window) return;
    ActiveWindow=nil;
    RefreshAutomaticPiP();
    if([self isEnabled]) [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskMenuRequestedNotification
        object:self userInfo:@{@"expanded":@NO}];
}
+ (void)requestMenu {
    if(!NSThread.isMainThread || ![self isEnabled] || [self usesSystemMenu]) return;
    [NSNotificationCenter.defaultCenter postNotificationName:LCOrbitMultitaskMenuRequestedNotification
        object:self userInfo:@{@"expanded":@YES}];
}
+ (BOOL)isCurrentGuest:(NSDictionary *)guest {
    if(![self isEnabled] || [guest[@"builtin"] boolValue]) return NO;
    NSDictionary *native=NativeTask(guest);
    if(MatchingNativeTask(guest,native)) return [native[@"active"] boolValue];
    for(LCOrbitTaskWindow *entry in TaskWindows)
        if(entry.window && entry.window==ActiveWindow && [entry.bundle isEqual:guest[@"path"]] &&
           [entry.container isEqual:guest[@"uuid"]] && [entry.folder isEqual:CanonicalFolder(guest[@"folder"])]) return YES;
    return NO;
}
// Use LC's own PiPManager rather than creating another AVKit controller.
// Only explicit user taps request PiP; switching apps never starts it silently.
+ (BOOL)togglePiPForActiveWindow:(NSError **)error {
    if(!NSThread.isMainThread || ![self isEnabled] || ![LCOrbitHost isHostUI])
        return Fail(error,@"请在 LC 多任务界面使用画中画。");
    if(@available(iOS 16.0,*)) {} else return Fail(error,@"此系统不支持 LC 画中画。");
    DismissTaskOverview();
    id window=[self activeWindow];
    id scene=Call(window,@"appSceneVC");
    SEL running=NSSelectorFromString(@"isAppRunning");
    if(!window || ![scene respondsToSelector:running] ||
       !((BOOL(*)(id,SEL))objc_msgSend)(scene,running))
        return Fail(error,@"没有正在播放的前台任务，请先打开目标 App。");
    Class manager=NSClassFromString(@"PiPManager");
    id pip=Call(manager,@"shared");
    SEL inspect=NSSelectorFromString(@"isPiPWithDecoratedVC:");
    SEL begin=NSSelectorFromString(@"startPiPWithVC:");
    SEL stop=NSSelectorFromString(@"stopPiP");
    if(!pip || ![pip respondsToSelector:inspect] ||
       ![pip respondsToSelector:begin] || ![pip respondsToSelector:stop])
        return Fail(error,@"当前 LC 未提供兼容的画中画管理器。");
    if(((BOOL(*)(id,SEL,id))objc_msgSend)(pip,inspect,window))
        ((void(*)(id,SEL))objc_msgSend)(pip,stop);
    else ((void(*)(id,SEL,id))objc_msgSend)(pip,begin,scene);
    return YES;
}
+ (BOOL)isPiPActive {
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI]) return NO;
    id manager=Call(NSClassFromString(@"PiPManager"),@"shared");
    SEL active=NSSelectorFromString(@"isPiP");
    return [manager respondsToSelector:active] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(manager,active);
}
+ (BOOL)stopPiPIfActive:(NSError **)error {
    if(!NSThread.isMainThread || ![LCOrbitHost isHostUI])
        return Fail(error,@"请从 LC 主界面关闭画中画。");
    id manager=Call(NSClassFromString(@"PiPManager"),@"shared");
    SEL stop=NSSelectorFromString(@"stopPiP");
    if(!manager || ![manager respondsToSelector:stop])
        return Fail(error,@"当前 LC 未提供画中画关闭接口。");
    if(![self isPiPActive]) return Fail(error,@"画中画已经关闭。");
    ((void(*)(id,SEL))objc_msgSend)(manager,stop);
    return YES;
}
+ (void)showHome {
    if(![self isEnabled]) return;
    DismissTaskOverview();
    if([self usesNativeTaskWindows]) {
        // Native windows live in their own scenes. Route the host
        // UI home through its empty-host deep link (livestore://
        // routes to home), then explicitly activate the host home
        // scene session so the main scene comes forward even if
        // the deep link is only delivered, not foregrounded. Both
        // are plugin-side; minimize virtual dock windows as well.
        id dock=Call(NSClassFromString(@"MultitaskDockManager"),@"shared");
        SEL home=NSSelectorFromString(@"minimizeAllWindowsWithExcept:");
        if([dock respondsToSelector:home]) ((void(*)(id,SEL,id))objc_msgSend)(dock,home,nil);
        NSString *scheme=Call(NSUserDefaults.class,@"lcAppUrlScheme");
        id application=SharedApplication();
        if([scheme isKindOfClass:NSString.class] && scheme.length) {
            NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"%@://",scheme]];
            SEL open=NSSelectorFromString(@"openURL:options:completionHandler:");
            if(url && [application respondsToSelector:open])
                ((void(*)(id,SEL,id,id,id))objc_msgSend)(application,open,url,@{},nil);
        }
        id homeScene=HostHomeScene();
        SEL activate=NSSelectorFromString(
            @"requestSceneSessionActivation:userActivity:options:errorHandler:");
        if(homeScene && IntegerCall(homeScene,@"activationState")!=0 &&
           [application respondsToSelector:activate])
            ((void(*)(id,SEL,id,id,id,id))objc_msgSend)(application,activate,
                Call(homeScene,@"session"),nil,nil,nil);
    }
    for(id window in [self windows]) SetVisible(window,NO);
    ActiveWindow=nil;
    ActiveNativeContainer=nil;
    RefreshAutomaticPiP();
}
+ (BOOL)isRunningGuest:(NSDictionary *)guest {
    if(!NSThread.isMainThread || ![self isEnabled] || ![guest isKindOfClass:NSDictionary.class] ||
       !TaskPathComponent(guest[@"path"]) || !TaskPathComponent(guest[@"uuid"])) return NO;
    NSString *folder=CanonicalFolder(guest[@"folder"]);
    if(!folder.length) return NO;
    if(MatchingNativeTask(guest,NativeTask(guest))) return YES;
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        id window=entry.window;
        if(!window || ![entry.bundle isEqual:guest[@"path"]] ||
           ![entry.container isEqual:guest[@"uuid"]] || ![entry.folder isEqual:folder]) continue;
        id scene=Call(window,@"appSceneVC");
        SEL isRunning=NSSelectorFromString(@"isAppRunning");
        if([scene respondsToSelector:isRunning] &&
           ((BOOL(*)(id,SEL))objc_msgSend)(scene,isRunning) &&
           [window respondsToSelector:NSSelectorFromString(@"closeWindow")]) return YES;
    }
    return NO;
}
+ (BOOL)closeGuest:(NSDictionary *)guest error:(NSError **)error {
    return [self closeGuest:guest dismissOverview:YES error:error];
}
+ (BOOL)closeGuest:(NSDictionary *)guest dismissOverview:(BOOL)dismissOverview error:(NSError **)error {
    if(![self isRunningGuest:guest]) return Fail(error,@"目标任务未运行或身份已变化，未关闭其他任务。");
    if(dismissOverview) DismissTaskOverview();
    if(MatchingNativeTask(guest,NativeTask(guest))) {
        Class manager=NativeTaskManager();SEL close=NSSelectorFromString(@"terminateAppWithContainer:");
        if([manager respondsToSelector:close] && ((BOOL(*)(id,SEL,id))objc_msgSend)(manager,close,guest[@"uuid"])) {
            if([ActiveNativeContainer isEqual:guest[@"uuid"]]) ActiveNativeContainer=nil;
            return YES;
        }
        return Fail(error,@"系统窗口已经退出或暂不可关闭。");
    }
    NSString *folder=CanonicalFolder(guest[@"folder"]);
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        id window=entry.window;
        if(!window || ![entry.bundle isEqual:guest[@"path"]] ||
           ![entry.container isEqual:guest[@"uuid"]] || ![entry.folder isEqual:folder]) continue;
        // Never substitute the active task if this target has already exited.
        id scene=Call(window,@"appSceneVC");
        SEL isRunning=NSSelectorFromString(@"isAppRunning"), close=NSSelectorFromString(@"closeWindow");
        if(entry.closing) return Fail(error,@"应用正在关闭，请稍后重试。");
        if(![scene respondsToSelector:isRunning] ||
           !((BOOL(*)(id,SEL))objc_msgSend)(scene,isRunning) ||
           ![window respondsToSelector:close]) break;
        entry.closing=YES;
        ((void(*)(id,SEL))objc_msgSend)(window,close);
        return YES;
    }
    return Fail(error,@"目标任务已退出，未执行关闭操作。");
}
+ (BOOL)closeCurrentGuest {
    id window=[self activeWindow];SEL close=NSSelectorFromString(@"closeWindow");
    if(!window || ![window respondsToSelector:close]) return NO;
    ((void(*)(id,SEL))objc_msgSend)(window,close);
    return YES;
}
+ (BOOL)launchGuestCore:(NSDictionary *)guest error:(NSError **)error {
    return [self launchGuest:guest error:error];
}
+ (BOOL)launchGuestForced:(NSDictionary *)guest error:(NSError **)error {
    if(![guest isKindOfClass:NSDictionary.class]) return Fail(error,@"应用信息不完整，未启动。");
    NSMutableDictionary *forced=[guest mutableCopy];
    forced[@"launchable"]=@YES;forced[@"builtin"]=@NO;
    return [self launchGuest:forced error:error];
}
+ (NSInteger)closeAllTasks {
    NSInteger closed=0;
    for(NSDictionary *task in [self runningTasks]) {
        NSError *error=nil;
        if([self closeTask:task error:&error]) closed++;
    }
    return closed;
}
+ (BOOL)launchGuest:(NSDictionary *)guest error:(NSError **)error {
    if(!NSThread.isMainThread || ![self isEnabled]) return Fail(error,@"全屏多任务仅在已启用的 LC 宿主中可用。");
    if(![guest isKindOfClass:NSDictionary.class] || !TaskPathComponent(guest[@"path"]) ||
       !TaskPathComponent(guest[@"uuid"]) || !CanonicalFolder(guest[@"folder"]) ||
       ![guest[@"launchable"] boolValue] || [guest[@"builtin"] boolValue])
        return Fail(error,@"应用暂不可多任务启动，请先从 LC 启动。");
    if(PendingLaunch) return Fail(error,@"另一个应用正在启动，请稍后再试。");
    DismissTaskOverview();
    NSDictionary *native=NativeTask(guest);
    if(native) {
        if(!MatchingNativeTask(guest,native)) return Fail(error,@"系统任务尚未就绪或应用作用域已变化，请稍后重试。");
        Class manager=NativeWindowManager();SEL activate=NSSelectorFromString(@"openExistingAppWindowWithDataUUID:");
        if([manager respondsToSelector:activate] && ((BOOL(*)(id,SEL,id))objc_msgSend)(manager,activate,guest[@"uuid"])) {
            ActiveNativeContainer=[guest[@"uuid"] copy];return YES;
        }
        return Fail(error,@"系统窗口暂不可激活，请从系统多任务切回。");
    }
    if(![self usesAdaptiveSwitcher] && ![self usesSystemMenu] && [SharedDefaults() integerForKey:@"LCMultitaskMode"]!=0)
        return Fail(error,@"微珠全屏多任务需要虚拟窗口，请在 LC 多任务设置中选择虚拟窗口；系统模式保留 LC 当前设置。");
    for(LCOrbitTaskWindow *entry in [TaskWindows copy]) {
        if(!entry.window || ![entry.bundle isEqual:guest[@"path"]] || ![entry.container isEqual:guest[@"uuid"]]) continue;
        if(![entry.folder isEqual:CanonicalFolder(guest[@"folder"])])
            return Fail(error,@"同名容器已有其他作用域的任务，请从 LC 原入口处理。");
        if(entry.closing) return Fail(error,@"应用正在关闭，请稍后重试。");
        id scene=Call(entry.window,@"appSceneVC");
        SEL running=NSSelectorFromString(@"isAppRunning"), activate=NSSelectorFromString(@"orbit_activate");
        if(![scene respondsToSelector:running] || !((BOOL(*)(id,SEL))objc_msgSend)(scene,running) ||
           ![entry.window respondsToSelector:activate]) return Fail(error,@"应用窗口尚未就绪，请稍后再试。");
        ((void(*)(id,SEL))objc_msgSend)(entry.window,activate);
        return YES;
    }
    Class sharedUtils=NSClassFromString(@"LCSharedUtils");
    SEL owner=NSSelectorFromString(@"getContainerUsingLCSchemeWithFolderName:");
    if(![sharedUtils respondsToSelector:owner]) return Fail(error,@"当前 LC 无法检查容器占用状态，请使用 LC 原入口启动。");
    if([((id(*)(id,SEL,id))objc_msgSend)(sharedUtils,owner,guest[@"uuid"]) length])
        return Fail(error,@"此容器已在其他 LC 或任务中运行，请从 LC 原入口切回。");
    // LiveStore carries the multitask launcher in LCMultitaskLauncher;
    // LCUtils is the LiveContainer spelling of the same surface.
    Class utils=NSClassFromString(@"LCUtils") ?: NSClassFromString(@"LCMultitaskLauncher");
    SEL launch=NSSelectorFromString(@"launchMultitaskGuestApp:completionHandler:");
    if(![utils respondsToSelector:launch] || ![Call(utils,@"liveProcessBundleIdentifier") length])
        return Fail(error,@"未找到 LC 多任务启动接口或 LiveProcess 扩展，请检查 LC 安装。");
    if([self usesNativeTaskWindows]) {
        Class manager=NativeWindowManager();SEL open=NSSelectorFromString(@"openAppWindowWithDisplayName:dataUUID:bundleId:pidCallback:");
        if(![manager respondsToSelector:open]) return Fail(error,@"请更新 LC 宿主以使用系统任务窗口。");
        SEL resolve=NSSelectorFromString(@"findBundleWithBundleId:isSharedAppOut:");
        bool shared=false;
        id resolved=[sharedUtils respondsToSelector:resolve]?
            ((id(*)(id,SEL,id,bool*))objc_msgSend)(sharedUtils,resolve,guest[@"path"],&shared):nil;
        if(![CanonicalFolder(Call(resolved,@"bundlePath")) isEqual:CanonicalFolder(guest[@"folder"])])
            return Fail(error,@"目标 App 的作用域与 LC 解析结果不一致，未启动其他同名应用。");
        NSUUID *token=NSUUID.UUID;PendingLaunch=token;PendingGuest=[guest copy];
        void (^completion)(NSNumber *,NSError *)=^(NSNumber *pid,NSError *failure) {
            if(NSThread.isMainThread) FinishLaunch(token,pid,failure);
            else dispatch_async(dispatch_get_main_queue(),^{FinishLaunch(token,pid,failure);});
        };
        ActiveNativeContainer=[guest[@"uuid"] copy];
        ((void(*)(id,SEL,id,id,id,id))objc_msgSend)(manager,open,guest[@"title"]?:guest[@"path"],guest[@"uuid"],guest[@"path"],completion);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if(PendingLaunch==token) { NSError *timeout=nil;Fail(&timeout,@"系统窗口启动超时，请从 LC 检查应用状态。");FinishLaunch(token,nil,timeout); }
        });
        return YES;
    }
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    if([defaults objectForKey:@"selected"] || [defaults objectForKey:@"selectedContainer"])
        return Fail(error,@"LC 中已有待处理的启动请求，请稍后再试。");
    [defaults setBool:NO forKey:@"LCOpenSideStore"];
    [defaults removeObjectForKey:@"launchAppUrlScheme"];
    [defaults setObject:guest[@"path"] forKey:@"selected"];
    [defaults setObject:guest[@"uuid"] forKey:@"selectedContainer"];
    NSUUID *token=NSUUID.UUID;PendingLaunch=token;PendingGuest=[guest copy];
    void (^completion)(NSNumber *,NSError *)=^(NSNumber *pid,NSError *failure) {
        if(NSThread.isMainThread) FinishLaunch(token,pid,failure);
        else dispatch_async(dispatch_get_main_queue(),^{FinishLaunch(token,pid,failure);});
    };
    ((void(*)(id,SEL,id,id))objc_msgSend)(utils,launch,guest[@"title"]?:guest[@"path"],completion);
    // LCUtils consumes both keys synchronously. Do not leave restart selections on error.
    if([[defaults stringForKey:@"selected"] isEqual:guest[@"path"]] &&
       [[defaults stringForKey:@"selectedContainer"] isEqual:guest[@"uuid"]]) {
        [defaults removeObjectForKey:@"selected"];[defaults removeObjectForKey:@"selectedContainer"];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(PendingLaunch==token) {
            NSError *timeout=nil;Fail(&timeout,@"多任务启动超时，请从 LC 检查应用状态。");
            FinishLaunch(token,nil,timeout);
        }
    });
    return YES;
}
@end
