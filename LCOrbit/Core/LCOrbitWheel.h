#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Radial app switcher wheel. The wheel owns no app data: the caller hands it
// an array of item dictionaries and reads back tier/hoverIndex when the
// gesture ends. Item keys read by the wheel itself:
//   @"icon"       UIImage, optional; falls back to the app.fill symbol.
//   @"background" UIColor, optional; fills the icon and makes it circular.
//   @"running"    NSNumber BOOL; adds the running dot badge.
//   @"ring"       NSNumber BOOL; places the item on the outer arc.
//   @"dock"       NSNumber BOOL; the single home item below the center.
// Any other keys (title, payload, path, ...) are carried untouched for the
// caller's own activation handling; the home item is identified there by its
// payload, not by the wheel.
//
// Geometry: items sit on an elliptical arc around center. shapeReach is the
// horizontal reach, shapeSpan the full vertical span and shapeBulge how far
// the arc bellies out; layoutInSize: derives radius/belly/halfAngle from
// them. When the arc would run past the top or bottom edge, cornerSide is
// -1/+1 and the overflowing icons bend around the screen corner instead
// (cornerCenters/cornerPoint). Tier 1 means the finger pushed past the home
// arc radius (outermostRadius + homeGap).
@interface LCOrbitWheel : NSObject

+ (instancetype)sharedWheel;

@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic) NSInteger tier;
@property (nonatomic) NSInteger hoverIndex;
@property (nonatomic) CGFloat radius;
@property (nonatomic) CGFloat deadZone;
@property (nonatomic) CGFloat iconGap;
@property (nonatomic, strong, nullable) UIView *view;
@property (nonatomic, strong, nullable) UIView *backgroundDimView;
@property (nonatomic, strong, nullable) UIView *backgroundGlassView;
@property (nonatomic, strong, nullable) NSArray<NSDictionary *> *items;
@property (nonatomic, copy, nullable) NSArray<UIImageView *> *iconViews;
@property (nonatomic, copy, nullable) NSArray<UIView *> *iconHolders;
@property (nonatomic, strong, nullable) CAShapeLayer *ringLayer;
@property (nonatomic, strong, nullable) CAShapeLayer *homeArcLayer;
@property (nonatomic, strong, nullable) CAShapeLayer *outerRingLayer;
@property (nonatomic, strong, nullable) UIImpactFeedbackGenerator *haptic;
@property (nonatomic) CGPoint center;
@property (nonatomic) CGFloat baseAngle;
@property (nonatomic) CGFloat halfAngle;
@property (nonatomic) CGFloat belly;
@property (nonatomic) CGFloat shapeReach;
@property (nonatomic) CGFloat shapeSpan;
@property (nonatomic) CGFloat shapeBulge;
@property (nonatomic) BOOL facingLeft;
@property (nonatomic) CGFloat iconSize;
@property (nonatomic) NSInteger dockIndex;
@property (nonatomic) NSInteger arcCount;
@property (nonatomic) CGFloat outerScale;
@property (nonatomic) CGFloat outerHalfAngle;
@property (nonatomic) NSInteger outerArcCount;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *arcOrdinals;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *outerOrdinals;
@property (nonatomic) NSInteger lastHapticIndex;
@property (nonatomic) NSTimeInterval lastHapticAt;
@property (nonatomic) BOOL iconSizeCapped;
@property (nonatomic) NSInteger cornerSide;
@property (nonatomic, copy, nullable) NSArray<NSValue *> *cornerCenters;
@property (nonatomic) CGPoint cornerPoint;
@property (nonatomic) BOOL previewMode;
@property (nonatomic) CGFloat homeGap;
@property (nonatomic) CGFloat iconSizeOverride;
@property (nonatomic) BOOL dimBackground;
@property (nonatomic) CGFloat dimAlpha;
@property (nonatomic) BOOL glassBackground;
@property (nonatomic) CGFloat glassAlpha;

// Builds the wheel inside hostView around center and animates it in. Shape,
// background and icon settings must be applied before this call; the Live
// setters below adjust an already visible wheel.
- (void)beginInView:(UIView *)hostView center:(CGPoint)center items:(NSArray<NSDictionary *> *)items;
- (void)updatePoint:(CGPoint)point;
- (void)cancel;
- (void)teardown;

- (void)layoutInSize:(CGSize)size;
- (void)relayoutLive;
- (void)setShapeReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge;
- (void)setShapeLiveReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge;
- (void)setIconSizeLive:(CGFloat)iconSize;
- (void)setHomeGapLive:(CGFloat)homeGap;
- (CGFloat)outermostRadius;

- (void)buildBackgroundInView:(UIView *)containerView;
- (void)buildRingInView:(UIView *)containerView;
- (void)buildIconsInView:(UIView *)containerView;
- (void)addBeadMarkerToView:(UIView *)containerView;
- (void)addRunningDotToHolder:(UIView *)holder;
- (UIBezierPath *)ringPath;
- (UIBezierPath *)outerRingPath;
- (UIBezierPath *)homeArcPathAtRadius:(CGFloat)radius centerAngle:(CGFloat)centerAngle halfSpan:(CGFloat)halfSpan;
- (UIBezierPath *)tierArcPathAtRadius:(CGFloat)radius;
- (CAShapeLayer *)tierArcLayerAtRadius:(CGFloat)radius color:(UIColor *)color;

- (NSInteger)arcOrdinalForIndex:(NSInteger)index;
- (NSInteger)arcIndexForOrdinal:(NSInteger)ordinal;
- (NSInteger)outerOrdinalForIndex:(NSInteger)index;
- (NSInteger)outerIndexForOrdinal:(NSInteger)ordinal;
- (CGFloat)angleForOrdinal:(NSInteger)ordinal count:(NSInteger)count;
- (CGPoint)iconCenterAtIndex:(NSInteger)index;

- (void)animateIn;
- (void)reflectTier;
- (void)applyHoverAtIndex:(NSInteger)index selected:(BOOL)selected;
- (void)reflectHover:(NSInteger)index;
- (void)fireHoverHaptic;
- (void)fireTierHaptic:(NSInteger)tier;

@end

NS_ASSUME_NONNULL_END
