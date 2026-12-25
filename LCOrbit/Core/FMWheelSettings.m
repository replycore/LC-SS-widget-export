#import "FMWheelSettings.h"
#import "LCOrbitEdgeHandle.h"
#import "LCOrbitHost.h"
#import "LCOrbitMultitask.h"
#import "LCOrbitStorage.h"
#import <math.h>

// Reimplemented from the LCFloatingMenu 1.3.19 wheel settings page: four
// accordion groups, orientation-scoped keys, live handle preview, the
// background-dim veil preview, and conditional rows that follow switches.
// There is deliberately no glass row: 1.3.19 removed that UI while keeping
// the engine keys (wheelGlassBackground / wheelGlassAlpha) and the veil's
// glass form, so the alpha row below still supports tag 67.

static CGFloat FMWheelClamp(CGFloat x, CGFloat a, CGFloat b) { return fmax(a, fmin(b, x)); }

// A slider that carries the preference it writes and how its value reads.
@interface FMWheelSlider : UISlider
@property(nonatomic,copy) NSString *preferenceKey;
@property(nonatomic,copy) NSString * (^format)(CGFloat value);
@property(nonatomic,weak) UILabel *valueLabel;
@end
@implementation FMWheelSlider
@end

@interface FMWheelSwitch : UISwitch
@property(nonatomic,copy) NSString *preferenceKey;
@end
@implementation FMWheelSwitch
@end

@interface FMWheelSettingsController ()
@property(nonatomic,assign) NSInteger lastPresentation;
@end

@implementation FMWheelSettingsController

- (instancetype)initWithManager:(id<FMWheelSettingsManager>)manager {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _manager = manager;
    }
    return self;
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
}

// MARK: Theme

- (UIColor *)backgroundColor {
    if ([self.manager respondsToSelector:@selector(wheelSettingsBackgroundColor)] &&
        self.manager.wheelSettingsBackgroundColor)
        return self.manager.wheelSettingsBackgroundColor;
    return UIColor.systemGroupedBackgroundColor;
}

- (UIColor *)surfaceColor {
    if ([self.manager respondsToSelector:@selector(wheelSettingsSurfaceColor)] &&
        self.manager.wheelSettingsSurfaceColor)
        return self.manager.wheelSettingsSurfaceColor;
    return UIColor.secondarySystemGroupedBackgroundColor;
}

- (UIColor *)textColor {
    if ([self.manager respondsToSelector:@selector(wheelSettingsTextColor)] &&
        self.manager.wheelSettingsTextColor)
        return self.manager.wheelSettingsTextColor;
    return UIColor.labelColor;
}

- (UIColor *)secondaryColor {
    if ([self.manager respondsToSelector:@selector(wheelSettingsSecondaryColor)] &&
        self.manager.wheelSettingsSecondaryColor)
        return self.manager.wheelSettingsSecondaryColor;
    return UIColor.secondaryLabelColor;
}

- (UIColor *)accentColor {
    if ([self.manager respondsToSelector:@selector(wheelSettingsAccentColor)] &&
        self.manager.wheelSettingsAccentColor)
        return self.manager.wheelSettingsAccentColor;
    return UIColor.systemBlueColor;
}

// MARK: Preferences

- (UIWindow *)preferenceWindow {
    if (self.view.window) return self.view.window;
    if ([self.manager respondsToSelector:@selector(window)]) return self.manager.window;
    return nil;
}

- (NSString *)oriented:(NSString *)key {
    return [LCOrbitEdgeHandle orientedKey:key forWindow:[self preferenceWindow]];
}

- (CGFloat)number:(NSString *)key def:(CGFloat)def {
    return [LCOrbitEdgeHandle doubleForKey:key window:[self preferenceWindow] defaultValue:def];
}

- (BOOL)flag:(NSString *)key def:(BOOL)def {
    return [LCOrbitEdgeHandle boolForKey:key window:[self preferenceWindow] defaultValue:def];
}

- (void)write:(id)value key:(NSString *)key {
    [LCOrbitEdgeHandle setObject:value forKey:key];
}

// The wheel's shape, with the legacy single-radius migration: a stored
// wheelReach means the three-value form is in use; otherwise the old
// wheelRadius expands to reach / span / bulge.
- (NSDictionary<NSString *,NSNumber *> *)shapeValues {
    if ([self.manager respondsToSelector:@selector(wheelShapeValues)]) {
        NSDictionary *values = [self.manager wheelShapeValues];
        if (values[@"reach"] && values[@"span"] && values[@"bulge"]) return values;
    }
    NSString *reachKey = [self oriented:@"wheelReach"];
    id stored = [LCOrbitStorage objectForKey:reachKey module:@"LCFloatingMenu"];
    if (![stored isKindOfClass:NSNumber.class])
        stored = [LCOrbitStorage objectForKey:@"wheelReach" module:@"LCFloatingMenu"];
    if ([stored isKindOfClass:NSNumber.class]) {
        return @{@"reach": @(FMWheelClamp([self number:@"wheelReach" def:118], 60, 260)),
                 @"span":  @(FMWheelClamp([self number:@"wheelSpan" def:229], 80, 520)),
                 @"bulge": @(FMWheelClamp([self number:@"wheelBulge" def:90], 6, 220))};
    }
    id legacy = [LCOrbitStorage objectForKey:@"wheelRadius" module:@"LCFloatingMenu"];
    CGFloat radius = [legacy isKindOfClass:NSNumber.class] ? [legacy doubleValue] : 118;
    radius = FMWheelClamp(isfinite(radius) ? radius : 118, 90, 170);
    return @{@"reach": @(radius),
             @"span": @(2 * radius * .9711483779210446),
             @"bulge": @(radius * 1.5707963267948966)};
}

// MARK: Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    [self prepareAccordion];
    self.title = @"轮盘设置";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = [self backgroundColor];
    self.accordionTextColor = [self textColor];
    self.accordionSecondaryColor = [self secondaryColor];

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    self.scroll = scroll;
    [self rebuild];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self removeAlphaVeil];
    if ([self.manager respondsToSelector:@selector(hideWheelPreview)])
        [self.manager hideWheelPreview];
}

- (void)rebuild {
    if (self.rebuilding || !self.isViewLoaded) return;
    self.rebuilding = YES;
    [self removeAlphaVeil];
    [self prepareAccordion];
    CGPoint offset = self.scroll.contentOffset;

    [self.stack removeFromSuperview];
    [self.bodyRows removeAllObjects];
    [self.groupStacks removeAllObjects];
    [self.chevrons removeAllObjects];
    [self.headers removeAllObjects];
    self.handlePreviewHost = nil;
    self.view.backgroundColor = [self backgroundColor];
    self.accordionTextColor = [self textColor];
    self.accordionSecondaryColor = [self secondaryColor];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.topAnchor
                                         constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.leadingAnchor
                                             constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.trailingAnchor
                                              constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:self.scroll.contentLayoutGuide.bottomAnchor
                                            constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:self.scroll.frameLayoutGuide.widthAnchor
                                           constant:-32],
    ]];
    self.stack = stack;

    [stack addArrangedSubview:[self sectionHeader:@"预览"
        subtitle:@"展开分组拖动里面的滑杆，屏幕上的真轮盘实时跟着变；松手后约一秒半自动收起。"]];
    for (NSInteger group = 0; group < 4; group++) [self addGroup:group];

    [self applyVisibilityAnimated:NO];
    [self.view layoutIfNeeded];
    CGFloat maxOffset = MAX(self.scroll.contentSize.height -
                            CGRectGetHeight(self.scroll.bounds), 0);
    self.scroll.contentOffset = CGPointMake(offset.x, FMWheelClamp(offset.y, 0, maxOffset));
    self.rebuilding = NO;
}

- (UIView *)sectionHeader:(NSString *)title subtitle:(NSString *)subtitle {
    UIStackView *rows = [[UIStackView alloc] init];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 4;
    UILabel *heading = [[UILabel alloc] init];
    heading.text = title;
    heading.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    heading.textColor = [self secondaryColor];
    [rows addArrangedSubview:heading];
    if (subtitle.length) {
        UILabel *note = [[UILabel alloc] init];
        note.text = subtitle;
        note.font = [UIFont systemFontOfSize:12];
        note.textColor = [self secondaryColor];
        note.numberOfLines = 0;
        [rows addArrangedSubview:note];
    }
    return rows;
}

- (UIView *)noteLabel:(NSString *)text {
    UILabel *note = [[UILabel alloc] init];
    note.text = text;
    note.font = [UIFont systemFontOfSize:12];
    note.textColor = [self secondaryColor];
    note.numberOfLines = 0;
    return [self insetRow:note];
}

// Wraps content with the page's horizontal row inset.
- (UIView *)insetRow:(UIView *)content {
    UIView *row = [[UIView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
        [content.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [content.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-8],
    ]];
    return row;
}

- (UIControl *)headerForGroup:(NSInteger)group {
    return [self accordionHeaderForGroup:group
        titles:@[@"把手样式", @"停手自动淡化", @"转盘形状", @"转盘行为"]
        symbols:@[@"capsule.portrait", @"circle.lefthalf.filled",
                  @"circle.dotted", @"hand.tap"]];
}

- (void)add:(UIView *)row to:(UIStackView *)rows group:(NSInteger)group {
    [self addBodyRow:row to:rows group:group];
}

- (void)addGroup:(NSInteger)group {
    UIStackView *rows = [[UIStackView alloc] init];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.alignment = UIStackViewAlignmentFill;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    [rows addArrangedSubview:[self headerForGroup:group]];
    [self.groupStacks addObject:rows];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [self surfaceColor];
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [card addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.topAnchor constraintEqualToAnchor:card.topAnchor],
        [rows.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];
    [self.stack addArrangedSubview:card];

    switch (group) {
        case 0: [self addHandleRows:rows manager:self.manager]; break;
        case 1: [self addFadeRows:rows manager:self.manager]; break;
        case 2: [self addShapeRows:rows manager:self.manager]; break;
        default: [self addBehaviorRows:rows manager:self.manager]; break;
    }
}

- (void)accordionDidApplyVisibility {
    // The preview host only has a real width once its group is open.
    if (self.openGroup == 0 && self.handlePreviewHost.superview) {
        [self.handlePreviewHost.superview layoutIfNeeded];
        if (CGRectGetWidth(self.handlePreviewHost.bounds) > 10)
            [self refreshHandlePreviewWithTag:0 value:0];
    }
}

// MARK: Row builders

- (FMWheelSlider *)sliderInRow:(UIView *)row {
    for (UIView *subview in row.subviews) {
        if ([subview isKindOfClass:FMWheelSlider.class]) return (FMWheelSlider *)subview;
        FMWheelSlider *found = [self sliderInRow:subview];
        if (found) return found;
    }
    return nil;
}

- (UIView *)sliderRowTitle:(NSString *)title
                       key:(NSString *)key
                       min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                       tag:(NSInteger)tag
                    format:(NSString * (^)(CGFloat))format
                      hint:(NSString *)hint {
    UIStackView *content = [[UIStackView alloc] init];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 2;

    UIStackView *line = [[UIStackView alloc] init];
    line.axis = UILayoutConstraintAxisHorizontal;
    line.alignment = UIStackViewAlignmentCenter;
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    label.textColor = [self textColor];
    [line addArrangedSubview:label];
    UILabel *value = [[UILabel alloc] init];
    value.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    value.textColor = [self secondaryColor];
    value.textAlignment = NSTextAlignmentRight;
    [line addArrangedSubview:value];
    [content addArrangedSubview:line];

    FMWheelSlider *slider = [[FMWheelSlider alloc] init];
    slider.tag = tag;
    slider.preferenceKey = key;
    slider.format = format;
    slider.valueLabel = value;
    slider.minimumValue = min;
    slider.maximumValue = max;
    slider.value = FMWheelClamp(def, min, max);
    slider.continuous = YES;
    slider.tintColor = [self accentColor];
    slider.accessibilityLabel = title;
    value.text = format ? format(slider.value) : @"";
    [slider addTarget:self action:@selector(sliderChanged:)
        forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(sliderReleased:)
        forControlEvents:UIControlEventTouchUpInside |
                         UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    [content addArrangedSubview:slider];

    if (hint.length) {
        UILabel *note = [[UILabel alloc] init];
        note.text = hint;
        note.font = [UIFont systemFontOfSize:12];
        note.textColor = [self secondaryColor];
        note.numberOfLines = 0;
        [content addArrangedSubview:note];
    }
    return [self insetRow:content];
}

- (void)sliderChanged:(FMWheelSlider *)slider {
    // Stage into the preferences as it drags so live previews read the new
    // value; the release handler is the commit cue for the integrator.
    [self write:@(slider.value) key:slider.preferenceKey];
    if (slider.format) slider.valueLabel.text = slider.format(slider.value);
}

- (void)sliderReleased:(FMWheelSlider *)slider {
    [self write:@(slider.value) key:slider.preferenceKey];
    if ([self.manager respondsToSelector:@selector(valueSliderChanged:)])
        [self.manager valueSliderChanged:slider];
}

- (UIView *)valueRow:(id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                 tag:(NSInteger)tag
              format:(NSString * (^)(CGFloat))format {
    return [self sliderRowTitle:title key:key min:min max:max def:def
                            tag:tag format:format hint:nil];
}

- (UIView *)handleRow:(id<FMWheelSettingsManager>)manager
                title:(NSString *)title key:(NSString *)key
                  min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                  tag:(NSInteger)tag
               format:(NSString * (^)(CGFloat))format {
    UIView *row = [self valueRow:manager title:title key:key min:min max:max
                             def:def tag:tag format:format];
    FMWheelSlider *slider = [self sliderInRow:row];
    [slider addTarget:self action:@selector(handleSliderChanged:)
        forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(handleSliderReleased:)
        forControlEvents:UIControlEventTouchUpInside |
                         UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    return row;
}

- (UIView *)wheelRow:(id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                 tag:(NSInteger)tag
              format:(NSString * (^)(CGFloat))format
                hint:(NSString *)hint {
    UIView *row = [self sliderRowTitle:title key:key min:min max:max def:def
                                   tag:tag format:format hint:hint];
    FMWheelSlider *slider = [self sliderInRow:row];
    [slider addTarget:self action:@selector(wheelSliderLive:)
        forControlEvents:UIControlEventValueChanged];
    return row;
}

- (void)wheelSliderLive:(FMWheelSlider *)slider {
    if ([self.manager respondsToSelector:@selector(updateWheelPreviewForSlider:value:)])
        [self.manager updateWheelPreviewForSlider:slider value:slider.value];
}

- (UIView *)alphaRow:(id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 def:(CGFloat)def tag:(NSInteger)tag {
    UIView *row = [self valueRow:manager title:title key:key min:0 max:.6 def:def tag:tag
        format:^NSString *(CGFloat value) {
            return [NSString stringWithFormat:@"%.0f%%", value * 100];
        }];
    FMWheelSlider *slider = [self sliderInRow:row];
    [slider addTarget:self action:@selector(alphaSliderTouchDown:)
        forControlEvents:UIControlEventTouchDown];
    [slider addTarget:self action:@selector(alphaSliderChanged:)
        forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(alphaSliderTouchUp:)
        forControlEvents:UIControlEventTouchUpInside |
                         UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    return row;
}

- (UIView *)switchRow:(id<FMWheelSettingsManager>)manager
                title:(NSString *)title key:(NSString *)key
                  def:(BOOL)def tag:(NSInteger)tag {
    UIView *row = [[UIView alloc] init];
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    label.textColor = [self textColor];
    label.numberOfLines = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:label];
    FMWheelSwitch *control = [[FMWheelSwitch alloc] init];
    control.tag = tag;
    control.preferenceKey = key;
    control.on = def;
    control.onTintColor = UIColor.systemGreenColor;
    control.accessibilityLabel = title;
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [control addTarget:self action:@selector(pageSwitchChanged:)
        forControlEvents:UIControlEventValueChanged];
    [row addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:8],
        [label.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor constant:-8],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:control.leadingAnchor
                                                        constant:-12],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    return row;
}

- (void)pageSwitchChanged:(UISwitch *)control {
    if (self.rebuilding) return;
    NSString *key = [control isKindOfClass:FMWheelSwitch.class]
        ? ((FMWheelSwitch *)control).preferenceKey : nil;
    if (key.length) [self write:@(control.isOn) key:key];
    if ([self.manager respondsToSelector:
            @selector(wheelSettings:didChangeSwitchKey:tag:value:)])
        [self.manager wheelSettings:self didChangeSwitchKey:key ?: @""
                                tag:control.tag value:control.isOn];
    // Conditional rows follow the switch, so the page rebuilds in place;
    // rebuild itself preserves the open group and scroll position.
    [self rebuild];
}

// MARK: Handle group

- (void)addHandleRows:(UIStackView *)rows manager:(id<FMWheelSettingsManager>)manager {
    UIView *host = [[UIView alloc] init];
    host.backgroundColor = [self surfaceColor];
    host.layer.cornerRadius = 12;
    host.layer.cornerCurve = kCACornerCurveContinuous;
    host.clipsToBounds = YES;
    [host.heightAnchor constraintEqualToConstant:96].active = YES;
    self.handlePreviewHost = host;
    [self add:[self insetRow:host] to:rows group:0];

    [self add:[self handleRow:manager title:@"凸出宽度"
        key:[self oriented:@"edgeHandleReach"] min:12 max:34
        def:FMWheelClamp([self number:@"edgeHandleReach" def:22], 12, 34) tag:55
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 点", v]; }]
        to:rows group:0];
    [self add:[self handleRow:manager title:@"长度"
        key:[self oriented:@"edgeHandleLength"] min:40 max:120
        def:FMWheelClamp([self number:@"edgeHandleLength" def:56], 40, 120) tag:56
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 点", v]; }]
        to:rows group:0];
    [self add:[self handleRow:manager title:@"透明度"
        key:[self oriented:@"edgeHandleAlpha"] min:.2 max:1
        def:FMWheelClamp([self number:@"edgeHandleAlpha" def:.5], .2, 1) tag:57
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f%%", v * 100]; }]
        to:rows group:0];
    [self add:[self noteLabel:@"滑杆横竖屏各存一套，横着进本页调的就是横屏的值。"]
           to:rows group:0];
}

- (void)refreshHandlePreviewWithTag:(NSInteger)tag value:(CGFloat)value {
    UIView *host = self.handlePreviewHost;
    if (!host) return;
    CGFloat reach = FMWheelClamp([self number:@"edgeHandleReach" def:22], 12, 34);
    CGFloat length = FMWheelClamp([self number:@"edgeHandleLength" def:56], 40, 120);
    CGFloat alpha = FMWheelClamp([self number:@"edgeHandleAlpha" def:.5], 0, 1);
    if (tag == 55) reach = FMWheelClamp(value, 12, 34);
    if (tag == 56) length = FMWheelClamp(value, 40, 120);
    if (tag == 57) alpha = FMWheelClamp(value, 0, 1);
    if ([self.manager respondsToSelector:
            @selector(buildEdgeHandlePreviewInView:reach:length:alpha:)])
        [self.manager buildEdgeHandlePreviewInView:host reach:reach length:length alpha:alpha];
    else
        [LCOrbitEdgeHandle buildEdgeHandlePreviewInView:host
                                                  reach:reach length:length alpha:alpha];
}

- (void)handleSliderChanged:(UISlider *)slider {
    if (slider.tag >= 55 && slider.tag <= 57)
        [self refreshHandlePreviewWithTag:slider.tag value:slider.value];
}

- (void)handleSliderReleased:(UISlider *)slider {
    [self refreshHandlePreviewWithTag:slider.tag value:slider.value];
}

// MARK: Fade group

- (void)addFadeRows:(UIStackView *)rows manager:(id<FMWheelSettingsManager>)manager {
    BOOL autoFade = [self flag:@"edgeHandleAutoFade" def:YES];
    [self add:[self switchRow:manager title:@"停手自动淡化"
        key:[self oriented:@"edgeHandleAutoFade"] def:autoFade tag:58]
        to:rows group:1];
    if (!autoFade) return;
    [self add:[self valueRow:manager title:@"停手多久淡化"
        key:[self oriented:@"edgeHandleFadeDelay"] min:1 max:10
        def:FMWheelClamp([self number:@"edgeHandleFadeDelay" def:3], 1, 10) tag:59
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 秒", v]; }]
        to:rows group:1];
    [self add:[self valueRow:manager title:@"淡化后的透明度"
        key:[self oriented:@"edgeHandleFadedAlpha"] min:0 max:1
        def:FMWheelClamp([self number:@"edgeHandleFadedAlpha" def:.2], 0, 1) tag:60
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f%%", v * 100]; }]
        to:rows group:1];
}

// MARK: Shape group

- (void)addShapeRows:(UIStackView *)rows manager:(id<FMWheelSettingsManager>)manager {
    NSDictionary<NSString *,NSNumber *> *shape = [self shapeValues];
    CGFloat reach = shape[@"reach"].doubleValue;
    [self add:[self wheelRow:manager title:@"伸展距离"
        key:[self oriented:@"wheelReach"] min:60 max:260 def:reach tag:40
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 点", v]; }
        hint:@"按住拖动，转盘实时伸远收近；张开的宽度和弧的鼓度不变"]
        to:rows group:2];
    [self add:[self wheelRow:manager title:@"张开宽度"
        key:[self oriented:@"wheelSpan"] min:80 max:520
        def:shape[@"span"].doubleValue tag:41
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 点", v]; }
        hint:@"按住拖动，两边图标实时上下张开收拢；伸出的距离和鼓度不变"]
        to:rows group:2];
    [self add:[self wheelRow:manager title:@"弧的鼓度"
        key:[self oriented:@"wheelBulge"] min:6 max:220
        def:shape[@"bulge"].doubleValue tag:42
        format:^NSString *(CGFloat v) {
            return v >= reach - .5
                ? [NSString stringWithFormat:@"%.0f 点（半圆最胖）", v]
                : [NSString stringWithFormat:@"%.0f 点", v];
        }
        hint:@"按住拖动，弧中间实时鼓起压平；到伸展距离就是半圆（最胖）"]
        to:rows group:2];
    CGFloat iconSize = [self number:@"wheelIconSize" def:28];
    iconSize = iconSize > 0 ? FMWheelClamp(iconSize, 16, 60) : 28;
    [self add:[self wheelRow:manager title:@"图标大小"
        key:[self oriented:@"wheelIconSize"] min:16 max:60 def:iconSize tag:44
        format:^NSString *(CGFloat v) {
            return v >= 60
                ? [NSString stringWithFormat:@"%.0f 点（已到上限）", v]
                : [NSString stringWithFormat:@"%.0f 点", v];
        }
        hint:@"拖动调图标固定大小；圆弧不变、只有图标变。放不下时自动停在最大值"]
        to:rows group:2];
    [self add:[self wheelRow:manager title:@"黄弧距离"
        key:[self oriented:@"wheelArcGap"] min:30 max:200
        def:FMWheelClamp([self number:@"wheelArcGap" def:48], 30, 200) tag:43
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"离圈 %.0f 点", v]; }
        hint:@"按住拖动，屏幕上的黄弧会跟着内外移动；数值越小越贴近图标"]
        to:rows group:2];
}

// MARK: Behaviour group

- (UIView *)outerCountRow:(id<FMWheelSettingsManager>)manager {
    UIView *row = [self valueRow:manager title:@"第二圈应用数"
        key:[self oriented:@"wheelOuterCount"] min:0 max:14
        def:FMWheelClamp([self number:@"wheelOuterCount" def:0], 0, 14) tag:62
        format:^NSString *(CGFloat v) {
            return v < .5 ? @"自动" : [NSString stringWithFormat:@"%.0f 个", v];
        }];
    FMWheelSlider *slider = [self sliderInRow:row];
    slider.continuous = YES;
    [slider addTarget:self action:@selector(outerSliderLive:)
        forControlEvents:UIControlEventValueChanged];
    return row;
}

- (void)outerSliderLive:(UISlider *)slider {
    if (slider.tag != 62) return;
    if ([self.manager respondsToSelector:@selector(updateWheelPreviewForSlider:value:)])
        [self.manager updateWheelPreviewForSlider:slider value:slider.value];
}

- (void)addBehaviorRows:(UIStackView *)rows manager:(id<FMWheelSettingsManager>)manager {
    // The one non-orientation-scoped switch on the page.
    id stored = [LCOrbitStorage objectForKey:@"edgeZoneEnabled" module:@"LCFloatingMenu"];
    BOOL zone = [stored isKindOfClass:NSNumber.class] ? [stored boolValue] : NO;
    [self add:[self switchRow:manager title:@"全屏侧边呼出（隐身把手）"
        key:@"edgeZoneEnabled" def:zone tag:69] to:rows group:3];
    [self add:[self noteLabel:
        @"开启后把手隐身：右缘按住往里拉出转盘，长按进设置；热区宽度跟随「把手样式」的凸出宽度滑杆。"]
        to:rows group:3];
    [self add:[self valueRow:manager title:@"轮盘应用数"
        key:[self oriented:@"wheelItemCount"] min:3 max:9
        def:FMWheelClamp([self number:@"wheelItemCount" def:5], 3, 9) tag:39
        format:^NSString *(CGFloat v) { return [NSString stringWithFormat:@"%.0f 个", v]; }]
        to:rows group:3];
    BOOL outer = [self flag:@"wheelOuterEnabled" def:YES];
    [self add:[self switchRow:manager title:@"第二圈应用（更多应用上外圈）"
        key:[self oriented:@"wheelOuterEnabled"] def:outer tag:61] to:rows group:3];
    if (outer) [self add:[self outerCountRow:manager] to:rows group:3];
    [self add:[self switchRow:manager title:@"向内拉直接回桌面（不出转盘）"
        key:[self oriented:@"wheelDirectHome"]
        def:[self flag:@"wheelDirectHome" def:NO] tag:45] to:rows group:3];
    BOOL dim = [self flag:@"wheelDimBackground" def:NO];
    [self add:[self switchRow:manager title:@"展开时压暗背景（黑色遮罩）"
        key:[self oriented:@"wheelDimBackground"] def:dim tag:63] to:rows group:3];
    if (dim) {
        [self add:[self alphaRow:manager title:@"压暗浓度"
            key:[self oriented:@"wheelDimAlpha"]
            def:FMWheelClamp([self number:@"wheelDimAlpha" def:.18], 0, .6) tag:66]
            to:rows group:3];
    }
    if ([LCOrbitHost isHostUI] && [LCOrbitMultitask isEnabled]) {
        UISegmentedControl *control = [[UISegmentedControl alloc]
            initWithItems:@[@"iPhone", @"iPad"]];
        self.lastPresentation = [LCOrbitMultitask taskSwitcherPresentation];
        control.selectedSegmentIndex = FMWheelClamp(self.lastPresentation, 0, 1);
        control.accessibilityLabel = @"任务呈现方式";
        if ([self.manager respondsToSelector:@selector(multitaskPresentationChanged:)])
            [control addTarget:self.manager
                        action:@selector(multitaskPresentationChanged:)
              forControlEvents:UIControlEventValueChanged];
        else
            [control addTarget:self action:@selector(presentationChanged:)
              forControlEvents:UIControlEventValueChanged];
        UIView *row = [[UIView alloc] init];
        [row.heightAnchor constraintEqualToConstant:60].active = YES;
        control.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:control];
        [NSLayoutConstraint activateConstraints:@[
            [control.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
            [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
            [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        ]];
        [self add:row to:rows group:3];
    }
}

- (void)presentationChanged:(UISegmentedControl *)control {
    NSError *error = nil;
    if (![LCOrbitMultitask setTaskSwitcherPresentation:control.selectedSegmentIndex
                                                 error:&error]) {
        control.selectedSegmentIndex = self.lastPresentation;
        return;
    }
    self.lastPresentation = control.selectedSegmentIndex;
}

// MARK: Alpha veil preview

- (void)alphaSliderTouchDown:(UISlider *)slider {
    if (slider.tag != 66 && slider.tag != 67) return;
    [self removeAlphaVeil];
    UIWindow *window = self.view.window;
    if (!window) return;
    UIView *veil = [[UIView alloc] initWithFrame:window.bounds];
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    veil.accessibilityLabel = @"背景浓度预览";
    self.alphaVeilDim = slider.tag == 66;
    veil.backgroundColor = [UIColor colorWithWhite:self.alphaVeilDim ? 0 : 1
                                              alpha:slider.value];
    [window addSubview:veil];
    self.alphaVeil = veil;
}

- (void)alphaSliderChanged:(UISlider *)slider {
    if (slider.tag != 66 && slider.tag != 67) return;
    if (!self.alphaVeil) return;
    self.alphaVeil.backgroundColor =
        [UIColor colorWithWhite:self.alphaVeilDim ? 0 : 1 alpha:slider.value];
}

- (void)alphaSliderTouchUp:(UISlider *)slider {
    if (slider.tag != 66 && slider.tag != 67) return;
    UIView *veil = self.alphaVeil;
    self.alphaVeil = nil;
    [UIView animateWithDuration:.2 delay:0
        options:UIViewAnimationOptionCurveEaseInOut
        animations:^{ veil.alpha = 0; }
        completion:^(BOOL finished) { [veil removeFromSuperview]; }];
}

- (void)removeAlphaVeil {
    [self.alphaVeil removeFromSuperview];
    self.alphaVeil = nil;
}

@end
