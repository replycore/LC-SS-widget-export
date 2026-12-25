#import "FMSettingsAccordion.h"

// Reimplemented from the LCFloatingMenu 1.3.19 accordion behaviour: one
// group open at a time, rows physically added/removed rather than hidden,
// chevron rotated a quarter turn for the open group.

@implementation FMSettingsAccordionController

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    if ((self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil])) {
        _openGroup = -1;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _openGroup = -1;
    }
    return self;
}

- (void)prepareAccordion {
    if (!self.bodyRows) self.bodyRows = [NSMutableArray array];
    if (!self.groupStacks) self.groupStacks = [NSMutableArray array];
    if (!self.chevrons) self.chevrons = [NSMutableArray array];
    if (!self.headers) self.headers = [NSMutableArray array];
}

- (UIControl *)accordionHeaderForGroup:(NSInteger)group
                                titles:(NSArray<NSString *> *)titles
                               symbols:(NSArray<NSString *> *)symbols {
    [self prepareAccordion];
    NSString *title = group >= 0 && group < (NSInteger)titles.count ? titles[group] : @"";
    NSString *symbol = group >= 0 && group < (NSInteger)symbols.count ? symbols[group] : @"";
    UIColor *text = self.accordionTextColor ?: UIColor.labelColor;
    UIColor *secondary = self.accordionSecondaryColor ?: UIColor.secondaryLabelColor;

    UIControl *header = [[UIControl alloc] init];
    header.tag = group;
    header.accessibilityLabel = title;
    header.accessibilityTraits = UIAccessibilityTraitButton;
    header.accessibilityValue = @"已收起";
    [header addTarget:self action:@selector(headerTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    [header.heightAnchor constraintEqualToConstant:52].active = YES;

    UIImageSymbolConfiguration *iconConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:17
                                                       weight:UIImageSymbolWeightRegular];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:symbol withConfiguration:iconConfig]];
    icon.tintColor = text;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:icon];

    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    label.textColor = text;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:label];

    UIImageSymbolConfiguration *chevronConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:13
                                                       weight:UIImageSymbolWeightSemibold];
    UIImageView *chevron = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:@"chevron.right"
                              withConfiguration:chevronConfig]];
    chevron.tintColor = secondary;
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [icon.widthAnchor constraintEqualToConstant:26],
        [icon.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [label.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor
                                                         constant:-8],
        [chevron.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [chevron.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
    ]];

    [self.chevrons addObject:chevron];
    [self.headers addObject:header];
    return header;
}

- (void)addBodyRow:(UIView *)row to:(UIStackView *)rows group:(NSInteger)group {
    [self prepareAccordion];
    [self.bodyRows addObject:@{@"view": row, @"stack": rows, @"group": @(group)}];
}

- (void)applyVisibilityAnimated:(BOOL)animated {
    [self accordionWillApplyVisibility];
    // Rows are removed, not hidden: a hidden arranged subview that is
    // hidden twice can leave its stack with no height, and removal makes
    // the closed state exact.
    for (UIStackView *rows in self.groupStacks)
        while (rows.arrangedSubviews.count > 1) {
            UIView *row = rows.arrangedSubviews.lastObject;
            [rows removeArrangedSubview:row];
            [row removeFromSuperview];
        }
    for (NSDictionary *entry in self.bodyRows) {
        if ([entry[@"group"] integerValue] != self.openGroup) continue;
        if (![self accordionShowsEntry:entry]) continue;
        UIView *row = entry[@"view"];
        UIStackView *rows = entry[@"stack"];
        row.alpha = 1;
        [rows addArrangedSubview:row];
    }
    [self accordionDidApplyVisibility];
    [self.chevrons enumerateObjectsUsingBlock:^(UIImageView *chevron, NSUInteger index, BOOL *stop) {
        BOOL open = (NSInteger)index == self.openGroup;
        chevron.transform = open ? CGAffineTransformMakeRotation(M_PI_2)
                                 : CGAffineTransformIdentity;
    }];
    [self.headers enumerateObjectsUsingBlock:^(UIControl *header, NSUInteger index, BOOL *stop) {
        header.accessibilityValue = (NSInteger)index == self.openGroup ? @"已展开" : @"已收起";
    }];
    if (animated) {
        [UIView animateWithDuration:.32 delay:0 usingSpringWithDamping:.9
            initialSpringVelocity:0
            options:UIViewAnimationOptionBeginFromCurrentState |
                    UIViewAnimationOptionAllowUserInteraction
            animations:^{ [self.view layoutIfNeeded]; } completion:nil];
    } else {
        [self.view layoutIfNeeded];
    }
}

- (void)headerTapped:(UIControl *)header {
    NSInteger group = header.tag;
    BOOL opening = self.openGroup != group;
    self.openGroup = opening ? group : -1;
    [self applyVisibilityAnimated:YES];
    [self accordionDidChangeOpenGroup:group opening:opening];
}

// MARK: Subclass hooks

- (void)accordionWillApplyVisibility {}
- (void)accordionDidApplyVisibility {}
- (BOOL)accordionShowsEntry:(NSDictionary *)entry { return YES; }
- (void)accordionDidChangeOpenGroup:(NSInteger)group opening:(BOOL)opening {}

@end
