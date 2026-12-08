#import "NRMAlertController.h"

NS_ASSUME_NONNULL_BEGIN

static const CGFloat NRMAlertRadius = 22.0;    // NRMCardRadius
static const CGFloat NRMAlertPad = 20.0;       // NRMSpaceL
static const CGFloat NRMAlertMaxWidth = 320.0;
static const CGFloat NRMAlertMargin = 24.0;
static const CGFloat NRMAlertGap = 10.0;
static const CGFloat NRMAlertTextGap = 6.0;
static const CGFloat NRMAlertWell = 44.0;

static BOOL NRMAlertIsDark(UITraitCollection *traits) { return traits.userInterfaceStyle == UIUserInterfaceStyleDark; }
static BOOL NRMAlertIsHighContrast(UITraitCollection *traits) { return traits.accessibilityContrast == UIAccessibilityContrastHigh; }

static UIColor *NRMAlertDynamic(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return NRMAlertIsDark(traits) ? dark : light;
    }];
}

static CGFloat NRMAlertHairline(void) {
    return MAX(0.5, MIN(1.0, 2.0 / MAX(UIScreen.mainScreen.scale, 1.0)));
}

static UIFont *NRMAlertFont(UIFontTextStyle style, CGFloat size, UIFontWeight weight) {
    return [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
}

static CGFloat NRMAlertLinear(CGFloat c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
static CGFloat NRMAlertLuminance(CGFloat r, CGFloat g, CGFloat b) {
    return 0.2126 * NRMAlertLinear(r) + 0.7152 * NRMAlertLinear(g) + 0.0722 * NRMAlertLinear(b);
}

/// 着色胶囊上的文字色：深色往白提亮（≥4.8），浅色往黑压暗（≥4.6）
static UIColor *NRMAlertInk(UIColor *tint) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
        CGFloat r, g, b, a;
        if (![resolved getRed:&r green:&g blue:&b alpha:&a]) return resolved;
        r = MIN(MAX(r, 0.0), 1.0); g = MIN(MAX(g, 0.0), 1.0); b = MIN(MAX(b, 0.0), 1.0);
        BOOL dark = NRMAlertIsDark(traits);
        CGFloat fill = dark ? 0.26 : 0.18;
        CGFloat sr = dark ? 31.0 / 255.0 : 236.0 / 255.0;
        CGFloat sg = dark ? 31.0 / 255.0 : 236.0 / 255.0;
        CGFloat sb = dark ? 41.0 / 255.0 : 241.0 / 255.0;
        CGFloat surface = NRMAlertLuminance(sr + (r - sr) * fill, sg + (g - sg) * fill, sb + (b - sb) * fill);
        CGFloat target = dark ? 4.8 : 4.6;
        for (NSInteger step = 0; step <= 50; step++) {
            CGFloat f = step * 0.02;
            CGFloat x = dark ? r + (1.0 - r) * f : r * (1.0 - f);
            CGFloat y = dark ? g + (1.0 - g) * f : g * (1.0 - f);
            CGFloat z = dark ? b + (1.0 - b) * f : b * (1.0 - f);
            CGFloat l = NRMAlertLuminance(x, y, z);
            if ((MAX(l, surface) + 0.05) / (MIN(l, surface) + 0.05) >= target)
                return [UIColor colorWithRed:x green:y blue:z alpha:1.0];
        }
        return dark ? UIColor.whiteColor : UIColor.blackColor;
    }];
}

#pragma mark - Action

@interface NRMAlertAction : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NRMAlertActionStyle style;
@property (nonatomic, copy, nullable) void (^handler)(void);
@end
@implementation NRMAlertAction
@end

#pragma mark - Button

@interface NRMAlertButton : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) NRMAlertAction *action;
@property (nonatomic, assign) BOOL prominent;
- (instancetype)initWithAction:(NRMAlertAction *)action prominent:(BOOL)prominent;
- (CGFloat)naturalWidth;
@end

@implementation NRMAlertButton

- (instancetype)initWithAction:(NRMAlertAction *)action prominent:(BOOL)prominent {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _action = action;
        _prominent = prominent;
        _titleLabel = [UILabel new];
        _titleLabel.text = action.title;
        _titleLabel.font = NRMAlertFont(UIFontTextStyleBody, 16, UIFontWeightSemibold);
        _titleLabel.adjustsFontForContentSizeCategory = YES;
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.8;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = action.title;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        [self addTarget:self action:@selector(tapFeedback) forControlEvents:UIControlEventTouchUpInside];
        [self applyColors];
    }
    return self;
}

- (nullable UIColor *)nrmTint {
    if (self.action.style == NRMAlertActionStyleDestructive) return UIColor.systemRedColor;
    if (self.action.style == NRMAlertActionStyleDefault || self.prominent) return UIColor.systemIndigoColor;
    return nil;
}

- (void)applyColors {
    UITraitCollection *traits = self.traitCollection;
    BOOL dark = NRMAlertIsDark(traits);
    BOOL high = NRMAlertIsHighContrast(traits);
    UIColor *tint = [self nrmTint];
    self.layer.borderWidth = high ? 1.0 : NRMAlertHairline();
    if (tint) {
        UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
        self.backgroundColor = [resolved colorWithAlphaComponent:dark ? 0.26 : 0.18];
        self.layer.borderColor = [resolved colorWithAlphaComponent:high ? 0.80 : 0.50].CGColor;
        self.titleLabel.textColor = NRMAlertInk(tint);
    } else {
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:dark ? 0.08 : 0.50];
        UIColor *edge = dark ? [UIColor colorWithWhite:1.0 alpha:high ? 0.32 : 0.16]
                             : [UIColor colorWithWhite:0.0 alpha:high ? 0.22 : 0.07];
        self.layer.borderColor = edge.CGColor;
        self.titleLabel.textColor = UIColor.labelColor;
    }
}

- (CGFloat)naturalWidth {
    CGFloat text = [self.titleLabel.text sizeWithAttributes:@{ NSFontAttributeName: self.titleLabel.font }].width;
    return ceil(text) + 24.0 * 2;
}

- (void)tapFeedback {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)setHighlighted:(BOOL)highlighted {
    BOOL changed = highlighted != self.highlighted;
    [super setHighlighted:highlighted];
    if (!changed) return;
    [UIView animateWithDuration:highlighted ? 0.12 : 0.28 delay:0
         usingSpringWithDamping:highlighted ? 1.0 : 0.6 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.85 : 1.0;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    self.layer.cornerRadius = bounds.size.height / 2.0;
    self.titleLabel.frame = CGRectInset(bounds, MIN(12.0, bounds.size.width / 4.0), 0);
}

- (void)traitCollectionDidChange:(nullable UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self applyColors];
}

@end

#pragma mark - Controller

@interface NRMAlertController ()
@property (nonatomic, strong) NSMutableArray<NRMAlertAction *> *actions;
@property (nonatomic, strong) NSMutableArray<NRMAlertButton *> *buttons;
@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *cardContainer;
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong, nullable) UIView *iconWell;
@property (nonatomic, strong, nullable) UIImageView *iconView;
@property (nonatomic, strong) UIScrollView *textScroll;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, assign) BOOL didAnimateIn;
@property (nonatomic, assign) BOOL finishing;
@end

@implementation NRMAlertController

+ (instancetype)alertWithTitle:(nullable NSString *)title message:(nullable NSString *)message {
    NRMAlertController *alert = [self new];
    alert.alertTitle = title;
    alert.message = message;
    return alert;
}

- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        _actions = [NSMutableArray array];
        _buttons = [NSMutableArray array];
        _dismissesOnBackgroundTap = YES;
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
    }
    return self;
}

- (void)addActionWithTitle:(NSString *)title style:(NRMAlertActionStyle)style handler:(nullable void (^)(void))handler {
    NRMAlertAction *action = [NRMAlertAction new];
    action.title = title ?: @"";
    action.style = style;
    action.handler = handler;
    [self.actions addObject:action];
}

- (void)presentFromViewController:(UIViewController *)presenter {
    UIViewController *host = presenter;
    while (host.presentedViewController && !host.presentedViewController.isBeingDismissed) {
        host = host.presentedViewController;
    }
    [host presentViewController:self animated:NO completion:nil];
}

- (nullable NRMAlertAction *)cancelAction {
    for (NRMAlertAction *action in self.actions) if (action.style == NRMAlertActionStyleCancel) return action;
    return nil;
}

- (BOOL)hasDestructiveAction {
    for (NRMAlertAction *action in self.actions) if (action.style == NRMAlertActionStyleDestructive) return YES;
    return NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.view.accessibilityViewIsModal = YES;

    self.dimView = [UIView new];
    self.dimView.backgroundColor = NRMAlertDynamic([UIColor colorWithWhite:0.0 alpha:0.20],
                                                   [UIColor colorWithWhite:0.0 alpha:0.48]);
    self.dimView.alpha = 0.0;
    self.dimView.isAccessibilityElement = NO;
    [self.dimView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backgroundTapped)]];
    [self.view addSubview:self.dimView];

    self.cardContainer = [UIView new];
    self.cardContainer.alpha = 0.0;
    self.cardContainer.layer.shadowColor = UIColor.blackColor.CGColor;
    self.cardContainer.layer.shadowOffset = CGSizeMake(0, 12);
    self.cardContainer.layer.shadowRadius = 30.0;
    [self.view addSubview:self.cardContainer];

    self.glassView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
    self.glassView.layer.cornerRadius = NRMAlertRadius;
    self.glassView.layer.cornerCurve = kCACornerCurveContinuous;
    self.glassView.clipsToBounds = YES;
    self.glassView.contentView.backgroundColor = NRMAlertDynamic([UIColor colorWithWhite:1.0 alpha:0.35],
        [UIColor colorWithRed:30.0 / 255.0 green:30.0 / 255.0 blue:38.0 / 255.0 alpha:0.50]);
    [self.cardContainer addSubview:self.glassView];
    UIView *content = self.glassView.contentView;

    if (self.symbolName.length) {
        self.iconWell = [UIView new];
        self.iconWell.layer.cornerRadius = NRMAlertWell / 2.0;
        self.iconWell.isAccessibilityElement = NO;
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold];
        self.iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:self.symbolName withConfiguration:config]];
        self.iconView.contentMode = UIViewContentModeCenter;
        [self.iconWell addSubview:self.iconView];
        [content addSubview:self.iconWell];
    }

    self.textScroll = [UIScrollView new];
    self.textScroll.showsHorizontalScrollIndicator = NO;
    self.textScroll.alwaysBounceVertical = NO;
    self.textScroll.backgroundColor = UIColor.clearColor;
    [content addSubview:self.textScroll];

    self.titleLabel = [UILabel new];
    self.titleLabel.font = NRMAlertFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold);
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.text = self.alertTitle;
    self.titleLabel.accessibilityTraits = UIAccessibilityTraitHeader;

    self.messageLabel = [UILabel new];
    self.messageLabel.font = NRMAlertFont(UIFontTextStyleSubheadline, 15, UIFontWeightRegular);
    self.messageLabel.textColor = UIColor.secondaryLabelColor;
    self.messageLabel.text = self.message;

    for (UILabel *label in @[ self.titleLabel, self.messageLabel ]) {
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
        label.adjustsFontForContentSizeCategory = YES;
        label.backgroundColor = UIColor.clearColor;
        [self.textScroll addSubview:label];
    }

    BOOL lone = self.actions.count == 1;
    for (NRMAlertAction *action in self.actions) {
        NRMAlertButton *button = [[NRMAlertButton alloc] initWithAction:action prominent:lone];
        [button addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [content addSubview:button];
        [self.buttons addObject:button];
    }
    [self applyColors];
}

- (void)applyColors {
    UITraitCollection *traits = self.traitCollection;
    BOOL dark = NRMAlertIsDark(traits);
    BOOL high = NRMAlertIsHighContrast(traits);
    self.cardContainer.layer.shadowOpacity = dark ? 0.50 : 0.18;
    self.glassView.layer.borderWidth = high ? 1.0 : NRMAlertHairline();
    UIColor *rim = dark ? [UIColor colorWithWhite:1.0 alpha:high ? 0.30 : 0.16]
                        : [UIColor colorWithWhite:0.0 alpha:high ? 0.22 : 0.10];
    self.glassView.layer.borderColor = rim.CGColor;
    if (self.iconWell) {
        UIColor *tint = self.symbolTint ?: ([self hasDestructiveAction] ? UIColor.systemRedColor : UIColor.systemIndigoColor);
        UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
        self.iconWell.backgroundColor = [resolved colorWithAlphaComponent:dark ? 0.26 : 0.18];
        self.iconWell.layer.borderWidth = NRMAlertHairline();
        self.iconWell.layer.borderColor = [resolved colorWithAlphaComponent:0.50].CGColor;
        self.iconView.tintColor = NRMAlertInk(tint);
    }
}

- (void)traitCollectionDidChange:(nullable UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self applyColors];
    [self.view setNeedsLayout];
}

- (CGFloat)buttonHeight {
    UIFont *font = self.buttons.firstObject.titleLabel.font ?: NRMAlertFont(UIFontTextStyleBody, 16, UIFontWeightSemibold);
    return MAX(48.0, ceil(font.lineHeight) + 26.0);
}

- (BOOL)buttonsSideBySideInWidth:(CGFloat)inner {
    if (self.buttons.count != 2) return self.buttons.count == 1;
    if (UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory)) return NO;
    CGFloat half = floor((inner - NRMAlertGap) / 2.0);
    for (NRMAlertButton *button in self.buttons) if ([button naturalWidth] > half) return NO;
    return YES;
}

- (NSArray<NRMAlertButton *> *)orderedButtonsSideBySide:(BOOL)sideBySide {
    NSMutableArray *cancel = [NSMutableArray array], *others = [NSMutableArray array];
    for (NRMAlertButton *button in self.buttons) {
        [(button.action.style == NRMAlertActionStyleCancel ? cancel : others) addObject:button];
    }
    if (sideBySide) { [cancel addObjectsFromArray:others]; return cancel; }
    [others addObjectsFromArray:cancel];
    return others;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    self.dimView.frame = bounds;

    CGFloat areaW = bounds.size.width - safe.left - safe.right;
    CGFloat areaH = bounds.size.height - safe.top - safe.bottom;
    CGFloat width = floor(MIN(NRMAlertMaxWidth, areaW - NRMAlertMargin * 2));
    CGFloat inner = MAX(0.0, width - NRMAlertPad * 2);

    CGFloat titleH = self.titleLabel.text.length ? ceil([self.titleLabel sizeThatFits:CGSizeMake(inner, CGFLOAT_MAX)].height) : 0.0;
    CGFloat messageH = self.messageLabel.text.length ? ceil([self.messageLabel sizeThatFits:CGSizeMake(inner, CGFLOAT_MAX)].height) : 0.0;
    CGFloat gap = titleH > 0 && messageH > 0 ? NRMAlertTextGap : 0.0;
    CGFloat textH = titleH + gap + messageH;

    BOOL sideBySide = [self buttonsSideBySideInWidth:inner];
    NSUInteger count = self.buttons.count;
    CGFloat buttonH = [self buttonHeight];
    CGFloat buttonsH = count == 0 ? 0.0 : (sideBySide ? buttonH : count * buttonH + (count - 1) * NRMAlertGap);
    CGFloat iconBlock = self.iconWell ? NRMAlertWell + 12.0 : 0.0;

    CGFloat chrome = NRMAlertPad * 2 + iconBlock + (count ? NRMAlertPad : 0.0) + buttonsH;
    CGFloat scrollH = MAX(0.0, MIN(textH, areaH - NRMAlertMargin * 2 - chrome));
    CGFloat cardH = chrome + scrollH;

    self.cardContainer.bounds = CGRectMake(0, 0, width, cardH);
    self.cardContainer.center = CGPointMake(round(safe.left + areaW / 2.0), round(safe.top + areaH / 2.0));
    self.glassView.frame = self.cardContainer.bounds;
    self.cardContainer.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.cardContainer.bounds cornerRadius:NRMAlertRadius].CGPath;

    CGFloat y = NRMAlertPad;
    if (self.iconWell) {
        self.iconWell.frame = CGRectMake(floor((width - NRMAlertWell) / 2.0), y, NRMAlertWell, NRMAlertWell);
        self.iconView.frame = self.iconWell.bounds;
        y += iconBlock;
    }
    self.textScroll.frame = CGRectMake(NRMAlertPad, y, inner, scrollH);
    self.textScroll.contentSize = CGSizeMake(inner, textH);
    self.textScroll.scrollEnabled = textH > scrollH + 0.5;
    self.titleLabel.frame = CGRectMake(0, 0, inner, titleH);
    self.messageLabel.frame = CGRectMake(0, titleH + gap, inner, messageH);
    y += scrollH + NRMAlertPad;

    NSArray<NRMAlertButton *> *ordered = [self orderedButtonsSideBySide:sideBySide];
    if (sideBySide) {
        CGFloat w = floor((inner - NRMAlertGap * (count - 1)) / MAX((NSUInteger)1, count));
        CGFloat x = NRMAlertPad;
        for (NSUInteger i = 0; i < ordered.count; i++) {
            CGFloat bw = i + 1 == ordered.count ? NRMAlertPad + inner - x : w;
            ordered[i].bounds = CGRectMake(0, 0, bw, buttonH);
            ordered[i].center = CGPointMake(x + bw / 2.0, y + buttonH / 2.0);
            x += bw + NRMAlertGap;
        }
    } else {
        for (NRMAlertButton *button in ordered) {
            button.bounds = CGRectMake(0, 0, inner, buttonH);
            button.center = CGPointMake(NRMAlertPad + inner / 2.0, y + buttonH / 2.0);
            y += buttonH + NRMAlertGap;
        }
    }
}

- (void)animateIn {
    if (self.didAnimateIn) return;
    self.didAnimateIn = YES;
    [self.view layoutIfNeeded];
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    self.cardContainer.transform = reduceMotion ? CGAffineTransformIdentity : CGAffineTransformMakeScale(1.08, 1.08);
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ self.dimView.alpha = 1.0; } completion:nil];
    [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ self.cardContainer.alpha = 1.0; } completion:nil];
    if (!reduceMotion) {
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0
                            options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.cardContainer.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
    if ([self hasDestructiveAction]) {
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self animateIn];
    [self becomeFirstResponder];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,
        self.titleLabel.text.length ? self.titleLabel : self.messageLabel);
    if (self.textScroll.scrollEnabled) [self.textScroll flashScrollIndicators];
}

- (void)buttonTapped:(NRMAlertButton *)sender {
    [self finishWithAction:sender.action];
}

- (void)backgroundTapped {
    NRMAlertAction *cancel = [self cancelAction];
    if (self.dismissesOnBackgroundTap && cancel) { [self finishWithAction:cancel]; return; }
    if (UIAccessibilityIsReduceMotionEnabled() || self.finishing) return;
    [UIView animateWithDuration:0.10 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.cardContainer.transform = CGAffineTransformMakeScale(1.02, 1.02);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.cardContainer.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
}

- (void)finishWithAction:(nullable NRMAlertAction *)action {
    if (self.finishing) return;
    self.finishing = YES;
    self.view.userInteractionEnabled = NO;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    void (^handler)(void) = action.handler;
    [UIView animateWithDuration:0.18 delay:0
                        options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.dimView.alpha = 0.0;
        self.cardContainer.alpha = 0.0;
        if (!reduceMotion) self.cardContainer.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(BOOL finished) {
        UIViewController *presenter = self.presentingViewController;
        if (!presenter) { if (handler) handler(); return; }
        [presenter dismissViewControllerAnimated:NO completion:^{ if (handler) handler(); }];
    }];
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (nullable NSArray<UIKeyCommand *> *)keyCommands {
    UIKeyCommand *escape = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(escapeKey)];
    UIKeyCommand *enter = [UIKeyCommand keyCommandWithInput:@"\r" modifierFlags:0 action:@selector(returnKey)];
    if (@available(iOS 15.0, *)) {
        escape.wantsPriorityOverSystemBehavior = YES;
        enter.wantsPriorityOverSystemBehavior = YES;
    }
    return @[ escape, enter ];
}

- (void)escapeKey {
    NRMAlertAction *cancel = [self cancelAction];
    if (cancel) [self finishWithAction:cancel];
}

- (void)returnKey {
    for (NRMAlertAction *action in self.actions) {
        if (action.style == NRMAlertActionStyleDefault) { [self finishWithAction:action]; return; }
    }
    if (self.actions.count == 1 && self.actions.firstObject.style == NRMAlertActionStyleCancel) {
        [self finishWithAction:self.actions.firstObject];
    }
}

- (BOOL)accessibilityPerformEscape {
    NRMAlertAction *cancel = [self cancelAction];
    if (!cancel) return NO;
    [self finishWithAction:cancel];
    return YES;
}

@end

NS_ASSUME_NONNULL_END
