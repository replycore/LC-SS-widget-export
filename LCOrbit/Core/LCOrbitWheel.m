#import "LCOrbitWheel.h"
#import <float.h>
#import <math.h>

@interface LCOrbitWheel ()
@property (nonatomic, readwrite, getter=isActive) BOOL active;
@end

static CGFloat LCWheelClamp(CGFloat value, CGFloat low, CGFloat high) {
    return fmax(low, fmin(high, value));
}

@implementation LCOrbitWheel

+ (instancetype)sharedWheel {
    static LCOrbitWheel *wheel;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        wheel = [LCOrbitWheel new];
    });
    return wheel;
}

- (void)beginInView:(UIView *)hostView center:(CGPoint)center items:(NSArray<NSDictionary *> *)items {
    [self teardown];
    if (!hostView || items.count == 0) return;
    self.active = YES;
    self.tier = 0;
    self.hoverIndex = -1;
    self.lastHapticIndex = -1;
    self.lastHapticAt = 0;
    self.items = items;
    self.center = center;
    [self layoutInSize:hostView.bounds.size];

    self.haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [self.haptic prepare];

    UIView *container = [[UIView alloc] initWithFrame:hostView.bounds];
    container.backgroundColor = UIColor.clearColor;
    container.userInteractionEnabled = NO;
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = container;
    [hostView addSubview:container];

    [self buildBackgroundInView:container];
    if (self.previewMode) [self addBeadMarkerToView:container];
    [self buildRingInView:container];
    [self buildIconsInView:container];
    [self animateIn];
}

- (void)buildBackgroundInView:(UIView *)containerView {
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    if (self.glassBackground) {
        UIView *glass = [[UIView alloc] initWithFrame:containerView.bounds];
        glass.backgroundColor = [UIColor colorWithWhite:1 alpha:self.glassAlpha];
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.userInteractionEnabled = NO;
        glass.alpha = 0;
        [containerView addSubview:glass];
        self.backgroundGlassView = glass;
    }
    if (self.dimBackground) {
        UIView *dim = [[UIView alloc] initWithFrame:containerView.bounds];
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:self.dimAlpha];
        dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        dim.userInteractionEnabled = NO;
        dim.alpha = 0;
        [containerView addSubview:dim];
        self.backgroundDimView = dim;
    }
}

// Unbent center of an item, as used before the corner pass folds the
// overflowing icons around the screen corner. The outer arc falls back to
// its nominal scale/span here because corner mode never fits an outer tier.
- (CGPoint)rawCenterAtIndex:(NSInteger)index size:(CGSize)size {
    if (index == self.dockIndex) {
        CGFloat y = fmin(self.center.y + self.shapeReach, size.height - self.iconSize / 2 - 6);
        return CGPointMake(self.center.x, y);
    }
    NSDictionary *item = self.items[index];
    if ([item[@"ring"] boolValue]) {
        CGFloat scale = self.outerScale > 0 ? self.outerScale : 1.72;
        CGFloat outerHalf = self.outerHalfAngle > 0 ? self.outerHalfAngle : self.halfAngle * 0.88;
        CGFloat t = 0;
        if (self.outerArcCount >= 2) {
            t = (CGFloat)[self outerOrdinalForIndex:index] / (CGFloat)(self.outerArcCount - 1);
            if (self.facingLeft) t = 1 - t;
        }
        CGFloat angle = self.baseAngle - outerHalf + t * 2 * outerHalf;
        return CGPointMake(self.center.x + self.belly * scale * self.radius * cos(angle),
                           self.center.y + scale * self.radius * sin(angle));
    }
    CGFloat angle = [self angleForOrdinal:[self arcOrdinalForIndex:index] count:self.arcCount];
    return CGPointMake(self.center.x + self.belly * self.radius * cos(angle),
                       self.center.y + self.radius * sin(angle));
}

- (void)layoutInSize:(CGSize)size {
    CGFloat reach = self.shapeReach > 0 ? LCWheelClamp(self.shapeReach, 60, 260) : 118;
    CGFloat span = self.shapeSpan > 0 ? LCWheelClamp(self.shapeSpan, 80, 520) : 229;
    CGFloat bulge = self.shapeBulge > 0 ? LCWheelClamp(self.shapeBulge, 6, 220) : 90;
    bulge = fmin(bulge, reach * 0.995);
    self.shapeReach = reach;
    self.shapeSpan = span;
    self.shapeBulge = bulge;

    CGFloat shapeAngle = acos(1 - bulge / reach);
    self.radius = (span / 2) / sin(shapeAngle);
    self.belly = LCWheelClamp(reach / fmax(self.radius, 1), 0.05, 5);

    NSInteger count = (NSInteger)self.items.count;
    CGFloat baseIconSize = 30;
    if (count <= 8) baseIconSize = count == 8 ? 32 : (count > 5 ? 40 : 44);
    if (self.iconSizeOverride > 0) {
        self.iconSize = self.iconSizeOverride;
    } else {
        self.iconSize = fmax(24, baseIconSize * sqrt(reach * self.radius) / 118);
    }
    self.iconGap = 26;
    self.deadZone = reach / 118 * 38;
    self.homeGap = self.homeGap > 0 ? LCWheelClamp(self.homeGap, 12, 200) : 48;

    self.facingLeft = self.center.x > size.width / 2;
    self.baseAngle = self.facingLeft ? M_PI : 0;

    CGFloat spaceBelow = fmin(reach, size.height - self.center.y);
    CGFloat margin = self.iconSize / 2 + 8;
    CGFloat halfSpan = sin(shapeAngle) * self.radius;
    BOOL fitsBottom = self.center.y + halfSpan <= size.height - margin;
    BOOL overflowsTop = self.center.y - halfSpan < margin;
    if (fitsBottom == overflowsTop) {
        // Exactly one edge overflows: bend around that corner.
        self.cornerSide = overflowsTop ? -1 : 1;
    } else {
        self.cornerSide = 0;
    }

    CGFloat halfAngle = shapeAngle;
    if (self.cornerSide == 0) {
        CGFloat ratio = spaceBelow > 1 ? (spaceBelow - 46) / spaceBelow : 1;
        if (spaceBelow < 240) {
            ratio = fmax(ratio, 0.55);
            halfAngle = fmax(shapeAngle * ratio, 0.55);
        }
        CGFloat room = spaceBelow - self.iconSize / 2 - 6;
        if (room < self.radius) {
            halfAngle = fmin(halfAngle, asin(fmax(room, 0) / fmax(self.radius, 1)));
        }
    }
    self.halfAngle = fmax(halfAngle, 0.55);

    self.dockIndex = -1;
    self.arcCount = 0;
    self.outerArcCount = 0;
    NSMutableArray<NSNumber *> *arcOrdinals = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *outerOrdinals = [NSMutableArray arrayWithCapacity:count];
    NSInteger arcOrdinal = 0;
    NSInteger outerOrdinal = 0;
    for (NSInteger i = 0; i < count; i++) {
        NSDictionary *item = self.items[i];
        BOOL dock = [item[@"dock"] boolValue];
        BOOL ring = [item[@"ring"] boolValue];
        [arcOrdinals addObject:@(arcOrdinal)];
        [outerOrdinals addObject:@(outerOrdinal)];
        if (dock) {
            self.dockIndex = i;
        } else if (ring) {
            self.outerArcCount += 1;
        } else {
            self.arcCount += 1;
            arcOrdinal += 1;
        }
        if (ring) outerOrdinal += 1;
    }
    self.arcOrdinals = arcOrdinals;
    self.outerOrdinals = outerOrdinals;

    self.outerScale = 0;
    self.outerHalfAngle = 0;
    if (self.outerArcCount > 0 && self.cornerSide == 0) {
        CGFloat room = (self.facingLeft ? self.center.x : size.width - self.center.x)
                       - self.iconSize / 2 - 8;
        CGFloat outerHalf = self.halfAngle * 0.88;
        CGFloat scale = 1.72;
        BOOL fits = NO;
        for (NSInteger attempt = 0; attempt < 24; attempt++) {
            CGFloat outerReach = scale * self.belly * self.radius;
            if (cos(outerHalf) * outerReach <= room) {
                fits = YES;
                break;
            }
            if (outerHalf > 0.55) {
                outerHalf = fmax(outerHalf - 0.06544984694978735, 0.55);
            } else {
                scale = fmax(scale - 0.05, 1.5);
            }
            if (scale <= 1.5 && outerHalf <= 0.55) {
                fits = cos(outerHalf) * scale * self.belly * self.radius <= room;
                break;
            }
            if (attempt == 23) fits = YES;
        }
        if (fits && scale > 0) {
            CGFloat outerRadius = scale * self.radius;
            CGFloat verticalRoom = spaceBelow - self.iconSize / 2 - 6;
            BOOL usable = YES;
            if (verticalRoom < outerRadius) {
                CGFloat limit = asin(fmax(verticalRoom, 0) / fmax(outerRadius, 1));
                if (limit < 0.55) {
                    usable = NO;
                } else if (limit < outerHalf) {
                    outerHalf = limit;
                }
            }
            if (usable) {
                self.outerScale = scale;
                self.outerHalfAngle = outerHalf;
            }
        }
    }

    self.iconSizeCapped = NO;
    if (self.arcCount >= 2) {
        CGFloat reachRadius = self.belly * self.radius;
        CGFloat minChord = DBL_MAX;
        for (NSInteger i = 1; i < self.arcCount; i++) {
            CGFloat a = self.halfAngle - 2 * self.halfAngle * (i - 1) / (self.arcCount - 1);
            CGFloat b = self.halfAngle - 2 * self.halfAngle * i / (self.arcCount - 1);
            CGFloat dx = reachRadius * cos(b) - reachRadius * cos(a);
            CGFloat dy = self.radius * sin(b) - self.radius * sin(a);
            minChord = fmin(minChord, hypot(dx, dy));
        }
        CGFloat cap = minChord - 10;
        if (self.iconSize > cap + 0.5) {
            self.iconSizeCapped = YES;
            self.iconSize = fmax(cap, 20);
        }
    }

    self.cornerCenters = nil;
    self.cornerPoint = CGPointZero;
    if (self.cornerSide == 0) return;

    CGFloat edgeY = self.cornerSide < 0 ? 0 : size.height;
    CGFloat cornerMargin = self.iconSize / 2 + 8;
    CGFloat cornerCap = fmax(cornerMargin + self.iconSize,
                             0.55 * hypot(self.center.x - size.width, self.center.y - edgeY));
    NSMutableArray<NSValue *> *centers = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *overflow = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) {
        CGPoint raw = [self rawCenterAtIndex:i size:size];
        BOOL overflows = self.cornerSide < 0 ? raw.y < cornerMargin
                                             : raw.y > size.height - cornerMargin;
        if (overflows) [overflow addObject:@(i)];
        [centers addObject:[NSValue valueWithCGPoint:raw]];
    }
    if (overflow.count == 0) return;
    self.cornerPoint = CGPointMake(size.width, edgeY);

    // Fold each overflowing icon onto the corner circle at the edge line,
    // keeping its distance from the corner (capped), then spread the folded
    // icons along that circle so neighbours stay iconSize + 10 apart.
    for (NSNumber *boxed in overflow) {
        NSInteger i = boxed.integerValue;
        CGPoint raw = centers[i].CGPointValue;
        CGFloat r = hypot(raw.x - size.width, raw.y - edgeY);
        r = fmax(fmin(r, cornerCap), cornerMargin + 1);
        CGFloat a = asin(fmin(cornerMargin / r, 0.999));
        CGFloat angle = self.cornerSide < 0 ? M_PI - a : a - M_PI;
        CGPoint folded = CGPointMake(fmin(size.width + r * cos(angle), size.width - cornerMargin),
                                     edgeY + r * sin(angle));
        centers[i] = [NSValue valueWithCGPoint:folded];
    }
    NSArray<NSNumber *> *sorted = [overflow sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        CGPoint pa = centers[a.integerValue].CGPointValue;
        CGPoint pb = centers[b.integerValue].CGPointValue;
        CGFloat da = hypot(pa.x - size.width, pa.y - edgeY);
        CGFloat db = hypot(pb.x - size.width, pb.y - edgeY);
        if (da > db) return NSOrderedDescending;
        if (da < db) return NSOrderedAscending;
        return NSOrderedSame;
    }];
    CGFloat previousRadius = -1;
    for (NSNumber *boxed in sorted) {
        NSInteger i = boxed.integerValue;
        CGPoint folded = centers[i].CGPointValue;
        CGFloat dx = folded.x - size.width;
        CGFloat dy = folded.y - edgeY;
        CGFloat r = hypot(dx, dy);
        CGFloat angle = atan2(dy, dx);
        if (previousRadius > 0 && r - previousRadius < self.iconSize + 10) {
            r = previousRadius + self.iconSize + 10;
        }
        previousRadius = r;
        centers[i] = [NSValue valueWithCGPoint:CGPointMake(
            fmin(size.width + r * cos(angle), size.width - cornerMargin),
            edgeY + r * sin(angle))];
    }
    self.cornerCenters = [centers copy];
}

- (void)setShapeReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge {
    self.shapeReach = reach;
    self.shapeSpan = span;
    self.shapeBulge = bulge;
}

- (void)setIconSizeLive:(CGFloat)iconSize {
    self.iconSizeOverride = iconSize;
    [self relayoutLive];
}

- (CGFloat)outermostRadius {
    CGFloat radius = self.radius;
    if (self.outerScale > 0) radius *= self.outerScale;
    return radius;
}

- (void)relayoutLive {
    if (!self.isActive || !self.view) return;
    [self layoutInSize:self.view.bounds.size];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.ringLayer.path = [self ringPath].CGPath;
    if (self.outerRingLayer) self.outerRingLayer.path = [self outerRingPath].CGPath;
    self.homeArcLayer.path = [self tierArcPathAtRadius:self.outermostRadius + self.homeGap].CGPath;
    [CATransaction commit];

    CGFloat iconSize = self.iconSize;
    CGFloat badgeSize = fmax(iconSize * 0.17, 4.5) + 2.4;
    CGFloat badgeInset = fmax(iconSize * 0.04, 1);
    for (NSInteger i = 0; i < (NSInteger)self.iconHolders.count; i++) {
        UIView *holder = self.iconHolders[i];
        UIImageView *iconView = i < (NSInteger)self.iconViews.count ? self.iconViews[i] : nil;
        BOOL colored = [self.items[i][@"background"] isKindOfClass:UIColor.class];
        holder.transform = CGAffineTransformIdentity;
        holder.frame = CGRectMake(0, 0, iconSize, iconSize);
        holder.center = [self iconCenterAtIndex:i];
        iconView.frame = holder.bounds;
        iconView.layer.cornerRadius = iconSize * (colored ? 0.5 : 0.24);
        UIView *badge = [holder viewWithTag:9405];
        if (badge) {
            badge.frame = CGRectMake(iconSize - badgeSize - badgeInset, badgeInset, badgeSize, badgeSize);
            badge.layer.cornerRadius = badgeSize / 2;
        }
    }
}

- (void)setHomeGapLive:(CGFloat)homeGap {
    if (!self.isActive || !self.view) return;
    self.homeGap = LCWheelClamp(homeGap, 12, 200);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.homeArcLayer.path = [self tierArcPathAtRadius:self.outermostRadius + self.homeGap].CGPath;
    [CATransaction commit];
}

- (void)setShapeLiveReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge {
    [self setShapeReach:reach span:span bulge:bulge];
    [self relayoutLive];
}

- (void)addBeadMarkerToView:(UIView *)containerView {
    UIView *bead = [[UIView alloc] initWithFrame:CGRectMake(self.center.x - 13, self.center.y - 13, 26, 26)];
    bead.backgroundColor = [UIColor colorWithWhite:1 alpha:0.92];
    bead.layer.cornerRadius = 13;
    bead.layer.shadowColor = UIColor.blackColor.CGColor;
    bead.layer.shadowOpacity = 0.25;
    bead.layer.shadowRadius = 6;
    bead.layer.shadowOffset = CGSizeMake(0, 3);
    bead.userInteractionEnabled = NO;
    [containerView addSubview:bead];
}

// Arc paths are drawn as circles and then squashed horizontally by belly
// around the center, matching the elliptical icon placement.
- (UIBezierPath *)squashedArcPath:(UIBezierPath *)path {
    if (self.belly != 1) {
        CGAffineTransform transform = CGAffineTransformMake(self.belly, 0, 0, 1,
                                                            self.center.x * (1 - self.belly), 0);
        [path applyTransform:transform];
    }
    return path;
}

- (UIBezierPath *)ringPath {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                        radius:self.radius
                                                    startAngle:self.baseAngle - self.halfAngle
                                                      endAngle:self.baseAngle + self.halfAngle
                                                     clockwise:YES];
    return [self squashedArcPath:path];
}

- (UIBezierPath *)homeArcPathAtRadius:(CGFloat)radius centerAngle:(CGFloat)centerAngle halfSpan:(CGFloat)halfSpan {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                        radius:radius
                                                    startAngle:centerAngle - halfSpan
                                                      endAngle:centerAngle + halfSpan
                                                     clockwise:YES];
    return [self squashedArcPath:path];
}

- (UIBezierPath *)tierArcPathAtRadius:(CGFloat)radius {
    return [self homeArcPathAtRadius:radius centerAngle:self.baseAngle halfSpan:self.halfAngle];
}

- (void)teardown {
    [self.view removeFromSuperview];
    self.view = nil;
    self.iconViews = nil;
    self.iconHolders = nil;
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    self.ringLayer = nil;
    self.outerRingLayer = nil;
    self.homeArcLayer = nil;
    self.active = NO;
    self.hoverIndex = -1;
    self.tier = 0;
}

- (CAShapeLayer *)dashedRingLayerWithPath:(UIBezierPath *)path strokeAlpha:(CGFloat)strokeAlpha {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = path.CGPath;
    layer.fillColor = UIColor.clearColor.CGColor;
    layer.strokeColor = [UIColor colorWithWhite:1 alpha:strokeAlpha].CGColor;
    layer.lineWidth = 1;
    layer.lineDashPattern = @[@4, @7];
    layer.opacity = 0;
    return layer;
}

- (void)buildRingInView:(UIView *)containerView {
    CAShapeLayer *ring = [self dashedRingLayerWithPath:[self ringPath] strokeAlpha:0.22];
    [containerView.layer addSublayer:ring];
    self.ringLayer = ring;

    if (self.outerScale > 0 && self.outerArcCount >= 1) {
        CAShapeLayer *outer = [self dashedRingLayerWithPath:[self outerRingPath] strokeAlpha:0.14];
        [containerView.layer addSublayer:outer];
        self.outerRingLayer = outer;
    }

    UIColor *homeColor = [UIColor colorWithRed:0.98 green:0.78 blue:0.2 alpha:1];
    CAShapeLayer *home = [self tierArcLayerAtRadius:self.outermostRadius + self.homeGap color:homeColor];
    [containerView.layer addSublayer:home];
    self.homeArcLayer = home;
}

- (UIBezierPath *)outerRingPath {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                        radius:self.radius * self.outerScale
                                                    startAngle:self.baseAngle - self.outerHalfAngle
                                                      endAngle:self.baseAngle + self.outerHalfAngle
                                                     clockwise:YES];
    return [self squashedArcPath:path];
}

- (CAShapeLayer *)tierArcLayerAtRadius:(CGFloat)radius color:(UIColor *)color {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = [self tierArcPathAtRadius:radius].CGPath;
    layer.fillColor = UIColor.clearColor.CGColor;
    layer.strokeColor = color.CGColor;
    layer.lineWidth = 3;
    layer.lineCap = kCALineCapRound;
    layer.opacity = 0;
    return layer;
}

- (void)buildIconsInView:(UIView *)containerView {
    NSInteger count = (NSInteger)self.items.count;
    CGFloat iconSize = self.iconSize;
    NSMutableArray<UIImageView *> *iconViews = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<UIView *> *iconHolders = [NSMutableArray arrayWithCapacity:count];
    for (NSInteger i = 0; i < count; i++) {
        NSDictionary *item = self.items[i];
        UIView *holder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, iconSize, iconSize)];
        holder.center = [self iconCenterAtIndex:i];
        holder.userInteractionEnabled = NO;
        [containerView addSubview:holder];

        id icon = item[@"icon"];
        UIImage *image = [icon isKindOfClass:UIImage.class] ? icon
                                                             : [UIImage systemImageNamed:@"app.fill"];
        UIImageView *iconView = [[UIImageView alloc] initWithImage:image];
        iconView.contentMode = UIViewContentModeScaleAspectFit;
        iconView.frame = holder.bounds;
        iconView.layer.cornerRadius = iconSize * 0.24;
        iconView.layer.cornerCurve = kCACornerCurveContinuous;
        iconView.clipsToBounds = YES;
        iconView.tintColor = UIColor.whiteColor;
        id background = item[@"background"];
        if ([background isKindOfClass:UIColor.class]) {
            iconView.backgroundColor = background;
            iconView.layer.cornerRadius = iconSize * 0.5;
        }
        iconView.alpha = 0;
        iconView.userInteractionEnabled = NO;
        iconView.isAccessibilityElement = NO;
        [holder addSubview:iconView];
        holder.transform = CGAffineTransformMakeScale(0.6, 0.6);

        [iconHolders addObject:holder];
        [iconViews addObject:iconView];
        if ([item[@"running"] boolValue]) [self addRunningDotToHolder:holder];
    }
    self.iconViews = iconViews;
    self.iconHolders = iconHolders;
}

- (void)addRunningDotToHolder:(UIView *)holder {
    CGFloat badgeSize = fmax(self.iconSize * 0.17, 4.5) + 2.4;
    CGFloat badgeInset = fmax(self.iconSize * 0.04, 1);
    UIView *badge = [[UIView alloc] initWithFrame:CGRectMake(self.iconSize - badgeSize - badgeInset,
                                                             badgeInset, badgeSize, badgeSize)];
    badge.tag = 9405;
    badge.backgroundColor = [UIColor colorWithRed:0.2 green:0.78 blue:0.28 alpha:1];
    badge.layer.cornerRadius = badgeSize / 2;
    badge.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.92].CGColor;
    badge.layer.borderWidth = 1.2;
    badge.userInteractionEnabled = NO;
    [holder addSubview:badge];
}

- (NSInteger)arcOrdinalForIndex:(NSInteger)index {
    if (index < 0) return 0;
    if (index < (NSInteger)self.arcOrdinals.count) return self.arcOrdinals[index].integerValue;
    NSInteger ordinal = 0;
    for (NSInteger i = 0; i < index && i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        if (![item[@"dock"] boolValue] && ![item[@"ring"] boolValue]) ordinal += 1;
    }
    return ordinal;
}

- (NSInteger)arcIndexForOrdinal:(NSInteger)ordinal {
    NSInteger current = 0;
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        if ([item[@"dock"] boolValue] || [item[@"ring"] boolValue]) continue;
        if (current == ordinal) return i;
        current += 1;
    }
    return -1;
}

- (NSInteger)outerOrdinalForIndex:(NSInteger)index {
    if (index < 0) return 0;
    if (index < (NSInteger)self.outerOrdinals.count) return self.outerOrdinals[index].integerValue;
    NSInteger ordinal = 0;
    for (NSInteger i = 0; i < index && i < (NSInteger)self.items.count; i++) {
        if ([self.items[i][@"ring"] boolValue]) ordinal += 1;
    }
    return ordinal;
}

- (NSInteger)outerIndexForOrdinal:(NSInteger)ordinal {
    NSInteger current = 0;
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if (![self.items[i][@"ring"] boolValue]) continue;
        if (current == ordinal) return i;
        current += 1;
    }
    return -1;
}

- (CGFloat)angleForOrdinal:(NSInteger)ordinal count:(NSInteger)count {
    if (count - 1 <= 0) return self.baseAngle;
    CGFloat t = (CGFloat)ordinal / (CGFloat)(count - 1);
    if (self.facingLeft) t = 1 - t;
    return self.baseAngle - self.halfAngle + t * 2 * self.halfAngle;
}

- (CGPoint)iconCenterAtIndex:(NSInteger)index {
    if (index >= 0 && index < (NSInteger)self.cornerCenters.count) {
        return self.cornerCenters[index].CGPointValue;
    }
    if (index == self.dockIndex) {
        CGFloat height = self.view ? self.view.bounds.size.height : 0;
        CGFloat y = self.center.y + self.shapeReach;
        if (height > 0) y = fmin(y, height - self.iconSize / 2 - 6);
        return CGPointMake(self.center.x, y);
    }
    NSDictionary *item = self.items[index];
    if ([item[@"ring"] boolValue] && self.outerScale > 0) {
        CGFloat angle = self.baseAngle;
        if (self.outerArcCount > 1) {
            CGFloat t = (CGFloat)[self outerOrdinalForIndex:index] / (CGFloat)(self.outerArcCount - 1);
            if (self.facingLeft) t = 1 - t;
            angle = self.baseAngle - self.outerHalfAngle + t * 2 * self.outerHalfAngle;
        }
        return CGPointMake(self.center.x + self.belly * self.outerScale * self.radius * cos(angle),
                           self.center.y + self.outerScale * self.radius * sin(angle));
    }
    CGFloat angle = [self angleForOrdinal:[self arcOrdinalForIndex:index] count:self.arcCount];
    return CGPointMake(self.center.x + self.belly * self.radius * cos(angle),
                       self.center.y + self.radius * sin(angle));
}

- (void)animateIn {
    if (self.previewMode) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!self.cornerCenters) {
            self.ringLayer.opacity = 1;
            self.homeArcLayer.opacity = 1;
            self.outerRingLayer.opacity = 1;
        }
        [CATransaction commit];
        for (UIImageView *iconView in self.iconViews) iconView.alpha = 1;
        for (UIView *holder in self.iconHolders) holder.transform = CGAffineTransformIdentity;
        self.backgroundGlassView.alpha = 1;
        self.backgroundDimView.alpha = 1;
        return;
    }

    [CATransaction begin];
    [CATransaction setAnimationDuration:0.12];
    if (!self.cornerCenters) {
        self.ringLayer.opacity = 1;
        self.outerRingLayer.opacity = 1;
    }
    [CATransaction commit];

    [UIView animateWithDuration:0.16
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.backgroundGlassView.alpha = 1;
                         self.backgroundDimView.alpha = 1;
                     }
                     completion:nil];

    // Icons pop one after another, nearest to the corner first in corner
    // mode; corner icons also slide in from just past their resting spot.
    NSArray<NSNumber *> *order = nil;
    if (self.cornerCenters) {
        NSMutableArray<NSNumber *> *indexes = [NSMutableArray arrayWithCapacity:self.iconHolders.count];
        for (NSInteger i = 0; i < (NSInteger)self.iconHolders.count; i++) [indexes addObject:@(i)];
        CGPoint corner = self.cornerPoint;
        order = [indexes sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            CGPoint pa = [self iconCenterAtIndex:a.integerValue];
            CGPoint pb = [self iconCenterAtIndex:b.integerValue];
            CGFloat da = hypot(pa.x - corner.x, pa.y - corner.y);
            CGFloat db = hypot(pb.x - corner.x, pb.y - corner.y);
            if (da > db) return NSOrderedDescending;
            if (da < db) return NSOrderedAscending;
            return NSOrderedSame;
        }];
    }
    [self.iconHolders enumerateObjectsUsingBlock:^(UIView *holder, NSUInteger idx, BOOL *stop) {
        NSInteger rank = order ? (NSInteger)[order indexOfObject:@(idx)] : (NSInteger)idx;
        if (order) {
            CGPoint resting = [self iconCenterAtIndex:(NSInteger)idx];
            CGFloat dx = resting.x - self.cornerPoint.x;
            CGFloat dy = resting.y - self.cornerPoint.y;
            CGFloat distance = hypot(dx, dy);
            CGFloat unitX = (distance < 1 ? -1 : dx) / fmax(distance, 1);
            CGFloat unitY = (distance < 1 ? 0 : dy) / fmax(distance, 1);
            CGPoint start = CGPointMake(self.cornerPoint.x + unitX * 26,
                                        self.cornerPoint.y + unitY * 26);
            CGFloat half = holder.bounds.size.width / 2 + 2;
            CGSize viewSize = self.view.bounds.size;
            start.x = fmin(start.x, viewSize.width - half);
            start.y = LCWheelClamp(start.y, half + 6, viewSize.height - half - 6);
            holder.center = start;
        }
        [UIView animateWithDuration:0.34
                              delay:rank * 0.018
             usingSpringWithDamping:0.62
              initialSpringVelocity:0.3
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             holder.transform = CGAffineTransformIdentity;
                             if (order) holder.center = [self iconCenterAtIndex:(NSInteger)idx];
                             if (idx < self.iconViews.count) self.iconViews[idx].alpha = 1;
                         }
                         completion:nil];
    }];
}

- (void)updatePoint:(CGPoint)point {
    if (!self.isActive) return;
    CGFloat dx = point.x - self.center.x;
    CGFloat dy = point.y - self.center.y;
    if (self.belly != 1) dx /= self.belly;
    CGFloat distance = hypot(dx, dy);
    CGFloat homeRadius = self.outermostRadius + self.homeGap;
    NSInteger newTier = distance >= homeRadius ? 1 : 0;
    if (self.tier != newTier) {
        self.tier = newTier;
        [self reflectTier];
        [self fireTierHaptic:newTier];
    }
    if (!self.previewMode && distance >= homeRadius) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.homeArcLayer.path = [self homeArcPathAtRadius:homeRadius
                                               centerAngle:atan2(dy, dx)
                                                  halfSpan:0.39269908169872414].CGPath;
        [CATransaction commit];
    }

    NSInteger candidate = -1;
    if (distance < homeRadius && distance >= self.deadZone) {
        if (self.dockIndex >= 0) {
            CGPoint dockCenter = [self iconCenterAtIndex:self.dockIndex];
            if (hypot(point.x - dockCenter.x, point.y - dockCenter.y) <= self.iconSize) {
                candidate = self.dockIndex;
            }
        }
        if (candidate < 0) {
            CGFloat best = self.iconSize * 0.75;
            for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
                if (i == self.dockIndex) continue;
                CGPoint iconCenter = [self iconCenterAtIndex:i];
                CGFloat d = hypot(point.x - iconCenter.x, point.y - iconCenter.y);
                if (d < best) {
                    best = d;
                    candidate = i;
                }
            }
        }
    }
    if (candidate != self.hoverIndex) [self reflectHover:candidate];

    // Corner icons can sit past the home radius; reaching one there drops
    // the wheel back out of the home tier.
    if (!self.cornerCenters || candidate >= 0 || distance < self.deadZone) return;
    CGFloat best = self.iconSize * 0.75;
    NSInteger nearest = -1;
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if (i == self.dockIndex) continue;
        CGPoint iconCenter = [self iconCenterAtIndex:i];
        CGFloat d = hypot(point.x - iconCenter.x, point.y - iconCenter.y);
        if (d < best) {
            best = d;
            nearest = i;
        }
    }
    if (nearest >= 0 && self.tier != 0) {
        self.tier = 0;
        [self reflectTier];
    }
}

- (void)reflectTier {
    if (self.cornerCenters) return;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.16];
    self.ringLayer.opacity = self.tier > 0 ? 0.35f : 1;
    self.homeArcLayer.opacity = self.tier > 0 ? 1 : 0;
    [CATransaction commit];
}

- (void)applyHoverAtIndex:(NSInteger)index selected:(BOOL)selected {
    if (index < 0 || index >= (NSInteger)self.iconViews.count) return;
    UIImageView *iconView = self.iconViews[index];
    UIView *holder = index < (NSInteger)self.iconHolders.count ? self.iconHolders[index] : nil;
    CGFloat scale = selected ? 1.5 : 1;
    [UIView animateWithDuration:0.16
                          delay:0
                        options:UIViewAnimationOptionAllowUserInteraction |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         holder.transform = CGAffineTransformMakeScale(scale, scale);
                         iconView.alpha = 1;
                     }
                     completion:nil];
    iconView.layer.shadowColor = UIColor.blackColor.CGColor;
    iconView.layer.shadowOpacity = selected ? 0.32f : 0;
    iconView.layer.shadowRadius = selected ? 10 : 0;
    iconView.layer.shadowOffset = CGSizeMake(0, selected ? 5 : 0);
}

- (void)reflectHover:(NSInteger)index {
    NSInteger previous = self.hoverIndex;
    _hoverIndex = index;
    if (previous != index && previous >= 0) [self applyHoverAtIndex:previous selected:NO];
    if (previous != index && index >= 0) [self applyHoverAtIndex:index selected:YES];
    if (index >= 0) [self fireHoverHaptic];
}

- (void)fireHoverHaptic {
    NSTimeInterval now = CACurrentMediaTime();
    if (self.lastHapticIndex == self.hoverIndex && now - self.lastHapticAt < 0.1) return;
    self.lastHapticIndex = self.hoverIndex;
    self.lastHapticAt = now;
    [self.haptic impactOccurredWithIntensity:0.42];
    [self.haptic prepare];
}

- (void)fireTierHaptic:(NSInteger)tier {
    if (tier == 0) return;
    [self.haptic impactOccurredWithIntensity:0.6];
    [self.haptic prepare];
}

- (void)cancel {
    self.previewMode = NO;
    if (!self.isActive) {
        [self teardown];
        return;
    }
    UIView *container = self.view;
    NSArray<UIView *> *holders = self.iconHolders;
    CAShapeLayer *ring = self.ringLayer;
    CAShapeLayer *outerRing = self.outerRingLayer;
    CAShapeLayer *homeArc = self.homeArcLayer;
    self.active = NO;

    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    ring.opacity = 0;
    outerRing.opacity = 0;
    homeArc.opacity = 0;
    [CATransaction commit];

    [UIView animateWithDuration:0.16
                     animations:^{
                         for (UIView *holder in holders) {
                             holder.transform = CGAffineTransformMakeScale(0.7, 0.7);
                             holder.alpha = 0;
                         }
                         self.backgroundGlassView.alpha = 0;
                         self.backgroundDimView.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         [container removeFromSuperview];
                     }];

    self.view = nil;
    self.iconViews = nil;
    self.iconHolders = nil;
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    self.ringLayer = nil;
    self.outerRingLayer = nil;
    self.homeArcLayer = nil;
    self.hoverIndex = -1;
    self.tier = 0;
}

@end
