#import "FMSettingsAccordion.h"

NS_ASSUME_NONNULL_BEGIN

@class FMWheelSettingsController;

// The integrator's side of the wheel settings page (FMManager in batch 4).
// Every method is optional: the page builds its own rows and writes its own
// preferences through LCOrbitStorage under the LCFloatingMenu module, so a
// nil manager still gives a working page. What the manager adds is the
// live feedback only it can provide — the real wheel previewing on screen,
// the theme colours, and the multitask presentation switch.
@protocol FMWheelSettingsManager <NSObject>
@optional
// The overlay window, used to decide portrait vs landscape preference keys
// when the settings page itself is not in a window yet.
@property(nonatomic,readonly,nullable) UIWindow *window;
// Theme colours; nil falls back to the system colours.
@property(nonatomic,readonly,nullable) UIColor *wheelSettingsBackgroundColor;
@property(nonatomic,readonly,nullable) UIColor *wheelSettingsSurfaceColor;
@property(nonatomic,readonly,nullable) UIColor *wheelSettingsTextColor;
@property(nonatomic,readonly,nullable) UIColor *wheelSettingsSecondaryColor;
@property(nonatomic,readonly,nullable) UIColor *wheelSettingsAccentColor;
// Current wheel shape as @{@"reach":, @"span":, @"bulge":}. Unimplemented:
// the page derives it from the preferences, legacy wheelRadius included.
- (NSDictionary<NSString *,NSNumber *> *)wheelShapeValues;
// Draws the handle preview into the host view. Unimplemented: the page
// uses LCOrbitEdgeHandle's own preview builder.
- (void)buildEdgeHandlePreviewInView:(UIView *)view
                               reach:(CGFloat)reach
                              length:(CGFloat)length
                               alpha:(CGFloat)alpha;
// A shape slider is being dragged: show/update the real wheel preview.
// The slider's tag says which value it is (40 reach, 41 span, 42 bulge,
// 43 arc gap, 44 icon size, 62 outer count); its value is already staged
// into the preferences the preview reads.
- (void)updateWheelPreviewForSlider:(UISlider *)slider value:(CGFloat)value;
// The drag ended, or the page is going away: retract the preview.
- (void)hideWheelPreview;
// A slider was released and its value committed. The preference is already
// written; this is the integrator's cue to redraw the handle/wheel.
- (void)valueSliderChanged:(UISlider *)slider;
// A switch on the page changed and was committed, before the page rebuilds
// its conditional rows.
- (void)wheelSettings:(FMWheelSettingsController *)controller
    didChangeSwitchKey:(NSString *)key tag:(NSInteger)tag value:(BOOL)value;
// The iPhone/iPad task-presentation segmented control (tag-less, in the
// behaviour group). Unimplemented: the page applies it through
// LCOrbitMultitask itself and restores the selection on failure.
- (void)multitaskPresentationChanged:(UISegmentedControl *)control;
@end

// The wheel settings page from LCFloatingMenu 1.3.19
// (FMWheelSettingsController), reimplemented on the accordion base class.
// Four groups: handle style, auto-fade, wheel shape, wheel behaviour.
// Slider values are staged into the preferences as they drag (so a live
// preview reads the new value) and committed on release; switches commit
// immediately and rebuild the page so conditional rows follow.
//
// Every key is orientation-scoped except edgeZoneEnabled: in landscape the
// page edits the "land."-prefixed values, as its own note says.
@interface FMWheelSettingsController : FMSettingsAccordionController

@property(nonatomic,weak,nullable) id<FMWheelSettingsManager> manager;
@property(nonatomic,strong,nullable) UIView *handlePreviewHost;
@property(nonatomic,assign) BOOL rebuilding;
@property(nonatomic,strong,nullable) UIView *alphaVeil;
@property(nonatomic,assign) BOOL alphaVeilDim;

- (instancetype)initWithManager:(nullable id<FMWheelSettingsManager>)manager;

// Rebuilds the whole page in place, preserving the open group and the
// scroll position. Called on load and after every switch change.
- (void)rebuild;
- (UIControl *)headerForGroup:(NSInteger)group;
- (void)add:(UIView *)row to:(UIStackView *)rows group:(NSInteger)group;
- (void)addGroup:(NSInteger)group;

- (void)addHandleRows:(UIStackView *)rows manager:(nullable id<FMWheelSettingsManager>)manager;
- (void)addFadeRows:(UIStackView *)rows manager:(nullable id<FMWheelSettingsManager>)manager;
- (void)addShapeRows:(UIStackView *)rows manager:(nullable id<FMWheelSettingsManager>)manager;
- (void)addBehaviorRows:(UIStackView *)rows manager:(nullable id<FMWheelSettingsManager>)manager;

// Redraws the handle preview; tag 55/56/57 overrides reach/length/alpha
// with `value` (a slider mid-drag), tag 0 redraws from the preferences.
- (void)refreshHandlePreviewWithTag:(NSInteger)tag value:(CGFloat)value;

// Row builders. Each returns the row view to record with add:to:group:.
// `key` is the already orientation-scoped preference key the row writes.
- (UIView *)valueRow:(nullable id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                 tag:(NSInteger)tag
              format:(NSString * (^)(CGFloat value))format;
- (UIView *)handleRow:(nullable id<FMWheelSettingsManager>)manager
                title:(NSString *)title key:(NSString *)key
                  min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                  tag:(NSInteger)tag
               format:(NSString * (^)(CGFloat value))format;
- (UIView *)wheelRow:(nullable id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def
                 tag:(NSInteger)tag
              format:(NSString * (^)(CGFloat value))format
                hint:(NSString *)hint;
- (UIView *)alphaRow:(nullable id<FMWheelSettingsManager>)manager
               title:(NSString *)title key:(NSString *)key
                 def:(CGFloat)def tag:(NSInteger)tag;
- (UIView *)switchRow:(nullable id<FMWheelSettingsManager>)manager
                title:(NSString *)title key:(NSString *)key
                  def:(BOOL)def tag:(NSInteger)tag;
- (UIView *)outerCountRow:(nullable id<FMWheelSettingsManager>)manager;

- (void)pageSwitchChanged:(UISwitch *)control;
- (void)handleSliderChanged:(UISlider *)slider;
- (void)handleSliderReleased:(UISlider *)slider;
- (void)outerSliderLive:(UISlider *)slider;
- (void)alphaSliderTouchDown:(UISlider *)slider;
- (void)alphaSliderChanged:(UISlider *)slider;
- (void)alphaSliderTouchUp:(UISlider *)slider;
- (void)removeAlphaVeil;

@end

NS_ASSUME_NONNULL_END
