#import "LCOrbitHost.h"
#import <objc/message.h>

@implementation LCOrbitHost
+ (id)callHostSelector:(NSString *)name {
    SEL sel=NSSelectorFromString(name);
    if(![NSUserDefaults respondsToSelector:sel]) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,sel);
}
+ (NSUserDefaults *)hostDefaults {
    id defaults=[self callHostSelector:@"lcUserDefaults"];
    return [defaults isKindOfClass:NSUserDefaults.class]?defaults:NSUserDefaults.standardUserDefaults;
}
+ (NSString *)appGroupPath { return [self callHostSelector:@"lcAppGroupPath"]; }
+ (NSString *)sharedRootName {
    NSString *group=[self appGroupPath];
    NSFileManager *fm=NSFileManager.defaultManager;
    BOOL isDirectory=NO;
    if(group.length &&
       [fm fileExistsAtPath:[group stringByAppendingPathComponent:@"LiveStore"]
                isDirectory:&isDirectory] && isDirectory)
        return @"LiveStore";
    isDirectory=NO;
    if(group.length &&
       [fm fileExistsAtPath:[group stringByAppendingPathComponent:@"LiveContainer"]
                isDirectory:&isDirectory] && isDirectory)
        return @"LiveContainer";
    return @"LiveStore";
}
+ (NSString *)sharedPathForComponent:(NSString *)component {
    NSString *group=[self appGroupPath];
    if(!group.length || !component.length) return nil;
    return [[group stringByAppendingPathComponent:[self sharedRootName]]
        stringByAppendingPathComponent:component];
}
+ (NSDictionary *)guestInfo { return [self callHostSelector:@"guestAppInfo"]; }
+ (NSString *)guestIdentifier {
    return [self callHostSelector:@"lcGuestAppId"] ?: NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
}
+ (UIWindowScene *)activeScene {
    if(@available(iOS 13.0,*)) {
        for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
            if([scene isKindOfClass:UIWindowScene.class] &&
               scene.activationState==UISceneActivationStateForegroundActive)
                return (UIWindowScene *)scene;
    }
    return nil;
}
+ (BOOL)isHostUI {
    // A Guest has guestAppInfo even when its bundle lives in the shared App
    // Group, so its absence is the only reliable "we are the LC host" signal.
    if([self guestInfo]) return NO;
    NSBundle *hostBundle=[self callHostSelector:@"lcMainBundle"];
    if(![hostBundle isKindOfClass:NSBundle.class] ||
       ![hostBundle.bundlePath isEqualToString:NSBundle.mainBundle.bundlePath]) return NO;
    // isLiveProcess is the SideStore/LiveProcess guest container; still a guest.
    SEL process=NSSelectorFromString(@"isLiveProcess");
    if(![NSUserDefaults respondsToSelector:process]) return NO;
    if(((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,process)) return NO;
    // Legacy opt-in flag. Kept for diagnostics only: a host that already has
    // the dylib injected (SideStore global tweaks, manual install) must still
    // get the host-only settings, otherwise new users never see 开启多任务.
    (void)[[self hostDefaults] boolForKey:@"LCLoadTweaksToSelf"];
    return YES;
}
+ (BOOL)isSupportedGuest {
    if(![self activeScene] || ![self guestInfo]) return NO;
    SEL side=NSSelectorFromString(@"isSideStore");
    SEL process=NSSelectorFromString(@"isLiveProcess");
    if(![NSUserDefaults respondsToSelector:process]) return NO;
    // LiveStore has no isSideStore selector and is never a SideStore
    // guest container; a missing selector means NO, not unsupported.
    BOOL isSideStore=[NSUserDefaults respondsToSelector:side] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,side);
    return !isSideStore &&
           !((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,process);
}
@end
