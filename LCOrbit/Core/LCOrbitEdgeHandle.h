#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class LCOrbitEdgeHandle;

// What the current pan on the handle has been decided to be. The decision is
// made once, from the first decisive movement, and then sticks for the rest
// of the gesture (1.3.19 edgeHandleIntent: 0 undecided, 1 pull, 2 move).
typedef NS_ENUM(NSInteger, LCOrbitEdgeHandleIntent) {
    LCOrbitEdgeHandleIntentUndecided = 0,
    // Pulled inward: the wheel (or direct-home) owns the gesture.
    LCOrbitEdgeHandleIntentPull = 1,
    // Dragged along the edge: the handle itself is being repositioned.
    LCOrbitEdgeHandleIntentReposition = 2,
};

// The handle's hit view. Its frame is deliberately larger than the visible
// capsule (60 pt wide, at least 120 pt tall); pointInside:withEvent: narrows
// hits back down to the capsule plus a margin, on the docking side.
@interface FMEdgeHandleHitView : UIView
@property(nonatomic,assign) BOOL docksLeft;
@end

// Everything the handle cannot decide on its own is asked of the integrator
// (FMManager in batch 4). All methods are optional; without a delegate the
// handle still draws, fades, repositions and persists its side/anchor, but
// tap/hold/pull do nothing beyond that.
@protocol LCOrbitEdgeHandleDelegate <NSObject>
@optional
// A tap on the awake handle: open the background/task menu.
- (void)edgeHandleDidTap:(LCOrbitEdgeHandle *)handle;
// A tap that only woke a faded handle. The menu does not open for this tap.
- (void)edgeHandleDidWakeFromTap:(LCOrbitEdgeHandle *)handle;
// Long press on the handle: open settings.
- (void)edgeHandleDidHold:(LCOrbitEdgeHandle *)handle;
// The pan turned into an inward pull. Return YES when the wheel actually
// began; the handle then forwards update/end. Anchor is in overlay coords.
- (BOOL)edgeHandle:(LCOrbitEdgeHandle *)handle beginWheelAtAnchor:(CGPoint)anchor;
// Finger moved while the wheel is up. Point is in overlay coordinates.
- (void)edgeHandle:(LCOrbitEdgeHandle *)handle updateWheelPoint:(CGPoint)point;
// Finger lifted (or the gesture ended) with the wheel up: activate the
// hovered item, or retract when nothing is hovered.
- (void)edgeHandleDidEndWheelAndActivate:(LCOrbitEdgeHandle *)handle;
// wheelDirectHome is on and the inward pull passed the threshold on lift:
// go straight home without ever showing the wheel.
- (void)edgeHandleDidRequestDirectHome:(LCOrbitEdgeHandle *)handle;
// The handle was dragged to a new side/anchor. Both are already persisted
// (railLeft / railAnchor) before this is called.
- (void)edgeHandle:(LCOrbitEdgeHandle *)handle didRepositionToLeft:(BOOL)left anchor:(CGFloat)anchor;
// A tap in the invisible right-edge zone (edgeZoneEnabled): pop the
// background-switch menu. Falls back to edgeHandleDidTap: when unimplemented.
- (void)edgeHandleZoneDidTap:(LCOrbitEdgeHandle *)handle;
// Long press in the edge zone: open settings.
- (void)edgeHandleZoneDidHold:(LCOrbitEdgeHandle *)handle;
// Whether the integrator's wheel is currently up. The handle also tracks
// this itself from begin/end, so this is only needed when the wheel can be
// raised or dismissed by something other than the handle.
- (BOOL)edgeHandleWheelIsActive:(LCOrbitEdgeHandle *)handle;
// Whether the switch gesture is currently the wheel. The edge zone only
// exists in that mode (1.3.19: edgeZoneEnabled && switchGestureIndex == 2).
// Defaults to YES when unimplemented.
- (BOOL)edgeHandleSwitchGestureIsWheel:(LCOrbitEdgeHandle *)handle;
// The glass body of the capsule, clipped by the handle to the capsule
// outline. Return nil (or leave unimplemented) for the built-in blur.
- (nullable UIView *)edgeHandle:(LCOrbitEdgeHandle *)handle
           glassViewWithFrame:(CGRect)frame cornerRadius:(CGFloat)cornerRadius;
// Haptics go through the integrator so its strength setting applies.
// Intensity is the 1.3.19 value (0.35 on wheel begin, 0.9 on hold).
// Unimplemented: a plain medium impact at that intensity.
- (void)edgeHandle:(LCOrbitEdgeHandle *)handle performHapticWithIntensity:(CGFloat)intensity;
@end

// The stealth edge handle and its invisible full-height companion zone,
// reimplemented from the 1.3.19 behaviour. One instance owns both views
// inside the integrator's overlay view:
//
//   - drawEdgeHandle builds (or refreshes) whichever of the two is active:
//     the zone when edgeZoneEnabled, the visible capsule otherwise.
//   - The capsule can be tapped (menu, or wake when faded), long-pressed
//     (settings), pulled inward (wheel / direct-home) and dragged along
//     the edge to the other side; side and height persist across launches.
//   - Left alone it fades to edgeHandleFadedAlpha after
//     edgeHandleFadeDelay seconds when edgeHandleAutoFade is on.
//   - The zone is a clear strip on the right edge, as wide as the handle's
//     protrusion setting; tap pops the background menu, an inward pull
//     raises the wheel anchored where the finger landed, long press opens
//     settings. It never repositions and never fades.
//
// Preferences are read through LCOrbitStorage under the LCFloatingMenu
// module, with the 1.3.19 orientation rule: in landscape a "land."-prefixed
// key wins, falling back to the portrait value, then to the default.
@interface LCOrbitEdgeHandle : NSObject

@property(nonatomic,weak,readonly,nullable) UIView *overlayView;
@property(nonatomic,weak,nullable) id<LCOrbitEdgeHandleDelegate> delegate;
// The visible capsule's hit view, nil while the zone is active or torn down.
@property(nonatomic,strong,readonly,nullable) FMEdgeHandleHitView *handleView;
// The invisible right-edge strip, nil while the capsule is active.
@property(nonatomic,strong,readonly,nullable) UIView *zoneView;
@property(nonatomic,assign,readonly) BOOL faded;
@property(nonatomic,assign,readonly) LCOrbitEdgeHandleIntent intent;
// Farthest inward travel of the current pull, in points.
@property(nonatomic,assign,readonly) CGFloat pulledInward;
// Set by the integrator when it raises/dismisses the wheel itself; the
// handle keeps it in sync for pulls it starts.
@property(nonatomic,assign) BOOL wheelActive;
// Theme inputs. darkAppearance picks the rim/gradient alpha set; accentColor
// is the capsule's tint. Both default to the system appearance and blue.
@property(nonatomic,assign) BOOL darkAppearance;
@property(nonatomic,strong,nullable) UIColor *accentColor;

- (instancetype)initWithOverlayView:(UIView *)overlayView
                           delegate:(nullable id<LCOrbitEdgeHandleDelegate>)delegate;

// Builds/refreshes the active surface in the overlay. A no-op while a pull
// or the wheel is in flight, and when neither the overlay size nor the
// theme changed since the last build.
- (void)drawEdgeHandle;
// Removes both surfaces, cancels fading and any wheel the handle raised
// is left to the integrator (it is told via the end callback only when a
// gesture ends; teardown mid-wheel should be paired with its own cancel).
- (void)teardownEdgeHandle;

// Geometry, all in overlay coordinates.
- (BOOL)edgeHandleLeft;                 // persisted side (railLeft)
- (CGFloat)edgeHandleAnchor;            // persisted height ratio 0.12...0.86
- (CGFloat)edgeHandleUsableHeight;      // safe height the anchor spans
- (CGFloat)edgeHandleAnchorForY:(CGFloat)y;
- (CGPoint)edgeHandleCenter;
// Rebuilds the capsule visual for the given side (mid-drag side flip).
- (void)edgeHandleApplySide:(BOOL)left;
// Builds the capsule visual (glass, rim, gradient) inside a hit view.
- (void)edgeHandleBuildVisualInView:(UIView *)view left:(BOOL)left;
// The settings-page preview: the same capsule, centred in the host view,
// at the given (already clamped by the caller or not) reach/length/alpha.
+ (void)buildEdgeHandlePreviewInView:(UIView *)view
                               reach:(CGFloat)reach
                              length:(CGFloat)length
                               alpha:(CGFloat)alpha;
- (void)buildEdgeHandlePreviewInView:(UIView *)view
                               reach:(CGFloat)reach
                              length:(CGFloat)length
                               alpha:(CGFloat)alpha;

// Fading.
- (void)edgeHandleScheduleFade;
- (void)edgeHandleCancelFade;
- (void)edgeHandleFade;
- (void)edgeHandleWake;

// Gesture entry points, wired by drawEdgeHandle/buildEdgeZone; exposed so
// the integrator can drive them from its own recognizers if it prefers.
- (void)edgeHandlePan:(UIPanGestureRecognizer *)pan;
- (void)edgeHandleHold:(UILongPressGestureRecognizer *)hold;
- (void)edgeHandleTapped:(UITapGestureRecognizer *)tap;

// The invisible right-edge zone.
- (BOOL)edgeZoneEnabled;
- (void)buildEdgeZone;
- (void)teardownEdgeZone;
- (void)edgeZonePan:(UIPanGestureRecognizer *)pan;
- (void)edgeZoneHold:(UILongPressGestureRecognizer *)hold;

// Orientation-aware preference access, shared with the settings page.
// A nil window means portrait. Landscape reads "land."+key first and
// falls back to the plain key, exactly as 1.3.19 does.
+ (NSString *)orientedKey:(NSString *)key forWindow:(nullable UIWindow *)window;
+ (CGFloat)doubleForKey:(NSString *)key window:(nullable UIWindow *)window defaultValue:(CGFloat)def;
+ (BOOL)boolForKey:(NSString *)key window:(nullable UIWindow *)window defaultValue:(BOOL)def;
+ (void)setObject:(nullable id)value forKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END
