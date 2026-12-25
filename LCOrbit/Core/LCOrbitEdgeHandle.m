#import "LCOrbitEdgeHandle.h"
#import "LCOrbitStorage.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// Reimplemented from the LCFloatingMenu 1.3.19 edge-handle behaviour:
// geometry constants, gesture thresholds, fade timing and preference keys
// below are the values that build uses. The capsule silhouette is the same
// nine-segment notch family the bead uses, in its capsule form.

static CGFloat FMEdgeClamp(CGFloat x, CGFloat a, CGFloat b) { return fmax(a, fmin(b, x)); }

// MARK: - Preferences

static BOOL FMEdgeWindowIsLandscape(UIWindow *window) {
    if (!window) return NO;
    UIWindowScene *scene = window.windowScene;
    if (scene) return UIInterfaceOrientationIsLandscape(scene.interfaceOrientation);
    return CGRectGetWidth(window.bounds) > CGRectGetHeight(window.bounds);
}

static id FMEdgeStoredValue(NSString *key) {
    return [LCOrbitStorage objectForKey:key module:@"LCFloatingMenu"];
}

// MARK: - Capsule geometry
//
// The handle is a capsule docked against one wall: reach points of
// protrusion, length points tall, with blunt elliptical outer corners and
// matching wall corners. softness/cornerScale come from the bead's own
// orbSoftness / orbCapsuleCorner settings, as in 1.3.19.

typedef struct {
    CGFloat reach, half;
    CGFloat topLength, topDepth, bottomLength, bottomDepth;
    CGFloat cornerX, cornerY, cornerK;
} FMEdgeHandleMetrics;

static FMEdgeHandleMetrics FMEdgeMetricsFor(CGFloat reach, CGFloat length,
                                            CGFloat softness, CGFloat cornerScale) {
    CGFloat depth = MIN(.586 * reach * softness, .8 * reach);
    CGFloat tail = .675 * reach * softness;
    FMEdgeHandleMetrics m = {reach, length / 2, depth * (.675 / .586), depth,
                             tail, depth, .413 * reach, .525 * reach, .575};
    CGFloat cx = cornerScale * reach / 2, cy = MIN(cx * .525 / .413, length / 2);
    m.topLength = m.bottomLength = -cy;
    m.topDepth = m.bottomDepth = cx;
    m.cornerX = cx; m.cornerY = cy;
    m.reach = MAX(m.reach, 4);
    m.half = MAX(m.half, 8);
    m.cornerX = FMEdgeClamp(m.cornerX, 0, m.reach * .5);
    m.cornerY = FMEdgeClamp(m.cornerY, 0, m.half);
    CGFloat room = MAX(m.reach - m.cornerX, 0);
    if (m.topLength < 0) m.topLength = -MIN(-m.topLength, m.half);
    if (m.bottomLength < 0) m.bottomLength = -MIN(-m.bottomLength, m.half);
    m.topDepth = FMEdgeClamp(m.topDepth, 0, room);
    m.bottomDepth = FMEdgeClamp(m.bottomDepth, 0, room);
    return m;
}

static CGSize FMEdgeFrameSize(FMEdgeHandleMetrics m) {
    return CGSizeMake(m.reach, 2 * m.half + 2 * MAX(0, MAX(m.topLength, m.bottomLength)));
}

// The capsule outline for a right-hand dock, in a frame of FMEdgeFrameSize.
// Callers mirror it for a left dock.
static UIBezierPath *FMEdgeCapsulePath(FMEdgeHandleMetrics m) {
    CGFloat mid = FMEdgeFrameSize(m).height * .5;
    CGFloat bodyTop = mid - m.half, bodyBottom = mid + m.half;
    CGFloat left = 0, wall = m.reach;
    CGFloat top = bodyTop - m.topLength, bottom = bodyBottom + m.bottomLength;
    CGFloat rx = m.topDepth, ryt = m.topLength, ryb = m.bottomLength;
    CGFloat flare = m.topLength >= 0 ? .725 : m.cornerK;
    CGFloat x1 = wall - rx, x2 = left + m.cornerX;
    CGFloat t0 = top + ryt, b0 = bottom - ryb;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(wall, top)];
    [path addCurveToPoint:CGPointMake(x1, t0)
            controlPoint1:CGPointMake(wall, top + ryt * flare)
            controlPoint2:CGPointMake(x1 + rx * flare, t0)];
    [path addLineToPoint:CGPointMake(x2, t0)];
    [path addCurveToPoint:CGPointMake(left, t0 + m.cornerY)
            controlPoint1:CGPointMake(x2 - m.cornerK * m.cornerX, t0)
            controlPoint2:CGPointMake(left, t0 + m.cornerY - m.cornerK * m.cornerY)];
    [path addLineToPoint:CGPointMake(left, b0 - m.cornerY)];
    [path addCurveToPoint:CGPointMake(x2, b0)
            controlPoint1:CGPointMake(left, b0 - m.cornerY + m.cornerK * m.cornerY)
            controlPoint2:CGPointMake(x2 - m.cornerK * m.cornerX, b0)];
    [path addLineToPoint:CGPointMake(x1, b0)];
    [path addCurveToPoint:CGPointMake(wall, bottom)
            controlPoint1:CGPointMake(x1 + rx * flare, b0)
            controlPoint2:CGPointMake(wall, bottom - ryb * flare)];
    [path closePath];
    return path;
}

static CGFloat FMEdgeStyleValue(NSString *key, CGFloat def, CGFloat min, CGFloat max) {
    id value = FMEdgeStoredValue(key);
    CGFloat number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : def;
    return FMEdgeClamp(isfinite(number) ? number : def, min, max);
}

static FMEdgeHandleMetrics FMEdgeMetrics(CGFloat reach, CGFloat length) {
    return FMEdgeMetricsFor(reach, length,
                            FMEdgeStyleValue(@"orbSoftness", 1, .4, 1.6),
                            FMEdgeStyleValue(@"orbCapsuleCorner", .83, .55, 1));
}

// MARK: - Hit view

@implementation FMEdgeHandleHitView
// The frame is 60 pt wide and at least 120 pt tall so the recognizers have
// room, but only the capsule (plus 14 pt inward and 24 pt of length) may
// actually take a touch; everything else falls through to the app.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    UIWindow *window = self.window;
    CGFloat reach = FMEdgeClamp([LCOrbitEdgeHandle doubleForKey:@"edgeHandleReach"
                                                          window:window defaultValue:22], 12, 34);
    CGFloat length = FMEdgeClamp([LCOrbitEdgeHandle doubleForKey:@"edgeHandleLength"
                                                           window:window defaultValue:56], 40, 120);
    CGSize frame = FMEdgeFrameSize(FMEdgeMetrics(reach, length));
    CGFloat width = MAX(frame.width + 14, 44);
    CGFloat height = MAX(frame.height + 24, 44);
    CGFloat x = self.docksLeft ? 0 : MAX(CGRectGetWidth(self.bounds) - width, 0);
    CGFloat y = (CGRectGetHeight(self.bounds) - height) * .5;
    return CGRectContainsPoint(CGRectMake(x, y, width, height), point);
}
@end

// MARK: - Handle

@interface LCOrbitEdgeHandle ()
@property(nonatomic,weak,readwrite) UIView *overlayView;
@property(nonatomic,strong,readwrite) FMEdgeHandleHitView *handleView;
@property(nonatomic,strong,readwrite) UIView *zoneView;
@property(nonatomic,assign,readwrite) BOOL faded;
@property(nonatomic,assign,readwrite) LCOrbitEdgeHandleIntent intent;
@property(nonatomic,assign,readwrite) CGFloat pulledInward;
@property(nonatomic,strong) NSTimer *fadeTimer;
@property(nonatomic,assign) CGPoint startCenter;
@property(nonatomic,assign) CGPoint zoneStartPoint;
@property(nonatomic,assign) CGSize builtSize;
@property(nonatomic,copy) NSString *builtTheme;
@end

@implementation LCOrbitEdgeHandle

- (instancetype)initWithOverlayView:(UIView *)overlayView
                           delegate:(id<LCOrbitEdgeHandleDelegate>)delegate {
    if ((self = [super init])) {
        _overlayView = overlayView;
        _delegate = delegate;
        _darkAppearance = overlayView.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    }
    return self;
}

- (void)dealloc {
    [_fadeTimer invalidate];
}

// MARK: Preferences

+ (NSString *)orientedKey:(NSString *)key forWindow:(UIWindow *)window {
    return FMEdgeWindowIsLandscape(window) ? [@"land." stringByAppendingString:key] : key;
}

+ (CGFloat)doubleForKey:(NSString *)key window:(UIWindow *)window defaultValue:(CGFloat)def {
    CGFloat value = def;
    id portrait = FMEdgeStoredValue(key);
    if ([portrait isKindOfClass:NSNumber.class]) value = [portrait doubleValue];
    if (FMEdgeWindowIsLandscape(window)) {
        id landscape = FMEdgeStoredValue([@"land." stringByAppendingString:key]);
        if ([landscape isKindOfClass:NSNumber.class]) value = [landscape doubleValue];
    }
    return isfinite(value) ? value : def;
}

+ (BOOL)boolForKey:(NSString *)key window:(UIWindow *)window defaultValue:(BOOL)def {
    BOOL value = def;
    id portrait = FMEdgeStoredValue(key);
    if ([portrait isKindOfClass:NSNumber.class]) value = [portrait boolValue];
    if (FMEdgeWindowIsLandscape(window)) {
        id landscape = FMEdgeStoredValue([@"land." stringByAppendingString:key]);
        if ([landscape isKindOfClass:NSNumber.class]) value = [landscape boolValue];
    }
    return value;
}

+ (void)setObject:(id)value forKey:(NSString *)key {
    [LCOrbitStorage setObject:value forKey:key module:@"LCFloatingMenu"];
}

- (UIWindow *)window {
    return self.overlayView.window;
}

- (CGFloat)reach {
    return FMEdgeClamp([LCOrbitEdgeHandle doubleForKey:@"edgeHandleReach"
                                                 window:self.window defaultValue:22], 12, 34);
}

- (CGFloat)length {
    return FMEdgeClamp([LCOrbitEdgeHandle doubleForKey:@"edgeHandleLength"
                                                 window:self.window defaultValue:56], 40, 120);
}

- (CGFloat)alpha {
    return FMEdgeClamp([LCOrbitEdgeHandle doubleForKey:@"edgeHandleAlpha"
                                                 window:self.window defaultValue:.5], .2, 1);
}

- (BOOL)directHomeEnabled {
    return [LCOrbitEdgeHandle boolForKey:@"wheelDirectHome" window:self.window defaultValue:NO];
}

- (BOOL)wheelIsActive {
    if ([self.delegate respondsToSelector:@selector(edgeHandleWheelIsActive:)])
        return [self.delegate edgeHandleWheelIsActive:self];
    return self.wheelActive;
}

- (void)performHaptic:(CGFloat)intensity {
    if ([self.delegate respondsToSelector:@selector(edgeHandle:performHapticWithIntensity:)]) {
        [self.delegate edgeHandle:self performHapticWithIntensity:intensity];
        return;
    }
    UIImpactFeedbackGenerator *generator =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [generator prepare];
    [generator impactOccurredWithIntensity:FMEdgeClamp(intensity, 0, 1)];
}

// MARK: Geometry

- (BOOL)edgeHandleLeft {
    id value = FMEdgeStoredValue(@"railLeft");
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : NO;
}

- (CGFloat)edgeHandleAnchor {
    id value = FMEdgeStoredValue(@"railAnchor");
    CGFloat anchor = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : .5;
    return FMEdgeClamp(isfinite(anchor) ? anchor : .5, .12, .86);
}

- (CGFloat)edgeHandleUsableHeight {
    UIView *overlay = self.overlayView;
    if (!overlay) return 200;
    CGFloat height = CGRectGetHeight(overlay.bounds) -
                     overlay.safeAreaInsets.top - overlay.safeAreaInsets.bottom;
    CGFloat usable = height - 34;
    return usable > 200 ? usable : MAX(height, 200);
}

- (CGFloat)edgeHandleAnchorForY:(CGFloat)y {
    CGFloat top = self.overlayView.safeAreaInsets.top + 17;
    return FMEdgeClamp((y - top) / MAX(self.edgeHandleUsableHeight, 1), .12, .86);
}

- (CGPoint)edgeHandleCenter {
    UIView *overlay = self.overlayView;
    CGFloat x = [self edgeHandleLeft] ? 30 : CGRectGetWidth(overlay.bounds) - 30;
    CGFloat y = overlay.safeAreaInsets.top + 17 +
                [self edgeHandleAnchor] * [self edgeHandleUsableHeight];
    return CGPointMake(x, y);
}

// MARK: Visual

- (UIColor *)accent {
    return self.accentColor ?: UIColor.systemBlueColor;
}

// Builds the capsule inside `host`: a shadow carrier, the glass clipped to
// the capsule outline, a rim tracing that outline, and the accent gradient
// wash over the body. The host's bounds decide where the capsule docks:
// against the left edge when `left`, otherwise against the right edge,
// vertically centred. Returns the carrier view.
- (UIView *)buildVisualInView:(UIView *)host
                         left:(BOOL)left
                        reach:(CGFloat)reach
                       length:(CGFloat)length
                        alpha:(CGFloat)alpha {
    FMEdgeHandleMetrics metrics = FMEdgeMetrics(reach, length);
    CGSize size = FMEdgeFrameSize(metrics);
    CGFloat x = left ? 0 : CGRectGetWidth(host.bounds) - size.width;
    CGFloat y = (CGRectGetHeight(host.bounds) - size.height) * .5;
    UIView *carrier = [[UIView alloc] initWithFrame:CGRectMake(x, y, size.width, size.height)];
    carrier.tag = 0x24b9;
    carrier.userInteractionEnabled = NO;
    carrier.layer.shadowColor = [self accent].CGColor;
    carrier.layer.shadowOpacity = .18;
    carrier.layer.shadowRadius = 6;
    carrier.layer.shadowOffset = CGSizeMake(0, 1);
    [host addSubview:carrier];

    UIBezierPath *outline = FMEdgeCapsulePath(metrics);
    if (left) {
        CGAffineTransform flip = CGAffineTransformMake(-1, 0, 0, 1, size.width, 0);
        [outline applyTransform:flip];
    }
    carrier.layer.shadowPath = outline.CGPath;

    UIView *glass = nil;
    if ([self.delegate respondsToSelector:@selector(edgeHandle:glassViewWithFrame:cornerRadius:)])
        glass = [self.delegate edgeHandle:self
                     glassViewWithFrame:carrier.bounds
                           cornerRadius:size.width * .5];
    if (!glass) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:
                self.darkAppearance ? UIBlurEffectStyleSystemMaterialDark
                                    : UIBlurEffectStyleSystemMaterialLight]];
        glass = blur;
    }
    glass.frame = carrier.bounds;
    glass.tag = 0x24ba;
    glass.userInteractionEnabled = NO;
    CAShapeLayer *clip = [CAShapeLayer layer];
    clip.frame = carrier.bounds;
    clip.path = outline.CGPath;
    glass.layer.cornerRadius = 0;
    glass.layer.borderWidth = 0;
    glass.layer.mask = clip;
    [carrier addSubview:glass];

    CAShapeLayer *rim = [CAShapeLayer layer];
    rim.frame = carrier.bounds;
    rim.path = outline.CGPath;
    rim.fillColor = UIColor.clearColor.CGColor;
    rim.strokeColor = [[self accent]
        colorWithAlphaComponent:self.darkAppearance ? .42 : .32].CGColor;
    rim.lineWidth = .7;
    [glass.layer addSublayer:rim];

    // The accent wash: strongest at the wall, easing toward the tip, over
    // the body length only. Its alphas scale with the handle alpha setting.
    CGFloat wash = FMEdgeClamp(alpha, .2, 1);
    NSArray<NSNumber *> *stops = self.darkAppearance ? @[@.95, @.55, @.75] : @[@.9, @.5, @.7];
    NSMutableArray *colors = [NSMutableArray array];
    for (NSNumber *stop in stops)
        [colors addObject:(id)[[self accent]
            colorWithAlphaComponent:wash * stop.doubleValue].CGColor];
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = CGRectMake(0, (size.height - length) * .5, reach, length);
    gradient.colors = colors;
    gradient.locations = @[@0, @.55, @1];
    gradient.startPoint = CGPointMake(left ? 0 : 1, 0);
    gradient.endPoint = CGPointMake(left ? 1 : 0, 1);
    gradient.cornerCurve = kCACornerCurveCircular;
    CGFloat corner = reach * .5 * FMEdgeStyleValue(@"orbCapsuleCorner", .83, .55, 1);
    CAShapeLayer *gradientClip = [CAShapeLayer layer];
    gradientClip.frame = gradient.bounds;
    gradientClip.path = [UIBezierPath bezierPathWithRoundedRect:gradient.bounds
                                                   cornerRadius:corner].CGPath;
    gradient.mask = gradientClip;
    [glass.layer addSublayer:gradient];
    return carrier;
}

- (void)edgeHandleBuildVisualInView:(UIView *)view left:(BOOL)left {
    [self buildVisualInView:view left:left
                      reach:[self reach] length:[self length] alpha:[self alpha]];
}

- (void)buildEdgeHandlePreviewInView:(UIView *)view
                               reach:(CGFloat)reach
                              length:(CGFloat)length
                               alpha:(CGFloat)alpha {
    for (UIView *subview in [view.subviews copy]) [subview removeFromSuperview];
    reach = FMEdgeClamp(reach, 12, 34);
    length = FMEdgeClamp(length, 40, 120);
    // The preview docks on the side the real handle uses, nudged off the
    // host's edge the way 1.3.19 places it (6 pt in, 2 pt of slack).
    BOOL left = [self edgeHandleLeft];
    CGSize size = FMEdgeFrameSize(FMEdgeMetrics(reach, length));
    UIView *stage = [[UIView alloc] initWithFrame:view.bounds];
    stage.userInteractionEnabled = NO;
    stage.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [view addSubview:stage];
    UIView *carrier = [self buildVisualInView:stage left:left
                                        reach:reach length:length alpha:alpha];
    CGRect frame = carrier.frame;
    frame.origin.x = left ? 6 : CGRectGetWidth(view.bounds) - size.width - 6;
    frame.origin.y = (CGRectGetHeight(view.bounds) - size.height) * .5 - 2;
    carrier.frame = frame;
}

+ (void)buildEdgeHandlePreviewInView:(UIView *)view
                               reach:(CGFloat)reach
                              length:(CGFloat)length
                               alpha:(CGFloat)alpha {
    LCOrbitEdgeHandle *preview = [[LCOrbitEdgeHandle alloc] initWithOverlayView:view delegate:nil];
    [preview buildEdgeHandlePreviewInView:view reach:reach length:length alpha:alpha];
}

- (void)edgeHandleApplySide:(BOOL)left {
    FMEdgeHandleHitView *handle = self.handleView;
    if (!handle) return;
    handle.docksLeft = left;
    for (UIView *subview in [handle.subviews copy]) [subview removeFromSuperview];
    [self edgeHandleBuildVisualInView:handle left:left];
}

// MARK: Build / teardown

- (NSString *)themeKey {
    // The build key: theme plus every setting that changes the drawing, so
    // returning from the settings page redraws exactly when something did.
    return [NSString stringWithFormat:@"%@|%@|%.1f|%.1f|%.2f|%d|%.3f",
            self.darkAppearance ? @"D" : @"L",
            self.accentColor.description ?: @"",
            [self reach], [self length], [self alpha],
            [self edgeHandleLeft], [self edgeHandleAnchor]];
}

- (void)drawEdgeHandle {
    UIView *overlay = self.overlayView;
    if (!overlay) return;
    if ([self edgeZoneEnabled]) {
        [self teardownHandleOnly];
        [self buildEdgeZone];
        return;
    }
    [self teardownEdgeZone];
    // Nothing to rebuild when the overlay size and theme are unchanged,
    // and never rebuild under the user's finger or a raised wheel.
    if (self.handleView &&
        CGSizeEqualToSize(self.builtSize, overlay.bounds.size) &&
        [self.builtTheme isEqualToString:[self themeKey]])
        return;
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;

    [self teardownHandleOnly];
    self.builtSize = overlay.bounds.size;
    self.builtTheme = [self themeKey];

    BOOL left = [self edgeHandleLeft];
    CGSize frame = FMEdgeFrameSize(FMEdgeMetrics([self reach], [self length]));
    FMEdgeHandleHitView *handle = [[FMEdgeHandleHitView alloc]
        initWithFrame:CGRectMake(0, 0, 60, MAX(frame.height + 24, 120))];
    handle.center = [self edgeHandleCenter];
    handle.docksLeft = left;
    handle.backgroundColor = UIColor.clearColor;
    handle.accessibilityLabel = @"侧滑轮盘";
    handle.accessibilityHint =
        @"轻点进后台；按住往里拉出转盘，沿弧滑选，松手打开；推过黄弧回桌面；沿边拖动挪位置，长按进设置";
    handle.accessibilityTraits = UIAccessibilityTraitButton;
    [self edgeHandleBuildVisualInView:handle left:left];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeHandlePan:)];
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    pan.cancelsTouchesInView = YES;
    [handle addGestureRecognizer:pan];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edgeHandleTapped:)];
    [handle addGestureRecognizer:tap];

    UILongPressGestureRecognizer *hold =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(edgeHandleHold:)];
    hold.minimumPressDuration = [self holdDuration];
    hold.allowableMovement = 12;
    [handle addGestureRecognizer:hold];

    [overlay addSubview:handle];
    self.handleView = handle;
    self.faded = NO;
    handle.alpha = 1;
    [self edgeHandleScheduleFade];
}

- (CGFloat)holdDuration {
    // The bead's long-press setting, shared with the handle in 1.3.19.
    return FMEdgeStyleValue(@"holdOpenSeconds", .45, .2, 1.2);
}

- (void)teardownHandleOnly {
    [self edgeHandleCancelFade];
    [self.handleView removeFromSuperview];
    self.handleView = nil;
    self.faded = NO;
    self.builtSize = CGSizeZero;
    self.builtTheme = nil;
}

- (void)teardownEdgeHandle {
    [self teardownEdgeZone];
    [self teardownHandleOnly];
    self.intent = LCOrbitEdgeHandleIntentUndecided;
    self.pulledInward = 0;
}

// MARK: Fading

- (void)edgeHandleScheduleFade {
    [self edgeHandleCancelFade];
    if (!self.handleView || self.faded) return;
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    if (![LCOrbitEdgeHandle boolForKey:@"edgeHandleAutoFade"
                                 window:self.window defaultValue:YES])
        return;
    NSTimeInterval delay = FMEdgeClamp(
        [LCOrbitEdgeHandle doubleForKey:@"edgeHandleFadeDelay"
                                  window:self.window defaultValue:3], 1, 10);
    __weak typeof(self) weakSelf = self;
    self.fadeTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO
        block:^(NSTimer *timer) { [weakSelf edgeHandleFade]; }];
}

- (void)edgeHandleCancelFade {
    [self.fadeTimer invalidate];
    self.fadeTimer = nil;
}

- (void)edgeHandleFade {
    if (!self.handleView || self.faded) return;
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    self.faded = YES;
    CGFloat alpha = FMEdgeClamp(
        [LCOrbitEdgeHandle doubleForKey:@"edgeHandleFadedAlpha"
                                  window:self.window defaultValue:.2], 0, 1);
    UIView *handle = self.handleView;
    [UIView animateWithDuration:.45 delay:0
        options:UIViewAnimationOptionCurveEaseInOut |
                UIViewAnimationOptionAllowUserInteraction
        animations:^{ handle.alpha = alpha; } completion:nil];
}

- (void)edgeHandleWake {
    if (!self.faded) return;
    self.faded = NO;
    UIView *handle = self.handleView;
    if (!handle) return;
    [UIView animateWithDuration:.2 delay:0
        options:UIViewAnimationOptionCurveEaseInOut |
                UIViewAnimationOptionAllowUserInteraction
        animations:^{ handle.alpha = 1; } completion:nil];
}

// MARK: Handle gestures

- (void)edgeHandleTapped:(UITapGestureRecognizer *)tap {
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    BOOL wasFaded = self.faded;
    [self edgeHandleCancelFade];
    [self edgeHandleWake];
    if (wasFaded) {
        // The first tap on a faded handle only wakes it.
        if ([self.delegate respondsToSelector:@selector(edgeHandleDidWakeFromTap:)])
            [self.delegate edgeHandleDidWakeFromTap:self];
    } else if ([self.delegate respondsToSelector:@selector(edgeHandleDidTap:)]) {
        [self.delegate edgeHandleDidTap:self];
    }
    [self edgeHandleScheduleFade];
}

- (void)edgeHandleHold:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan) return;
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    [self edgeHandleCancelFade];
    [self edgeHandleWake];
    [self performHaptic:.9];
    if ([self.delegate respondsToSelector:@selector(edgeHandleDidHold:)])
        [self.delegate edgeHandleDidHold:self];
}

- (void)edgeHandlePan:(UIPanGestureRecognizer *)pan {
    UIView *overlay = self.overlayView;
    FMEdgeHandleHitView *handle = self.handleView;
    if (!overlay || !handle) return;
    CGPoint translation = [pan translationInView:overlay];
    CGPoint location = [pan locationInView:overlay];
    BOOL left = handle.center.x < CGRectGetWidth(overlay.bounds) * .5;
    CGFloat inward = left ? translation.x : -translation.x;

    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            self.startCenter = handle.center;
            self.intent = LCOrbitEdgeHandleIntentUndecided;
            self.pulledInward = 0;
            [self edgeHandleCancelFade];
            [self edgeHandleWake];
            [UIView animateWithDuration:.18 delay:0
                options:UIViewAnimationOptionCurveEaseOut |
                        UIViewAnimationOptionAllowUserInteraction
                animations:^{ handle.transform = CGAffineTransformMakeScale(1.08, 1.08); }
                completion:nil];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (self.intent == LCOrbitEdgeHandleIntentUndecided) {
                if (inward > 9) {
                    self.intent = LCOrbitEdgeHandleIntentPull;
                } else if (fabs(translation.y) > 11 &&
                           fabs(translation.y) > fabs(translation.x) * 1.15) {
                    self.intent = LCOrbitEdgeHandleIntentReposition;
                } else {
                    break;
                }
            }
            if (self.intent == LCOrbitEdgeHandleIntentPull) {
                self.pulledInward = MAX(self.pulledInward, inward);
                if ([self wheelIsActive]) {
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandle:updateWheelPoint:)])
                        [self.delegate edgeHandle:self updateWheelPoint:location];
                } else if (![self directHomeEnabled]) {
                    BOOL began = NO;
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandle:beginWheelAtAnchor:)])
                        began = [self.delegate edgeHandle:self
                                      beginWheelAtAnchor:handle.center];
                    if (began) {
                        self.wheelActive = YES;
                        [self performHaptic:.35];
                    }
                }
            } else {
                CGFloat halfHeight = CGRectGetHeight(handle.bounds) * .5;
                CGFloat minY = overlay.safeAreaInsets.top + halfHeight;
                CGFloat maxY = CGRectGetHeight(overlay.bounds) - halfHeight -
                               overlay.safeAreaInsets.bottom;
                CGFloat y = FMEdgeClamp(self.startCenter.y + translation.y, minY, maxY);
                CGFloat x = FMEdgeClamp(self.startCenter.x + translation.x, 30,
                                        CGRectGetWidth(overlay.bounds) - 30);
                handle.center = CGPointMake(x, y);
                BOOL nowLeft = x < CGRectGetWidth(overlay.bounds) * .5;
                if (nowLeft != handle.docksLeft) [self edgeHandleApplySide:nowLeft];
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            handle.transform = CGAffineTransformIdentity;
            LCOrbitEdgeHandleIntent intent = self.intent;
            if (intent == LCOrbitEdgeHandleIntentPull) {
                if ([self wheelIsActive]) {
                    self.wheelActive = NO;
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandleDidEndWheelAndActivate:)])
                        [self.delegate edgeHandleDidEndWheelAndActivate:self];
                } else if ([self directHomeEnabled] && self.pulledInward >= 14 &&
                           pan.state == UIGestureRecognizerStateEnded) {
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandleDidRequestDirectHome:)])
                        [self.delegate edgeHandleDidRequestDirectHome:self];
                }
            } else if (intent == LCOrbitEdgeHandleIntentReposition &&
                       pan.state == UIGestureRecognizerStateEnded) {
                BOOL nowLeft = handle.center.x < CGRectGetWidth(overlay.bounds) * .5;
                CGFloat anchor = [self edgeHandleAnchorForY:handle.center.y];
                [LCOrbitEdgeHandle setObject:@(nowLeft) forKey:@"railLeft"];
                [LCOrbitEdgeHandle setObject:@(anchor) forKey:@"railAnchor"];
                CGPoint destination = CGPointMake(
                    nowLeft ? 30 : CGRectGetWidth(overlay.bounds) - 30,
                    overlay.safeAreaInsets.top + 17 +
                        anchor * [self edgeHandleUsableHeight]);
                [UIView animateWithDuration:.26 delay:0 usingSpringWithDamping:.72
                    initialSpringVelocity:.3
                    options:UIViewAnimationOptionBeginFromCurrentState |
                            UIViewAnimationOptionAllowUserInteraction
                    animations:^{ handle.center = destination; } completion:nil];
                if ([self.delegate respondsToSelector:
                        @selector(edgeHandle:didRepositionToLeft:anchor:)])
                    [self.delegate edgeHandle:self didRepositionToLeft:nowLeft anchor:anchor];
            } else if (intent == LCOrbitEdgeHandleIntentReposition) {
                // Cancelled mid-drag: settle back where the persisted
                // side/anchor say, without writing anything.
                handle.center = [self edgeHandleCenter];
                [self edgeHandleApplySide:[self edgeHandleLeft]];
            }
            self.intent = LCOrbitEdgeHandleIntentUndecided;
            self.pulledInward = 0;
            [self edgeHandleScheduleFade];
            break;
        }
        default:
            break;
    }
}

// MARK: Edge zone

- (BOOL)edgeZoneEnabled {
    id value = FMEdgeStoredValue(@"edgeZoneEnabled");
    BOOL enabled = [value isKindOfClass:NSNumber.class] ? [value boolValue] : NO;
    if (!enabled) return NO;
    if ([self.delegate respondsToSelector:@selector(edgeHandleSwitchGestureIsWheel:)])
        return [self.delegate edgeHandleSwitchGestureIsWheel:self];
    return YES;
}

- (void)buildEdgeZone {
    UIView *overlay = self.overlayView;
    if (!overlay || !overlay.window) return;
    CGFloat width = [self reach];
    CGFloat top = overlay.safeAreaInsets.top;
    CGFloat height = CGRectGetHeight(overlay.bounds) - top - overlay.safeAreaInsets.bottom;
    if (height < 120) return;
    CGRect frame = CGRectMake(CGRectGetWidth(overlay.bounds) - width, top, width, height);
    if (self.zoneView) {
        if (!CGRectEqualToRect(self.zoneView.frame, frame)) self.zoneView.frame = frame;
        return;
    }
    UIView *zone = [[UIView alloc] initWithFrame:frame];
    zone.backgroundColor = UIColor.clearColor;
    zone.accessibilityLabel = @"侧滑轮盘热区";
    zone.accessibilityHint =
        @"轻点进后台；按住往里拉出转盘，沿弧滑选，松手打开；推过黄弧回桌面；长按进设置";

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeZonePan:)];
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    pan.cancelsTouchesInView = YES;
    [zone addGestureRecognizer:pan];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edgeZoneTapped:)];
    [zone addGestureRecognizer:tap];

    UILongPressGestureRecognizer *hold =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(edgeZoneHold:)];
    hold.minimumPressDuration = [self holdDuration];
    hold.allowableMovement = 12;
    [zone addGestureRecognizer:hold];

    [overlay addSubview:zone];
    self.zoneView = zone;
}

- (void)teardownEdgeZone {
    [self.zoneView removeFromSuperview];
    self.zoneView = nil;
}

- (void)edgeZoneTapped:(UITapGestureRecognizer *)tap {
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    if ([self.delegate respondsToSelector:@selector(edgeHandleZoneDidTap:)])
        [self.delegate edgeHandleZoneDidTap:self];
    else if ([self.delegate respondsToSelector:@selector(edgeHandleDidTap:)])
        [self.delegate edgeHandleDidTap:self];
}

- (void)edgeZoneHold:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan) return;
    if (self.intent != LCOrbitEdgeHandleIntentUndecided || [self wheelIsActive]) return;
    [self performHaptic:.9];
    if ([self.delegate respondsToSelector:@selector(edgeHandleZoneDidHold:)])
        [self.delegate edgeHandleZoneDidHold:self];
    else if ([self.delegate respondsToSelector:@selector(edgeHandleDidHold:)])
        [self.delegate edgeHandleDidHold:self];
}

- (void)edgeZonePan:(UIPanGestureRecognizer *)pan {
    UIView *overlay = self.overlayView;
    if (!overlay || !self.zoneView) return;
    CGPoint translation = [pan translationInView:overlay];
    CGPoint location = [pan locationInView:overlay];
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            self.intent = LCOrbitEdgeHandleIntentUndecided;
            self.pulledInward = 0;
            self.zoneStartPoint = location;
            break;
        case UIGestureRecognizerStateChanged: {
            if (self.intent == LCOrbitEdgeHandleIntentUndecided) {
                // The zone only ever pulls inward (it is always on the
                // right edge); anything else is not ours.
                if (translation.x >= -9) break;
                self.intent = LCOrbitEdgeHandleIntentPull;
            }
            self.pulledInward = MAX(self.pulledInward, -translation.x);
            if ([self wheelIsActive]) {
                if ([self.delegate respondsToSelector:
                        @selector(edgeHandle:updateWheelPoint:)])
                    [self.delegate edgeHandle:self updateWheelPoint:location];
            } else if (![self directHomeEnabled]) {
                BOOL began = NO;
                if ([self.delegate respondsToSelector:
                        @selector(edgeHandle:beginWheelAtAnchor:)])
                    began = [self.delegate edgeHandle:self
                                  beginWheelAtAnchor:self.zoneStartPoint];
                if (began) {
                    self.wheelActive = YES;
                    [self performHaptic:.35];
                }
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            if (self.intent == LCOrbitEdgeHandleIntentPull) {
                if ([self wheelIsActive]) {
                    self.wheelActive = NO;
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandleDidEndWheelAndActivate:)])
                        [self.delegate edgeHandleDidEndWheelAndActivate:self];
                } else if ([self directHomeEnabled] && self.pulledInward >= 14 &&
                           pan.state == UIGestureRecognizerStateEnded) {
                    if ([self.delegate respondsToSelector:
                            @selector(edgeHandleDidRequestDirectHome:)])
                        [self.delegate edgeHandleDidRequestDirectHome:self];
                }
            }
            self.intent = LCOrbitEdgeHandleIntentUndecided;
            self.pulledInward = 0;
            break;
        default:
            break;
    }
}

@end
