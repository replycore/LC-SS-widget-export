#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// The grouped settings-page base class from LCFloatingMenu 1.3.19
// (FMSettingsAccordionController), reimplemented as a reusable component.
//
// The page is a scroll view holding one vertical stack. Each group is its
// own vertical stack (a header row plus its body rows) inside that stack.
// At most one group is open at a time: applying visibility physically
// removes every non-header arranged subview and re-adds only the open
// group's rows, so closed groups cost no height and there is no hidden-
// arranged-subview state to go stale.
//
// Subclasses build the page in their own rebuild step:
//   1. call prepareAccordion, create scroll/stack, and install the stack;
//   2. for each group, make a rows stack, add accordionHeaderForGroup:...
//      as its first arranged subview, append it to groupStacks, and add it
//      to the page stack;
//   3. record every body row with addBodyRow:to:group: (or by appending
//      the same dictionary to bodyRows directly);
//   4. call applyVisibilityAnimated:NO once the page is assembled.
//
// The four accordion* hooks are the subclass's side of the contract; the
// base implementations do nothing / show everything.
@interface FMSettingsAccordionController : UIViewController

@property(nonatomic,strong,nullable) UIScrollView *scroll;
@property(nonatomic,strong,nullable) UIStackView *stack;
// One dictionary per body row: @{@"view": row, @"stack": rows,
// @"group": @(group)}, optionally @"when": an NSNumber the subclass's
// accordionShowsEntry: can test for conditional rows.
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *bodyRows;
// The per-group row stacks, in group order; element 0 of each is its header.
@property(nonatomic,strong) NSMutableArray<UIStackView *> *groupStacks;
@property(nonatomic,strong) NSMutableArray<UIImageView *> *chevrons;
@property(nonatomic,strong) NSMutableArray<UIControl *> *headers;
// The open group, or -1 when every group is closed.
@property(nonatomic,assign) NSInteger openGroup;

// Header colours. Nil means the system label colours; the integrator sets
// these to its theme so the page matches the rest of the settings.
@property(nonatomic,strong,nullable) UIColor *accordionTextColor;
@property(nonatomic,strong,nullable) UIColor *accordionSecondaryColor;

// Creates the four collections if needed. Safe to call on every rebuild;
// a rebuild that wants a clean slate clears the collections itself.
- (void)prepareAccordion;

// A 52 pt header row for `group`: symbol, title, and a chevron that
// rotates a quarter turn while the group is open. The header is appended
// to headers/chevrons and already targets headerTapped:.
- (UIControl *)accordionHeaderForGroup:(NSInteger)group
                                titles:(NSArray<NSString *> *)titles
                               symbols:(NSArray<NSString *> *)symbols;

// Records a body row for later visibility passes. The row is not added to
// its stack here; applyVisibilityAnimated: owns that.
- (void)addBodyRow:(UIView *)row to:(UIStackView *)rows group:(NSInteger)group;

// Shows the open group's rows (subject to accordionShowsEntry:) and
// removes every other body row, updating chevrons and accessibility.
- (void)applyVisibilityAnimated:(BOOL)animated;

// Header tap: opens the tapped group, or closes it when it was open.
- (void)headerTapped:(UIControl *)header;

// Subclass hooks.
- (void)accordionWillApplyVisibility;
- (void)accordionDidApplyVisibility;
// Return NO to keep a recorded row out of its open group (conditional rows).
- (BOOL)accordionShowsEntry:(NSDictionary *)entry;
// Called after a header tap has been applied.
- (void)accordionDidChangeOpenGroup:(NSInteger)group opening:(BOOL)opening;

@end

NS_ASSUME_NONNULL_END
