#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface LCOrbitHost : NSObject
+ (NSUserDefaults *)hostDefaults;
+ (nullable NSString *)appGroupPath;
// Shared App Group root folder name: LiveStore on LiveStore hosts,
// LiveContainer on LiveContainer hosts (existing directory wins;
// LiveStore when neither exists yet).
+ (NSString *)sharedRootName;
+ (nullable NSString *)sharedPathForComponent:(NSString *)component;
+ (nullable NSDictionary *)guestInfo;
+ (NSString *)guestIdentifier;
+ (nullable UIWindowScene *)activeScene;
+ (BOOL)isHostUI;
+ (BOOL)isSupportedGuest;
@end
NS_ASSUME_NONNULL_END
