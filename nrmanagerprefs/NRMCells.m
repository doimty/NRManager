#import "NRMCells.h"

@interface PSTableCell (NRMCellEnabled)
- (void)setCellEnabled:(BOOL)enabled;
@end

#import <QuartzCore/QuartzCore.h>
#import <sys/utsname.h>

#import "../Shared/NRMCore.h"
#import "../Shared/NRMServing.h"

#ifndef NRM_VERSION
#define NRM_VERSION "2.0.9"
#endif

// Spacing scale: 8 / 12 / 16 / 20. Radii: card 22, inner element 12, capsules
// are half their height.
static const CGFloat NRMSpaceS = 8.0;
static const CGFloat NRMSpaceM = 12.0;
static const CGFloat NRMPad = 16.0;
static const CGFloat NRMSpaceL = 20.0;
static const CGFloat NRMCardRadius = 22.0;
static const CGFloat NRMInnerRadius = 12.0;
static const CGFloat NRMCardInsetX = 2.0;  // room for the soft shadow inside the row
static const CGFloat NRMCardInsetY = 5.0;
static const CGFloat NRMTileSpacing = 8.0;
static const CGFloat NRMTileMinWidth = 64.0;

#pragma mark - Fonts (cached per content size category)

static UIFont *NRMFont(UIFontTextStyle style, CGFloat size, UIFontWeight weight) {
    static NSMutableDictionary<NSString *, UIFont *> *cache;
    static NSString *cachedCategory;
    NSString *category = UIApplication.sharedApplication.preferredContentSizeCategory ?: UIContentSizeCategoryLarge;
    if (!cache) cache = [NSMutableDictionary dictionary];
    if (!cachedCategory || ![cachedCategory isEqualToString:category]) {
        [cache removeAllObjects];
        cachedCategory = [category copy];
    }
    NSString *key = [NSString stringWithFormat:@"%@|%.1f|%.3f", style, size, (double)weight];
    UIFont *font = cache[key];
    if (!font) {
        UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:category];
        UIFont *base = [UIFont systemFontOfSize:size weight:weight];
        font = [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:base compatibleWithTraitCollection:traits];
        cache[key] = font;
    }
    return font;
}

static UIFont *NRMHeroFont(void) { return NRMFont(UIFontTextStyleTitle1, 24, UIFontWeightBold); }
static UIFont *NRMTitleFont(void) { return NRMFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold); }
static UIFont *NRMBodyFont(void) { return NRMFont(UIFontTextStyleSubheadline, 15, UIFontWeightMedium); }
static UIFont *NRMButtonFont(void) { return NRMFont(UIFontTextStyleBody, 16, UIFontWeightSemibold); }
static UIFont *NRMFootnoteFont(void) { return NRMFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular); }
static UIFont *NRMChipFont(void) { return NRMFont(UIFontTextStyleCaption1, 12, UIFontWeightSemibold); }
static UIFont *NRMTileFont(void) { return NRMFont(UIFontTextStyleSubheadline, 15, UIFontWeightSemibold); }
static UIFont *NRMTileOnFont(void) { return NRMFont(UIFontTextStyleSubheadline, 15, UIFontWeightBold); }
static UIFont *NRMHintFont(void) { return NRMFont(UIFontTextStyleCaption2, 10, UIFontWeightRegular); }

static CGFloat NRMLine(UIFont *font) {
    return ceil(font.lineHeight);
}

static CGFloat NRMTextHeight(NSString *text, UIFont *font, CGFloat width) {
    if (text.length == 0 || width <= 0) return 0;
    CGRect rect = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:@{ NSFontAttributeName: font } context:nil];
    return ceil(rect.size.height);
}

static CGFloat NRMTextWidth(NSString *text, UIFont *font) {
    if (text.length == 0) return 0;
    return ceil([text sizeWithAttributes:@{ NSFontAttributeName: font }].width);
}

#pragma mark - Colors

static UIColor *NRMDynamic(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

static UIColor *NRMAccent(void) {
    return UIColor.systemIndigoColor;
}

// Dark-mode legibility (2.0.9): text and glyphs drawn on tinted or glass
// surfaces are lifted toward white until they reach >= 4.8:1 on the worst
// surface. Light mode returns the original colours unchanged.
static CGFloat NRMLinear(CGFloat c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
static CGFloat NRMLuminance(CGFloat r, CGFloat g, CGFloat b) {
    return 0.2126 * NRMLinear(r) + 0.7152 * NRMLinear(g) + 0.0722 * NRMLinear(b);
}
/// 深色：往白色提亮，直到在"26% 自身色 + #1F1F29 卡片"上 ≥ 4.8:1
static UIColor *NRMLiftForDark(UIColor *resolved) {
    CGFloat r, g, b, a;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) return resolved;
    r = MIN(MAX(r, 0.0), 1.0); g = MIN(MAX(g, 0.0), 1.0); b = MIN(MAX(b, 0.0), 1.0);
    const CGFloat cr = 31.0 / 255.0, cg = 31.0 / 255.0, cb = 41.0 / 255.0;
    CGFloat surface = NRMLuminance(cr + (r - cr) * 0.26, cg + (g - cg) * 0.26, cb + (b - cb) * 0.26);
    for (NSInteger step = 0; step <= 50; step++) {
        CGFloat f = step * 0.02;
        CGFloat x = r + (1.0 - r) * f, y = g + (1.0 - g) * f, z = b + (1.0 - b) * f;
        CGFloat l = NRMLuminance(x, y, z);
        if ((MAX(l, surface) + 0.05) / (MIN(l, surface) + 0.05) >= 4.8)
            return [UIColor colorWithRed:x green:y blue:z alpha:1.0];
    }
    return UIColor.whiteColor;
}
static UIColor *NRMInk(UIColor *tint) {
    if (!tint) return nil;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? NRMLiftForDark(resolved) : resolved;
    }];
}
static UIColor *NRMTertiaryText(void) {
    static UIColor *color;
    if (!color) color = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        if (traits.userInterfaceStyle != UIUserInterfaceStyleDark)
            return [UIColor.tertiaryLabelColor resolvedColorWithTraitCollection:traits];
        CGFloat alpha = traits.accessibilityContrast == UIAccessibilityContrastHigh ? 0.62 : 0.50;
        return [UIColor colorWithRed:235.0/255.0 green:235.0/255.0 blue:245.0/255.0 alpha:alpha];
    }];
    return color;
}
static UIColor *NRMCardFill(void) {
    static UIColor *color;
    if (!color) color = NRMDynamic(UIColor.clearColor,
        [UIColor colorWithRed:30.0/255.0 green:30.0/255.0 blue:38.0/255.0 alpha:0.50]);
    return color;
}

/// Fill of an unselected glass element (tile, capsule, track).
static UIColor *NRMGlassFill(void) {
    static UIColor *color;
    if (!color) color = NRMDynamic([UIColor colorWithWhite:1.0 alpha:0.50], [UIColor colorWithWhite:1.0 alpha:0.08]);
    return color;
}

/// Hairline edge of an unselected glass element.
static UIColor *NRMGlassEdge(void) {
    static UIColor *color;
    if (!color) color = NRMDynamic([UIColor colorWithWhite:0.0 alpha:0.07], [UIColor colorWithWhite:1.0 alpha:0.16]);
    return color;
}

/// Hairline edge of a card: a faint specular rim.
static UIColor *NRMCardEdge(void) {
    static UIColor *color;
    if (!color) color = NRMDynamic([UIColor colorWithWhite:1.0 alpha:0.55], [UIColor colorWithWhite:1.0 alpha:0.12]);
    return color;
}

// Card edge on the plain glass card. In light mode the card casts no shadow
// (a light shadow shows through the translucent glass as a grey band), so the
// edge is a faint dark hairline instead of a white one.
static UIColor *NRMCardOutline(void) {
    static UIColor *color;
    if (!color) color = NRMDynamic([UIColor colorWithWhite:0.0 alpha:0.10], [UIColor colorWithWhite:1.0 alpha:0.16]);
    return color;
}

static CGFloat NRMHairline(void) {
    static CGFloat width;
    if (width == 0) width = MAX(0.5, MIN(1.0, 2.0 / MAX(UIScreen.mainScreen.scale, 1.0)));
    return width;
}

static BOOL NRMIsDark(UITraitCollection *traits) {
    return traits.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// A macro, not a function: the resolved UIColor must outlive the CGColor read
// from it, so it stays a temporary of the caller's full expression.
#define NRMCG(color, traits) ([(color) resolvedColorWithTraitCollection:(traits)].CGColor)

/// Tinted glass: the tint at low alpha over the blur, with a tinted hairline.
static void NRMStyleTinted(UIView *view, UIColor *tint, UITraitCollection *traits) {
    CGFloat fill = NRMIsDark(traits) ? 0.26 : 0.18;
    view.backgroundColor = [[tint resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:fill];
    view.layer.borderWidth = NRMHairline();
    view.layer.borderColor = [[tint resolvedColorWithTraitCollection:traits] colorWithAlphaComponent:0.50].CGColor;
}

static void NRMStyleGlass(UIView *view, UITraitCollection *traits) {
    view.backgroundColor = NRMGlassFill();
    view.layer.borderWidth = NRMHairline();
    view.layer.borderColor = NRMCG(NRMGlassEdge(), traits);
}

#pragma mark - Geometry helpers (frames only; safe with transforms)

static void NRMPlace(UIView *view, CGRect frame) {
    CGRect bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (!CGSizeEqualToSize(view.bounds.size, bounds.size)) view.bounds = bounds;
    if (!CGPointEqualToPoint(view.center, center)) view.center = center;
}

static UILabel *NRMLabel(UIFont *font, UIColor *color, NSInteger lines) {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.numberOfLines = lines;
    label.adjustsFontForContentSizeCategory = NO; // fonts are re-read on every reload
    label.backgroundColor = UIColor.clearColor;
    label.userInteractionEnabled = NO;
    return label;
}

static NSString *NRMSIMName(NRMSIM *sim) {
    NSString *slot = [NSString stringWithFormat:NRMLocalized(@"SIM %ld"), (long)sim.slot];
    return sim.carrierName.length ? [NSString stringWithFormat:@"%@ · %@", slot, sim.carrierName] : slot;
}

static UIImage *NRMSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:size weight:weight];
    return [UIImage systemImageNamed:name withConfiguration:config];
}

static CGFloat NRMCapsuleHeight(void) {
    return MAX(26.0, NRMLine(NRMChipFont()) + 10.0);
}

static CGFloat NRMChipHeight(void) {
    return NRMLine(NRMChipFont()) + 6.0;
}

#pragma mark - Backdrop

@interface NRMBackdropView ()
@property (nonatomic, strong) CAGradientLayer *base;
@property (nonatomic, strong) CAGradientLayer *glowA;
@property (nonatomic, strong) CAGradientLayer *glowB;
@end

@implementation NRMBackdropView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        _base = [CAGradientLayer layer];
        _base.startPoint = CGPointMake(0.0, 0.0);
        _base.endPoint = CGPointMake(1.0, 1.0);
        _glowA = [CAGradientLayer layer];
        _glowB = [CAGradientLayer layer];
        for (CAGradientLayer *glow in @[ _glowA, _glowB ]) {
            glow.type = kCAGradientLayerRadial;
            glow.startPoint = CGPointMake(0.5, 0.5);
            glow.endPoint = CGPointMake(1.0, 1.0);
        }
        [self.layer addSublayer:_base];
        [self.layer addSublayer:_glowA];
        [self.layer addSublayer:_glowB];
        [self applyColors];
    }
    return self;
}

- (void)applyColors {
    BOOL dark = NRMIsDark(self.traitCollection);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (dark) {
        self.base.colors = @[ (id)[UIColor colorWithRed:0.07 green:0.07 blue:0.10 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.05 green:0.05 blue:0.08 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.03 green:0.05 blue:0.06 alpha:1].CGColor ];
    } else {
        self.base.colors = @[ (id)[UIColor colorWithRed:0.93 green:0.94 blue:0.99 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.96 green:0.95 blue:0.98 alpha:1].CGColor,
                              (id)[UIColor colorWithRed:0.94 green:0.97 blue:0.97 alpha:1].CGColor ];
    }
    UIColor *indigo = [UIColor.systemIndigoColor resolvedColorWithTraitCollection:self.traitCollection];
    UIColor *teal = [UIColor.systemTealColor resolvedColorWithTraitCollection:self.traitCollection];
    self.glowA.colors = @[ (id)[indigo colorWithAlphaComponent:dark ? 0.12 : 0.16].CGColor,
                           (id)[indigo colorWithAlphaComponent:0.0].CGColor ];
    self.glowB.colors = @[ (id)[teal colorWithAlphaComponent:dark ? 0.06 : 0.12].CGColor,
                           (id)[teal colorWithAlphaComponent:0.0].CGColor ];
    [CATransaction commit];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self applyColors];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self applyColors];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGFloat w = bounds.size.width;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.base.frame = bounds;
    CGFloat a = w * 1.4;
    self.glowA.frame = CGRectMake(w * 0.85 - a / 2.0, bounds.size.height * 0.08 - a / 2.0, a, a);
    CGFloat b = w * 1.2;
    self.glowB.frame = CGRectMake(w * 0.05 - b / 2.0, bounds.size.height * 0.62 - b / 2.0, b, b);
    [CATransaction commit];
}

@end

#pragma mark - Pressable control (scale 0.97 + light haptic)

@interface NRMPressable : UIControl
@property (nonatomic, assign) CGFloat restingAlpha;
@end

@implementation NRMPressable

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _restingAlpha = 1.0;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        [self addTarget:self action:@selector(nrmTapFeedback) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)nrmTapFeedback {
    UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [generator impactOccurred];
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
        self.alpha = highlighted ? self.restingAlpha * 0.85 : self.restingAlpha;
    } completion:nil];
}

- (void)setRestingAlpha:(CGFloat)restingAlpha {
    _restingAlpha = restingAlpha;
    if (!self.highlighted && self.alpha != restingAlpha) self.alpha = restingAlpha;
}

@end

/// Glass capsule button with a centered title and an optional spinner.
@interface NRMGlassButton : NRMPressable
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
- (void)setTitle:(NSString *)title font:(UIFont *)font tint:(UIColor *)tint
        prominent:(BOOL)prominent enabled:(BOOL)enabled height:(CGFloat)height traits:(UITraitCollection *)traits;
@end

@implementation NRMGlassButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _titleLabel = NRMLabel(NRMButtonFont(), UIColor.labelColor, 1);
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.7;
        [self addSubview:_titleLabel];
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;
        [self addSubview:_spinner];
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    return self;
}

- (void)setTitle:(NSString *)title font:(UIFont *)font tint:(UIColor *)tint
        prominent:(BOOL)prominent enabled:(BOOL)enabled height:(CGFloat)height traits:(UITraitCollection *)traits {
    self.titleLabel.font = font;
    self.titleLabel.text = title;
    self.accessibilityLabel = title;
    self.layer.cornerRadius = height / 2.0;
    if (enabled && tint) {
        if (prominent) {
            NRMStyleTinted(self, tint, traits);
        } else {
            UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
            self.backgroundColor = [resolved colorWithAlphaComponent:NRMIsDark(traits) ? 0.14 : 0.09];
            self.layer.borderWidth = NRMHairline();
            self.layer.borderColor = [resolved colorWithAlphaComponent:0.30].CGColor;
        }
        self.titleLabel.textColor = NRMInk(tint);
    } else {
        NRMStyleGlass(self, traits);
        self.titleLabel.textColor = enabled ? NRMInk(NRMAccent()) : NRMTertiaryText();
    }
    self.spinner.color = tint ? NRMInk(tint) : UIColor.secondaryLabelColor;
    self.enabled = enabled;
    self.accessibilityTraits = enabled ? UIAccessibilityTraitButton : (UIAccessibilityTraitButton | UIAccessibilityTraitNotEnabled);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    NRMPlace(self.titleLabel, CGRectInset(bounds, MIN(NRMSpaceM, bounds.size.width / 4.0), 0));
    self.spinner.center = CGPointMake(bounds.size.width - bounds.size.height / 2.0 - 4.0, bounds.size.height / 2.0);
}

@end

#pragma mark - Chip and status dot

/// A small tinted glass capsule with a short label.
@interface NRMChip : UIView
@property (nonatomic, strong) UILabel *label;
- (void)setText:(NSString *)text color:(UIColor *)color traits:(UITraitCollection *)traits;
+ (CGSize)sizeForText:(NSString *)text;
@end

@implementation NRMChip
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _label = NRMLabel(NRMChipFont(), UIColor.labelColor, 1);
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.userInteractionEnabled = NO;
    }
    return self;
}
- (void)setText:(NSString *)text color:(UIColor *)color traits:(UITraitCollection *)traits {
    self.label.font = NRMChipFont();
    self.label.text = text;
    self.label.textColor = NRMInk(color);
    UIColor *resolved = [color resolvedColorWithTraitCollection:traits];
    self.backgroundColor = [resolved colorWithAlphaComponent:NRMIsDark(traits) ? 0.18 : 0.12];
    self.layer.borderWidth = NRMHairline();
    self.layer.borderColor = [resolved colorWithAlphaComponent:0.30].CGColor;
    self.layer.cornerRadius = NRMChipHeight() / 2.0;
}
+ (CGSize)sizeForText:(NSString *)text {
    return CGSizeMake(NRMTextWidth(text, NRMChipFont()) + 16.0, NRMChipHeight());
}
- (void)layoutSubviews {
    [super layoutSubviews];
    NRMPlace(self.label, CGRectInset(self.bounds, 6.0, 0));
}
@end

/// An 8 pt dot with a soft glow of its own color.
@interface NRMGlowDot : UIView
- (void)setGlowColor:(UIColor *)color traits:(UITraitCollection *)traits;
@end

@implementation NRMGlowDot
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.layer.cornerRadius = 4.0;
        self.layer.shadowOffset = CGSizeZero;
        self.layer.shadowRadius = 4.0;
        self.layer.shadowOpacity = 0.9;
        self.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 8, 8)].CGPath;
    }
    return self;
}
- (void)setGlowColor:(UIColor *)color traits:(UITraitCollection *)traits {
    self.backgroundColor = color;
    self.layer.shadowColor = NRMCG(color, traits);
}
@end

#pragma mark - Base card cell

@interface NRMCardCell ()
@property (nonatomic, assign) BOOL nrmInLayout;
@property (nonatomic, assign) BOOL nrmClearedConfiguration;
@property (nonatomic, strong) UIView *shadowView;
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong) UIView *tintView;
@property (nonatomic, assign) CGSize shadowSize;
@end

@implementation NRMCardCell

/// Height of the card itself for a given card width; 0 hides the row.
+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    return 44.0;
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    CGFloat card = [self cardHeightForKind:kind cardWidth:width - NRMCardInsetX * 2 model:model];
    return card > 0 ? card + NRMCardInsetY * 2 : 0.0;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _shadowView = [UIView new];
        _shadowView.backgroundColor = UIColor.clearColor;
        _shadowView.layer.shadowColor = UIColor.blackColor.CGColor;
        _shadowView.layer.shadowOffset = CGSizeMake(0, 2);
        _shadowView.layer.shadowRadius = 6.0;
        _glassView = [[UIVisualEffectView alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
        _glassView.layer.cornerRadius = NRMCardRadius;
        _glassView.layer.cornerCurve = kCACornerCurveContinuous;
        _glassView.clipsToBounds = YES;
        _glassView.contentView.backgroundColor = NRMCardFill();
        _tintView = [UIView new];
        _tintView.userInteractionEnabled = NO;
        _card = [UIView new];
        _card.backgroundColor = UIColor.clearColor;
        _card.clipsToBounds = YES;
        [_glassView.contentView addSubview:_tintView];
        [_glassView.contentView addSubview:_card];
        [_shadowView addSubview:_glassView];
        [self.contentView addSubview:_shadowView];
        _kind = [specifier propertyForKey:@"id"] ?: @"";
        _model = specifier.target;
        [self setupContent];
        [self clearSystemBackground];
        [self applyGlass];
    }
    return self;
}

- (BOOL)drawsCard {
    return YES;
}

/// Tint washed over the card (banner); nil for plain glass.
- (UIColor *)cardTint {
    return nil;
}

- (void)setupContent {
}

// Idempotent: every assignment is skipped when the value is already in place.
// Assigning backgroundConfiguration / backgroundView marks the cell for layout,
// so doing it unconditionally from layoutSubviews spun Settings' main thread
// in an endless layout pass (2.0.0 hang on open). Never call this from layout.
- (void)clearSystemBackground {
    if (![self.backgroundColor isEqual:UIColor.clearColor]) self.backgroundColor = UIColor.clearColor;
    if (![self.contentView.backgroundColor isEqual:UIColor.clearColor]) self.contentView.backgroundColor = UIColor.clearColor;
    if (self.backgroundView) self.backgroundView = nil;
    if (self.selectedBackgroundView) self.selectedBackgroundView = nil;
    if (@available(iOS 14.0, *)) {
        if (!self.nrmClearedConfiguration) {
            self.nrmClearedConfiguration = YES;
            self.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];
        }
    }
    if (!self.textLabel.hidden) self.textLabel.hidden = YES;
    if (!self.detailTextLabel.hidden) self.detailTextLabel.hidden = YES;
    if (!self.imageView.hidden) self.imageView.hidden = YES;
    if (self.accessoryType != UITableViewCellAccessoryNone) self.accessoryType = UITableViewCellAccessoryNone;
}

/// Trait-dependent card colors. Called from reload and trait changes only.
- (void)applyGlass {
    UITraitCollection *traits = self.traitCollection;
    BOOL dark = NRMIsDark(traits);
    BOOL hide = ![self drawsCard];
    if (self.shadowView.hidden != hide) self.shadowView.hidden = hide;
    // Light mode: no shadow. It bled through the translucent card as a grey band.
    self.shadowView.layer.shadowOpacity = dark ? 0.40 : 0.0;
    UIColor *tint = [self cardTint];
    self.glassView.layer.borderWidth = NRMHairline();
    if (tint) {
        UIColor *resolved = [tint resolvedColorWithTraitCollection:traits];
        self.glassView.layer.borderColor = [resolved colorWithAlphaComponent:0.45].CGColor;
        self.tintView.backgroundColor = [resolved colorWithAlphaComponent:dark ? 0.12 : 0.08];
    } else {
        self.glassView.layer.borderColor = NRMCG(NRMCardOutline(), traits);
        self.tintView.backgroundColor = UIColor.clearColor;
    }
}

// Preferences treats these rows as static text and may switch the cell's
// interaction off (setCellEnabled: / userInteractionEnabled), which swallowed
// every tap on the controls inside the card in 2.0.1. These rows always host
// live controls, so interaction stays on.
- (void)setUserInteractionEnabled:(BOOL)enabled {
    [super setUserInteractionEnabled:YES];
}

- (void)setCellEnabled:(BOOL)enabled {
    [super setCellEnabled:YES];
    if (!self.contentView.userInteractionEnabled) self.contentView.userInteractionEnabled = YES;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    if (!self.contentView.userInteractionEnabled) self.contentView.userInteractionEnabled = YES;
    self.kind = [specifier propertyForKey:@"id"] ?: self.kind;
    if (specifier.target) self.model = specifier.target;
    [self clearSystemBackground];
    [self reloadFromModel];
}

- (void)reloadFromModel {
    [self applyGlass];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.nrmInLayout) return;
    self.nrmInLayout = YES;
    CGRect bounds = self.contentView.bounds;
    CGRect cardFrame = CGRectMake(NRMCardInsetX, NRMCardInsetY,
        MAX(0.0, bounds.size.width - NRMCardInsetX * 2), MAX(0.0, bounds.size.height - NRMCardInsetY * 2));
    NRMPlace(self.shadowView, cardFrame);
    CGRect inner = CGRectMake(0, 0, cardFrame.size.width, cardFrame.size.height);
    NRMPlace(self.glassView, inner);
    NRMPlace(self.tintView, inner);
    NRMPlace(self.card, inner);
    if (!CGSizeEqualToSize(self.shadowSize, inner.size)) {
        self.shadowSize = inner.size;
        self.shadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:inner cornerRadius:NRMCardRadius].CGPath;
    }
    [self layoutCardContent:[self drawsCard] ? self.card.bounds : bounds];
    if (self.window && bounds.size.width > 0) {
        [self.model cellDidLayoutWithContentWidth:bounds.size.width];
    }
    self.nrmInLayout = NO;
}

- (void)layoutCardContent:(CGRect)bounds {
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self reloadFromModel];
}

@end

#pragma mark - Collapsible header (shared by the band grids and About)

/// Title row of a foldable card: tapping anywhere on it folds the card.
@interface NRMFoldHeader : UIControl
@property (nonatomic, strong) UIImageView *chevron;
- (void)setCollapsed:(BOOL)collapsed animated:(BOOL)animated;
@end

@implementation NRMFoldHeader
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _chevron = [[UIImageView alloc] initWithImage:NRMSymbol(@"chevron.down", 13, UIImageSymbolWeightSemibold)];
        _chevron.tintColor = NRMTertiaryText();
        _chevron.contentMode = UIViewContentModeCenter;
        _chevron.userInteractionEnabled = NO;
        [self addSubview:_chevron];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitHeader;
    }
    return self;
}
- (void)setCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    CGAffineTransform transform = collapsed ? CGAffineTransformMakeRotation((CGFloat)-M_PI_2) : CGAffineTransformIdentity;
    self.accessibilityValue = collapsed ? NRMLocalized(@"Collapsed") : NRMLocalized(@"Expanded");
    if (!animated) {
        self.chevron.transform = transform;
        return;
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.chevron.transform = transform;
    } completion:nil];
}
@end

#pragma mark - Header

@interface NRMHeaderCell ()
@property (nonatomic, strong) UIView *iconShadow;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) NRMChip *versionChip;
@end

@implementation NRMHeaderCell

static const CGFloat NRMIconSize = 56.0;

+ (CGFloat)textBlockHeight {
    return NRMLine(NRMHeroFont()) + 2 + NRMLine(NRMFootnoteFont()) + NRMSpaceS + NRMChipHeight();
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    return MAX(NRMIconSize, [self textBlockHeight]) + NRMSpaceL + NRMSpaceS;
}

- (BOOL)drawsCard {
    return NO;
}

- (void)setupContent {
    self.iconShadow = [UIView new];
    self.iconShadow.userInteractionEnabled = NO;
    self.iconShadow.layer.shadowColor = UIColor.systemIndigoColor.CGColor;
    self.iconShadow.layer.shadowOffset = CGSizeMake(0, 4);
    self.iconShadow.layer.shadowRadius = 10.0;
    self.iconShadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, NRMIconSize, NRMIconSize)
                                                                  cornerRadius:13.0].CGPath;
    self.iconView = [UIImageView new];
    self.iconView.image = [UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
    self.iconView.layer.cornerRadius = 13.0;
    self.iconView.layer.cornerCurve = kCACornerCurveContinuous;
    self.iconView.clipsToBounds = YES;
    [self.iconShadow addSubview:self.iconView];
    self.headingLabel = NRMLabel(NRMHeroFont(), UIColor.labelColor, 1);
    self.subtitleLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.versionChip = [NRMChip new];
    for (UIView *view in @[ self.iconShadow, self.headingLabel, self.subtitleLabel, self.versionChip ]) {
        [self.contentView addSubview:view];
    }
}

- (void)reloadFromModel {
    UITraitCollection *traits = self.traitCollection;
    self.headingLabel.font = NRMHeroFont();
    self.subtitleLabel.font = NRMFootnoteFont();
    self.headingLabel.text = @"NR Manager";
    self.subtitleLabel.text = NRMLocalized(@"5G & 4G band control, per SIM");
    [self.versionChip setText:[@"v" stringByAppendingString:@NRM_VERSION] color:NRMAccent() traits:traits];
    self.iconShadow.layer.shadowColor = NRMCG(NRMAccent(), traits);
    self.iconShadow.layer.shadowOpacity = NRMIsDark(traits) ? 0.35 : 0.22;
    self.iconView.layer.borderWidth = NRMHairline();
    self.iconView.layer.borderColor = NRMCG(NRMCardEdge(), traits);
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGRect content = self.contentView.bounds;
    CGFloat x0 = NRMCardInsetX + 2.0;
    NRMPlace(self.iconShadow, CGRectMake(x0, NRMSpaceM + (content.size.height - NRMSpaceM - NRMIconSize) / 2.0 - 2.0,
        NRMIconSize, NRMIconSize));
    NRMPlace(self.iconView, CGRectMake(0, 0, NRMIconSize, NRMIconSize));
    CGFloat x = x0 + NRMIconSize + NRMPad;
    CGFloat width = MAX(0.0, content.size.width - x - NRMCardInsetX);
    CGFloat titleHeight = NRMLine(self.headingLabel.font);
    CGFloat subtitleHeight = NRMLine(self.subtitleLabel.font);
    CGSize chip = [NRMChip sizeForText:self.versionChip.label.text ?: @"v"];
    CGFloat total = [NRMHeaderCell textBlockHeight];
    CGFloat y = NRMSpaceM + (content.size.height - NRMSpaceM - total) / 2.0 - 2.0;
    NRMPlace(self.headingLabel, CGRectMake(x, y, width, titleHeight));
    NRMPlace(self.subtitleLabel, CGRectMake(x, y + titleHeight + 2, width, subtitleHeight));
    NRMPlace(self.versionChip, CGRectMake(x, y + titleHeight + 2 + subtitleHeight + NRMSpaceS, chip.width, chip.height));
}

@end

#pragma mark - SIM selector

@interface NRMSIMSegment : NRMPressable
@property (nonatomic, strong) UILabel *slotLabel;
@property (nonatomic, strong) UILabel *carrierLabel;
@property (nonatomic, strong) NRMChip *dataChip;
@end

@implementation NRMSIMSegment
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _slotLabel = NRMLabel(NRMBodyFont(), UIColor.labelColor, 1);
        _carrierLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
        _dataChip = [NRMChip new];
        [self addSubview:_slotLabel];
        [self addSubview:_carrierLabel];
        [self addSubview:_dataChip];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width - NRMSpaceM * 2;
    CGFloat line1 = NRMLine(self.slotLabel.font);
    CGFloat line2 = NRMLine(self.carrierLabel.font);
    CGFloat y = floor((self.bounds.size.height - line1 - 2 - line2) / 2.0);
    CGSize chip = [NRMChip sizeForText:self.dataChip.label.text ?: @""];
    CGFloat slotWidth = MIN(NRMTextWidth(self.slotLabel.text, self.slotLabel.font),
        MAX(0.0, w - (self.dataChip.hidden ? 0 : chip.width + 6)));
    NRMPlace(self.slotLabel, CGRectMake(NRMSpaceM, y, slotWidth, line1));
    NRMPlace(self.dataChip, CGRectMake(NRMSpaceM + slotWidth + 6, y + floor((line1 - chip.height) / 2.0), chip.width, chip.height));
    NRMPlace(self.carrierLabel, CGRectMake(NRMSpaceM, y + line1 + 2, MAX(0.0, w), line2));
}
@end

@interface NRMSIMSelectorCell ()
@property (nonatomic, strong) UIView *track;
@property (nonatomic, strong) UIView *thumb;
@property (nonatomic, strong) NSMutableArray<NRMSIMSegment *> *segments;
@property (nonatomic, assign) NSInteger displayIndex;
@end

@implementation NRMSIMSelectorCell

+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    if (model.sims.count < 2) return 0.0;
    return NRMSpaceS * 2 + NRMLine(NRMBodyFont()) + 2 + NRMLine(NRMFootnoteFont()) + NRMSpaceM * 2;
}

- (void)setupContent {
    self.segments = [NSMutableArray array];
    self.thumb = [UIView new];
    self.thumb.userInteractionEnabled = NO;
    self.thumb.layer.cornerRadius = NRMInnerRadius + 2.0;
    self.thumb.layer.cornerCurve = kCACornerCurveContinuous;
    [self.card addSubview:self.thumb];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    UITraitCollection *traits = self.traitCollection;
    NSArray<NRMSIM *> *sims = model.sims;
    self.hidden = sims.count < 2;
    self.displayIndex = model.currentIndex;
    NRMStyleTinted(self.thumb, NRMAccent(), traits);
    while (self.segments.count < sims.count) {
        NRMSIMSegment *segment = [NRMSIMSegment new];
        [segment addTarget:self action:@selector(segmentTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.card addSubview:segment];
        [self.segments addObject:segment];
    }
    for (NSUInteger i = 0; i < self.segments.count; i++) {
        NRMSIMSegment *segment = self.segments[i];
        segment.hidden = i >= sims.count;
        if (segment.hidden) continue;
        NRMSIM *sim = sims[i];
        BOOL chosen = (NSInteger)i == model.currentIndex;
        segment.tag = (NSInteger)i;
        segment.slotLabel.font = NRMBodyFont();
        segment.carrierLabel.font = NRMFootnoteFont();
        segment.slotLabel.text = [NSString stringWithFormat:NRMLocalized(@"SIM %ld"), (long)sim.slot];
        segment.carrierLabel.text = sim.carrierName.length ? sim.carrierName :
            (sim.present ? NRMLocalized(@"Unknown carrier") : NRMLocalized(@"Not inserted"));
        segment.dataChip.hidden = !sim.isDataSIM;
        [segment.dataChip setText:NRMLocalized(@"Data") color:UIColor.systemGreenColor traits:traits];
        segment.slotLabel.textColor = chosen ? NRMInk(NRMAccent()) : UIColor.labelColor;
        segment.accessibilityLabel = [NSString stringWithFormat:@"%@ %@%@", segment.slotLabel.text,
            segment.carrierLabel.text, sim.isDataSIM ? [@" " stringByAppendingString:NRMLocalized(@"Data")] : @""];
        segment.accessibilityTraits = UIAccessibilityTraitButton | (chosen ? UIAccessibilityTraitSelected : 0);
        segment.selected = chosen;
        [segment setNeedsLayout];
    }
    [super reloadFromModel];
}

- (void)segmentTapped:(NRMSIMSegment *)segment {
    if (segment.tag == self.displayIndex) return;
    self.displayIndex = segment.tag;
    [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        for (NRMSIMSegment *other in self.segments) {
            other.slotLabel.textColor = other.tag == segment.tag ? NRMInk(NRMAccent()) : UIColor.labelColor;
        }
        [self setNeedsLayout];
        [self layoutIfNeeded];
    } completion:nil];
    [self.model selectSIMAtIndex:segment.tag];
}

- (void)layoutCardContent:(CGRect)bounds {
    NSUInteger count = 0;
    for (NRMSIMSegment *segment in self.segments) count += segment.hidden ? 0 : 1;
    if (count == 0) return;
    CGFloat inset = NRMSpaceS;
    CGFloat width = floor((bounds.size.width - inset * 2) / count);
    CGFloat height = MAX(0.0, bounds.size.height - inset * 2);
    NSUInteger i = 0;
    for (NRMSIMSegment *segment in self.segments) {
        if (segment.hidden) continue;
        CGRect frame = CGRectMake(inset + i * width, inset, width, height);
        NRMPlace(segment, frame);
        if ((NSInteger)segment.tag == self.displayIndex) NRMPlace(self.thumb, frame);
        i++;
    }
}

@end

#pragma mark - Status

@interface NRMStatusRow : NSObject
@property (nonatomic, strong) UILabel *badge;
@property (nonatomic, strong) UILabel *name;
@property (nonatomic, strong) NRMChip *dataChip;
@property (nonatomic, strong) NRMChip *servingChip;
@property (nonatomic, strong) NRMGlowDot *stateDot;
@property (nonatomic, strong) UILabel *stateLabel;
@property (nonatomic, strong) UIView *divider;
- (NSArray<UIView *> *)views;
@end
@implementation NRMStatusRow
- (NSArray<UIView *> *)views {
    return @[ self.badge, self.name, self.dataChip, self.servingChip, self.stateDot, self.stateLabel, self.divider ];
}
@end

@interface NRMStatusCell ()
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) NRMPressable *refreshButton;
@property (nonatomic, strong) UIImageView *refreshIcon;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) NSMutableArray<NRMStatusRow *> *rows;
@end

@implementation NRMStatusCell

static const CGFloat NRMBadgeSize = 24.0;
static const CGFloat NRMRefreshSize = 30.0;

+ (CGFloat)rowHeight {
    return MAX(NRMBadgeSize, NRMLine(NRMBodyFont()) + 4 + MAX(NRMChipHeight(), NRMLine(NRMFootnoteFont())));
}

+ (CGFloat)titleRowHeight {
    return MAX(NRMRefreshSize, NRMLine(NRMTitleFont()));
}

+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    NSUInteger rows = MAX((NSUInteger)1, model.sims.count);
    return NRMPad + [self titleRowHeight] + NRMSpaceM + rows * [self rowHeight] + (rows - 1) * (NRMSpaceM * 2 + 1) + NRMPad;
}

- (void)setupContent {
    self.headingLabel = NRMLabel(NRMTitleFont(), UIColor.labelColor, 1);
    [self.card addSubview:self.headingLabel];
    self.refreshButton = [NRMPressable new];
    self.refreshButton.layer.cornerRadius = NRMRefreshSize / 2.0;
    self.refreshButton.accessibilityLabel = NRMLocalized(@"Refresh");
    [self.refreshButton addTarget:self action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];
    self.refreshIcon = [[UIImageView alloc] initWithImage:NRMSymbol(@"arrow.clockwise", 13, UIImageSymbolWeightSemibold)];
    self.refreshIcon.contentMode = UIViewContentModeCenter;
    self.refreshIcon.userInteractionEnabled = NO;
    [self.refreshButton addSubview:self.refreshIcon];
    [self.card addSubview:self.refreshButton];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    [self.card addSubview:self.spinner];
    self.rows = [NSMutableArray array];
}

- (void)refresh {
    [self.model refreshTapped];
}

- (NSString *)servingTextForSample:(NSDictionary *)sample color:(UIColor **)color {
    NSString *band = NRMServingBandText(sample);
    if ([sample[@"rat"] isEqual:@"NR"] && band) {
        *color = NRMAccent();
        return [@"5G " stringByAppendingString:band];
    }
    if ([sample[@"rat"] isEqual:@"LTE"] && band) {
        *color = UIColor.systemBlueColor;
        return [@"4G " stringByAppendingString:band];
    }
    *color = UIColor.systemGrayColor;
    if (sample && [sample[@"registered"] isEqual:@NO]) return NRMLocalized(@"No service");
    return sample ? NRMLocalized(@"Searching") : @"—";
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    UITraitCollection *traits = self.traitCollection;
    self.headingLabel.font = NRMTitleFont();
    self.headingLabel.text = NRMLocalized(@"Live status");
    NRMStyleGlass(self.refreshButton, traits);
    self.refreshIcon.tintColor = NRMInk(NRMAccent());
    BOOL spinning = !model.loaded || model.busy;
    if (spinning) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    self.refreshIcon.hidden = spinning;
    NSArray<NRMSIM *> *sims = model.sims;
    while (self.rows.count < MAX((NSUInteger)1, sims.count)) {
        NRMStatusRow *row = [NRMStatusRow new];
        row.badge = NRMLabel(NRMChipFont(), UIColor.secondaryLabelColor, 1);
        row.badge.textAlignment = NSTextAlignmentCenter;
        row.badge.layer.cornerRadius = NRMBadgeSize / 2.0;
        row.badge.clipsToBounds = YES;
        row.name = NRMLabel(NRMBodyFont(), UIColor.labelColor, 1);
        row.dataChip = [NRMChip new];
        row.servingChip = [NRMChip new];
        row.stateDot = [NRMGlowDot new];
        row.stateLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
        row.divider = [UIView new];
        row.divider.userInteractionEnabled = NO;
        for (UIView *view in row.views) [self.card addSubview:view];
        [self.rows addObject:row];
    }
    for (NSUInteger i = 0; i < self.rows.count; i++) {
        NRMStatusRow *row = self.rows[i];
        BOOL visible = i < sims.count || (i == 0 && sims.count == 0);
        for (UIView *view in row.views) view.hidden = !visible;
        if (!visible) continue;
        row.divider.hidden = i == 0;
        row.divider.backgroundColor = NRMGlassEdge();
        row.name.font = NRMBodyFont();
        row.badge.font = NRMChipFont();
        row.stateLabel.font = NRMFootnoteFont();
        if (sims.count == 0) {
            row.badge.text = @"–";
            NRMStyleGlass(row.badge, traits);
            row.badge.textColor = UIColor.secondaryLabelColor;
            row.name.text = model.loaded ? NRMLocalized(@"No SIM card found.") : NRMLocalized(@"Reading SIM information…");
            row.dataChip.hidden = row.servingChip.hidden = row.stateDot.hidden = row.stateLabel.hidden = YES;
            continue;
        }
        NRMSIM *sim = sims[i];
        BOOL current = (NSInteger)i == model.currentIndex;
        row.badge.text = [NSString stringWithFormat:@"%ld", (long)sim.slot];
        if (current) {
            NRMStyleTinted(row.badge, NRMAccent(), traits);
            row.badge.textColor = NRMInk(NRMAccent());
        } else {
            NRMStyleGlass(row.badge, traits);
            row.badge.textColor = UIColor.secondaryLabelColor;
        }
        row.name.text = NRMSIMName(sim);
        row.dataChip.hidden = !sim.isDataSIM;
        [row.dataChip setText:NRMLocalized(@"Data") color:UIColor.systemGreenColor traits:traits];
        UIColor *servingColor = nil;
        NSString *serving = [self servingTextForSample:[model servingSampleForUUID:sim.uuid] color:&servingColor];
        [row.servingChip setText:serving color:servingColor traits:traits];
        row.servingChip.hidden = !sim.present;
        [row.stateDot setGlowColor:[model statusColorForSIM:sim] traits:traits];
        row.stateLabel.text = [model statusTitleForSIM:sim];
    }
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat titleRow = [NRMStatusCell titleRowHeight];
    CGFloat titleLine = NRMLine(self.headingLabel.font);
    NRMPlace(self.headingLabel, CGRectMake(NRMPad, NRMPad + floor((titleRow - titleLine) / 2.0), MAX(0.0, width - 60), titleLine));
    CGRect refresh = CGRectMake(bounds.size.width - NRMPad - NRMRefreshSize, NRMPad + floor((titleRow - NRMRefreshSize) / 2.0),
        NRMRefreshSize, NRMRefreshSize);
    NRMPlace(self.refreshButton, refresh);
    NRMPlace(self.refreshIcon, CGRectMake(0, 0, NRMRefreshSize, NRMRefreshSize));
    self.spinner.center = CGPointMake(CGRectGetMidX(refresh), CGRectGetMidY(refresh));
    CGFloat y = NRMPad + titleRow + NRMSpaceM;
    CGFloat rowHeight = [NRMStatusCell rowHeight];
    NSUInteger index = 0;
    for (NRMStatusRow *row in self.rows) {
        if (row.name.hidden) continue;
        if (index > 0) {
            NRMPlace(row.divider, CGRectMake(NRMPad + NRMBadgeSize + NRMSpaceM, y - NRMSpaceM - 1, width - NRMBadgeSize - NRMSpaceM, NRMHairline()));
        }
        CGFloat nameLine = NRMLine(row.name.font);
        NRMPlace(row.badge, CGRectMake(NRMPad, y + floor((nameLine - NRMBadgeSize) / 2.0), NRMBadgeSize, NRMBadgeSize));
        CGFloat x = NRMPad + NRMBadgeSize + NRMSpaceM;
        CGSize data = [NRMChip sizeForText:row.dataChip.label.text ?: @""];
        CGFloat nameWidth = MIN(NRMTextWidth(row.name.text, row.name.font),
            MAX(0.0, bounds.size.width - x - NRMPad - (row.dataChip.hidden ? 0 : data.width + 6)));
        NRMPlace(row.name, CGRectMake(x, y, nameWidth, nameLine));
        NRMPlace(row.dataChip, CGRectMake(x + nameWidth + 6, y + floor((nameLine - data.height) / 2.0), data.width, data.height));
        CGFloat lineY = y + nameLine + 4;
        CGFloat lineH = MAX(NRMChipHeight(), NRMLine(NRMFootnoteFont()));
        CGFloat chipX = x;
        if (!row.servingChip.hidden) {
            CGSize serving = [NRMChip sizeForText:row.servingChip.label.text ?: @""];
            NRMPlace(row.servingChip, CGRectMake(chipX, lineY + floor((lineH - serving.height) / 2.0), serving.width, serving.height));
            chipX += serving.width + NRMSpaceM;
        }
        NRMPlace(row.stateDot, CGRectMake(chipX, lineY + floor((lineH - 8) / 2.0), 8, 8));
        CGFloat stateLine = NRMLine(row.stateLabel.font);
        NRMPlace(row.stateLabel, CGRectMake(chipX + 8 + 6, lineY + floor((lineH - stateLine) / 2.0),
            MAX(0.0, bounds.size.width - NRMPad - chipX - 14), stateLine));
        y += rowHeight + NRMSpaceM * 2 + 1;
        index++;
    }
}

@end

#pragma mark - Banner

@interface NRMBannerCell ()
@property (nonatomic, strong) UIImageView *symbol;
@property (nonatomic, strong) UILabel *message;
@end

@implementation NRMBannerCell

+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    NSString *text = model.bannerText;
    if (text.length == 0) return 0.0;
    return MAX(22.0, NRMTextHeight(text, NRMFootnoteFont(), cardWidth - NRMPad * 2 - 22 - NRMSpaceM)) + NRMSpaceM * 2 + 2;
}

- (UIColor *)cardTint {
    return self.model.bannerColor ?: UIColor.systemOrangeColor;
}

- (void)setupContent {
    self.symbol = [UIImageView new];
    self.symbol.contentMode = UIViewContentModeCenter;
    self.message = NRMLabel(NRMFootnoteFont(), UIColor.labelColor, 0);
    [self.card addSubview:self.symbol];
    [self.card addSubview:self.message];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    NSString *text = model.bannerText;
    self.hidden = text.length == 0;
    UIColor *color = model.bannerColor ?: UIColor.systemOrangeColor;
    self.message.font = NRMFootnoteFont();
    self.message.text = text;
    self.symbol.image = NRMSymbol(model.bannerSymbol ?: @"info.circle.fill", 16, UIImageSymbolWeightSemibold);
    self.symbol.tintColor = color;
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat textX = NRMPad + 22 + NRMSpaceM;
    CGFloat textWidth = MAX(0.0, bounds.size.width - textX - NRMPad);
    CGFloat textHeight = NRMTextHeight(self.message.text, self.message.font, textWidth);
    CGFloat firstLine = NRMLine(self.message.font);
    // Centre the text block in the card, and the glyph on the first line's
    // centre (one-line banners: glyph and text share one centre line).
    CGFloat top = floor((bounds.size.height - MAX(textHeight, firstLine)) / 2.0);
    NRMPlace(self.symbol, CGRectMake(NRMPad, top + round(firstLine / 2.0 - 11.0), 22, 22));
    NRMPlace(self.message, CGRectMake(textX, top, textWidth, textHeight));
}

@end

#pragma mark - Band grid

/// One function decides the grid's shape. The row height and the layout both
/// call it with the card's width, so they cannot disagree (2.0.0 clipped the
/// last row because they used different widths and column counts).
typedef struct {
    NSUInteger columns;
    NSUInteger rows;
    CGFloat tileWidth;
    CGFloat tileHeight;
    CGFloat height;
} NRMGridMetrics;

static NRMGridMetrics NRMGridMetricsFor(CGFloat cardWidth, NSUInteger count) {
    NRMGridMetrics m;
    CGFloat inner = MAX(0.0, cardWidth - NRMPad * 2);
    NSUInteger columns = (NSUInteger)floor((inner + NRMTileSpacing) / (NRMTileMinWidth + NRMTileSpacing));
    m.columns = MAX((NSUInteger)3, MIN(columns, (NSUInteger)6));
    m.tileWidth = floor((inner - (m.columns - 1) * NRMTileSpacing) / m.columns);
    m.tileHeight = MAX(44.0, NRMLine(NRMTileOnFont()) + NRMLine(NRMHintFont()) + NRMSpaceM);
    m.rows = count == 0 ? 0 : (count + m.columns - 1) / m.columns;
    m.height = m.rows == 0 ? 0 : m.rows * m.tileHeight + (m.rows - 1) * NRMTileSpacing;
    return m;
}

@interface NRMBandTile : NRMPressable
@property (nonatomic, assign) NSInteger band;
@property (nonatomic, assign) BOOL on;
@property (nonatomic, strong) UILabel *bandLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) NRMGlowDot *servingDot;
- (void)applyOn:(BOOL)on traits:(UITraitCollection *)traits;
@end

@implementation NRMBandTile
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _bandLabel = NRMLabel(NRMTileFont(), UIColor.labelColor, 1);
        _bandLabel.textAlignment = NSTextAlignmentCenter;
        _hintLabel = NRMLabel(NRMHintFont(), NRMTertiaryText(), 1);
        _hintLabel.textAlignment = NSTextAlignmentCenter;
        _hintLabel.adjustsFontSizeToFitWidth = YES;
        _hintLabel.minimumScaleFactor = 0.7;
        _servingDot = [NRMGlowDot new];
        for (UIView *view in @[ _bandLabel, _hintLabel, _servingDot ]) [self addSubview:view];
        self.layer.cornerRadius = NRMInnerRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    return self;
}
- (void)applyOn:(BOOL)on traits:(UITraitCollection *)traits {
    self.on = on;
    if (on) {
        NRMStyleTinted(self, NRMAccent(), traits);
        self.bandLabel.font = NRMTileOnFont();
        self.bandLabel.textColor = NRMInk(NRMAccent());
        self.hintLabel.textColor = [[NRMInk(NRMAccent()) resolvedColorWithTraitCollection:traits]
            colorWithAlphaComponent:NRMIsDark(traits) ? 0.85 : 0.75];
    } else {
        NRMStyleGlass(self, traits);
        self.bandLabel.font = NRMTileFont();
        self.bandLabel.textColor = UIColor.secondaryLabelColor;
        self.hintLabel.textColor = NRMTertiaryText();
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat line1 = NRMLine(NRMTileOnFont());
    CGFloat line2 = self.hintLabel.text.length ? NRMLine(self.hintLabel.font) : 0;
    CGFloat y = floor((size.height - line1 - line2) / 2.0);
    NRMPlace(self.bandLabel, CGRectMake(4, y, MAX(0.0, size.width - 8), line1));
    NRMPlace(self.hintLabel, CGRectMake(4, y + line1, MAX(0.0, size.width - 8), line2));
    NRMPlace(self.servingDot, CGRectMake(size.width - 8 - 6, 6, 8, 8));
}
@end

@interface NRMBandGridCell ()
@property (nonatomic, strong) NRMFoldHeader *foldHeader;
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) NRMGlassButton *allButton;
@property (nonatomic, strong) NRMGlassButton *noneButton;
@property (nonatomic, strong) UILabel *noteLabel;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSMutableArray<NRMBandTile *> *tiles;
@property (nonatomic, copy) NSArray<NSNumber *> *domain;
@end

@implementation NRMBandGridCell

+ (NRMRAT)ratForKind:(NSString *)kind {
    return [kind isEqual:@"lte"] ? NRMRATLTE : NRMRATNR;
}

+ (NSString *)noteForRAT:(NRMRAT)rat {
    return rat == NRMRATNR
        ? NRMLocalized(@"All selected = 5G untouched. None selected = 5G off for this SIM.")
        : NRMLocalized(@"All selected = LTE untouched. Keep at least one band.");
}

+ (CGFloat)headerHeight {
    return MAX(NRMLine(NRMTitleFont()) + 2 + NRMLine(NRMFootnoteFont()), NRMCapsuleHeight());
}

+ (NSArray<NSNumber *> *)domainForKind:(NSString *)kind model:(id<NRMPageModel>)model {
    NRMSIM *sim = model.currentSIM;
    NSArray *domain = [self ratForKind:kind] == NRMRATNR ? sim.domainNR : sim.domainLTE;
    return domain ?: @[];
}

+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    CGFloat height = NRMPad + [self headerHeight];
    if ([model isSectionCollapsed:kind]) return height + NRMPad;
    NRMRAT rat = [self ratForKind:kind];
    NSArray *domain = [self domainForKind:kind model:model];
    CGFloat inner = cardWidth - NRMPad * 2;
    height += NRMPad;
    if (domain.count == 0) {
        height += NRMTextHeight(NRMLocalized(@"No selectable band reported for this SIM."), NRMFootnoteFont(), inner);
    } else {
        height += NRMGridMetricsFor(cardWidth, domain.count).height;
    }
    height += NRMSpaceM + NRMTextHeight([self noteForRAT:rat], NRMFootnoteFont(), inner) + NRMPad;
    return height;
}

- (void)setupContent {
    self.foldHeader = [NRMFoldHeader new];
    [self.foldHeader addTarget:self action:@selector(foldTapped) forControlEvents:UIControlEventTouchUpInside];
    self.headingLabel = NRMLabel(NRMTitleFont(), UIColor.labelColor, 1);
    self.countLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.noteLabel = NRMLabel(NRMFootnoteFont(), NRMTertiaryText(), 0);
    self.emptyLabel = NRMLabel(NRMFootnoteFont(), NRMTertiaryText(), 0);
    self.allButton = [NRMGlassButton new];
    [self.allButton addTarget:self action:@selector(selectAllTapped) forControlEvents:UIControlEventTouchUpInside];
    self.noneButton = [NRMGlassButton new];
    [self.noneButton addTarget:self action:@selector(selectNoneTapped) forControlEvents:UIControlEventTouchUpInside];
    // The fold header sits underneath, so the capsules keep their own taps.
    for (UIView *view in @[ self.foldHeader, self.headingLabel, self.countLabel, self.noteLabel, self.emptyLabel,
                            self.allButton, self.noneButton ]) {
        [self.card addSubview:view];
    }
    self.tiles = [NSMutableArray array];
}

- (NRMRAT)rat {
    return [NRMBandGridCell ratForKind:self.kind];
}

- (void)foldTapped {
    [self.model toggleSectionCollapsed:self.kind];
    BOOL collapsed = [self.model isSectionCollapsed:self.kind];
    [self.foldHeader setCollapsed:collapsed animated:YES];
    [self updateFoldAccessibility:collapsed];
}

- (void)updateFoldAccessibility:(BOOL)collapsed {
    for (UIView *view in self.tiles) view.accessibilityElementsHidden = collapsed;
    self.noteLabel.accessibilityElementsHidden = collapsed;
    self.emptyLabel.accessibilityElementsHidden = collapsed;
}

- (void)selectAllTapped {
    [self.model selectAll:YES rat:self.rat];
}

- (void)selectNoneTapped {
    [self.model selectAll:NO rat:self.rat];
}

- (void)tileTapped:(NRMBandTile *)tile {
    [self.model toggleBand:tile.band rat:self.rat];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    UITraitCollection *traits = self.traitCollection;
    NRMRAT rat = self.rat;
    NRMSIM *sim = model.currentSIM;
    self.domain = [NRMBandGridCell domainForKind:self.kind model:model];
    NSSet *draft = [model draftForRAT:rat];
    BOOL editable = sim.present && sim.writable && !model.busy && sim.policy != NRMPolicyStateNeedsRecovery && !sim.readError;
    BOOL collapsed = [model isSectionCollapsed:self.kind];

    self.headingLabel.font = NRMTitleFont();
    self.countLabel.font = NRMFootnoteFont();
    self.noteLabel.font = NRMFootnoteFont();
    self.emptyLabel.font = NRMFootnoteFont();
    self.headingLabel.text = rat == NRMRATNR ? @"5G NR" : @"4G LTE";
    NSUInteger selected = 0;
    for (NSNumber *band in self.domain) selected += [draft containsObject:band] ? 1 : 0;
    self.countLabel.text = [NSString stringWithFormat:NRMLocalized(@"%lu of %lu selected"),
        (unsigned long)selected, (unsigned long)self.domain.count];
    self.foldHeader.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", self.headingLabel.text, self.countLabel.text];
    [self.foldHeader setCollapsed:collapsed animated:NO];
    self.noteLabel.text = [NRMBandGridCell noteForRAT:rat];
    self.emptyLabel.text = NRMLocalized(@"No selectable band reported for this SIM.");
    self.emptyLabel.hidden = self.domain.count > 0;
    CGFloat capsule = NRMCapsuleHeight();
    [self.allButton setTitle:NRMLocalized(@"All") font:NRMChipFont() tint:nil prominent:NO
                     enabled:editable && selected < self.domain.count height:capsule traits:traits];
    [self.noneButton setTitle:NRMLocalized(@"None") font:NRMChipFont() tint:nil prominent:NO
                      enabled:editable && selected > 0 height:capsule traits:traits];
    self.allButton.hidden = self.noneButton.hidden = self.domain.count == 0;

    NSDictionary *sample = sim ? [model servingSampleForUUID:sim.uuid] : nil;
    long long servingBand = 0;
    if (rat == NRMRATNR && [sample[@"rat"] isEqual:@"NR"]) servingBand = [sample[@"band"] longLongValue];
    if (rat == NRMRATLTE) servingBand = [sample[@"lteBand"] longLongValue];

    while (self.tiles.count < self.domain.count) {
        NRMBandTile *tile = [NRMBandTile new];
        [tile addTarget:self action:@selector(tileTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.card addSubview:tile];
        [self.tiles addObject:tile];
    }
    for (NSUInteger i = 0; i < self.tiles.count; i++) {
        NRMBandTile *tile = self.tiles[i];
        tile.hidden = i >= self.domain.count;
        if (tile.hidden) continue;
        NSInteger band = self.domain[i].integerValue;
        BOOL on = [draft containsObject:@(band)];
        BOOL animate = tile.band == band && tile.on != on && tile.window != nil;
        const char *hint = NRMBandHint(rat, (int)band);
        tile.band = band;
        tile.hintLabel.font = NRMHintFont();
        tile.bandLabel.text = [NSString stringWithFormat:rat == NRMRATNR ? @"n%ld" : @"B%ld", (long)band];
        tile.hintLabel.text = hint ? [NSString stringWithUTF8String:hint] : nil;
        if (animate) {
            [UIView transitionWithView:tile duration:0.2
                               options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                            animations:^{ [tile applyOn:on traits:traits]; } completion:nil];
        } else {
            [tile applyOn:on traits:traits];
        }
        tile.servingDot.hidden = servingBand != band;
        [tile.servingDot setGlowColor:UIColor.systemGreenColor traits:traits];
        tile.enabled = editable;
        tile.restingAlpha = editable ? 1.0 : (NRMIsDark(traits) ? 0.55 : 0.45);
        tile.accessibilityLabel = [NSString stringWithFormat:@"%@%@%@", tile.bandLabel.text,
            tile.hintLabel.text ? [@" " stringByAppendingString:tile.hintLabel.text] : @"",
            servingBand == band ? [@", " stringByAppendingString:NRMLocalized(@"in use")] : @""];
        tile.accessibilityValue = on ? NRMLocalized(@"Selected") : NRMLocalized(@"Not selected");
        [tile setNeedsLayout];
    }
    [self updateFoldAccessibility:collapsed];
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat header = [NRMBandGridCell headerHeight];
    CGFloat titleLine = NRMLine(self.headingLabel.font);
    CGFloat countLine = NRMLine(self.countLabel.font);
    CGFloat capsule = NRMCapsuleHeight();
    CGFloat right = bounds.size.width - NRMPad;

    NRMPlace(self.foldHeader, CGRectMake(0, 0, bounds.size.width, NRMPad * 2 + header));
    NRMPlace(self.foldHeader.chevron, CGRectMake(right - 16, NRMPad + floor((header - 20) / 2.0), 16, 20));
    CGFloat buttonsRight = right - 16 - NRMSpaceM;
    CGFloat noneWidth = NRMTextWidth(self.noneButton.titleLabel.text, NRMChipFont()) + NRMSpaceM * 2;
    CGFloat allWidth = NRMTextWidth(self.allButton.titleLabel.text, NRMChipFont()) + NRMSpaceM * 2;
    CGFloat buttonY = NRMPad + floor((header - capsule) / 2.0);
    NRMPlace(self.noneButton, CGRectMake(buttonsRight - noneWidth, buttonY, noneWidth, capsule));
    NRMPlace(self.allButton, CGRectMake(buttonsRight - noneWidth - NRMSpaceS - allWidth, buttonY, allWidth, capsule));
    CGFloat labelRight = self.allButton.hidden ? buttonsRight : buttonsRight - noneWidth - NRMSpaceS - allWidth - NRMSpaceS;
    CGFloat labelWidth = MAX(0.0, labelRight - NRMPad);
    CGFloat textY = NRMPad + floor((header - titleLine - 2 - countLine) / 2.0);
    NRMPlace(self.headingLabel, CGRectMake(NRMPad, textY, labelWidth, titleLine));
    NRMPlace(self.countLabel, CGRectMake(NRMPad, textY + titleLine + 2, labelWidth, countLine));

    // Content below the header is laid out at its expanded position even when
    // folded: the card clips it, so the fold animation simply reveals it.
    CGFloat y = NRMPad + header + NRMPad;
    if (self.domain.count == 0) {
        CGFloat h = NRMTextHeight(self.emptyLabel.text, self.emptyLabel.font, width);
        NRMPlace(self.emptyLabel, CGRectMake(NRMPad, y, width, h));
        y += h;
    } else {
        NRMGridMetrics m = NRMGridMetricsFor(bounds.size.width, self.domain.count);
        NSUInteger index = 0;
        for (NRMBandTile *tile in self.tiles) {
            if (tile.hidden) continue;
            NSUInteger row = index / m.columns, column = index % m.columns;
            NRMPlace(tile, CGRectMake(NRMPad + column * (m.tileWidth + NRMTileSpacing),
                y + row * (m.tileHeight + NRMTileSpacing), m.tileWidth, m.tileHeight));
            index++;
        }
        y += m.height;
    }
    y += NRMSpaceM;
    CGFloat noteHeight = NRMTextHeight(self.noteLabel.text, self.noteLabel.font, width);
    NRMPlace(self.noteLabel, CGRectMake(NRMPad, y, width, noteHeight));
}

@end

#pragma mark - Action bar

@interface NRMActionCell ()
@property (nonatomic, strong) UILabel *summary;
@property (nonatomic, strong) NRMGlowDot *dot;
@property (nonatomic, strong) NRMGlassButton *applyButton;
@property (nonatomic, strong) NRMGlassButton *restoreButton;
@end

@implementation NRMActionCell

+ (CGFloat)buttonHeight {
    return MAX(48.0, NRMLine(NRMButtonFont()) + 26.0);
}

+ (CGFloat)cardHeightForKind:(NSString *)kind cardWidth:(CGFloat)cardWidth model:(id<NRMPageModel>)model {
    return NRMPad + NRMLine(NRMFootnoteFont()) + NRMSpaceM + [self buttonHeight] + NRMPad;
}

- (void)setupContent {
    self.summary = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.dot = [NRMGlowDot new];
    self.applyButton = [NRMGlassButton new];
    [self.applyButton addTarget:self action:@selector(applyTapped) forControlEvents:UIControlEventTouchUpInside];
    self.restoreButton = [NRMGlassButton new];
    [self.restoreButton addTarget:self action:@selector(restoreTapped) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *view in @[ self.summary, self.dot, self.applyButton, self.restoreButton ]) {
        [self.card addSubview:view];
    }
}

- (void)applyTapped {
    [self.model applyTapped];
}

- (void)restoreTapped {
    [self.model restoreTapped];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    UITraitCollection *traits = self.traitCollection;
    NRMSIM *sim = model.currentSIM;
    BOOL changes = model.hasUnappliedChanges;
    BOOL usable = sim.present && sim.writable && !sim.readError;
    BOOL canApply = usable && changes && !model.busy && sim.policy != NRMPolicyStateNeedsRecovery;
    BOOL canRestore = sim && !model.busy && sim.writable &&
        (sim.hasBaseline || sim.policy != NRMPolicyStateDefault || sim.selectedNR || sim.selectedLTE);

    self.summary.font = NRMFootnoteFont();
    UIColor *dotColor;
    if (model.busy) {
        self.summary.text = NRMLocalized(@"Writing and verifying…");
        dotColor = UIColor.systemBlueColor;
    } else if (changes) {
        self.summary.text = NRMLocalized(@"Unapplied changes");
        dotColor = UIColor.systemOrangeColor;
    } else if (sim.policy == NRMPolicyStateRestricted || sim.policy == NRMPolicyStateProbation) {
        self.summary.text = NRMLocalized(@"Your selection is in force");
        dotColor = UIColor.systemGreenColor;
    } else {
        self.summary.text = NRMLocalized(@"Using the system band table");
        dotColor = UIColor.systemGrayColor;
    }
    [self.dot setGlowColor:dotColor traits:traits];

    CGFloat height = [NRMActionCell buttonHeight];
    [UIView transitionWithView:self.applyButton duration:self.applyButton.window ? 0.2 : 0.0
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{
        [self.applyButton setTitle:NRMLocalized(@"Apply") font:NRMButtonFont() tint:canApply ? NRMAccent() : nil
                         prominent:YES enabled:canApply height:height traits:traits];
    } completion:nil];
    if (model.busy) [self.applyButton.spinner startAnimating]; else [self.applyButton.spinner stopAnimating];
    [self.restoreButton setTitle:NRMLocalized(@"Restore default") font:NRMButtonFont()
                            tint:canRestore ? UIColor.systemRedColor : nil prominent:NO enabled:canRestore
                          height:height traits:traits];
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat line = NRMLine(self.summary.font);
    NRMPlace(self.dot, CGRectMake(NRMPad, NRMPad + floor((line - 8) / 2.0), 8, 8));
    NRMPlace(self.summary, CGRectMake(NRMPad + 8 + NRMSpaceS, NRMPad, MAX(0.0, width - 8 - NRMSpaceS), line));
    CGFloat y = NRMPad + line + NRMSpaceM;
    CGFloat height = [NRMActionCell buttonHeight];
    CGFloat restoreWidth = floor((width - NRMSpaceM) * 0.4);
    NRMPlace(self.restoreButton, CGRectMake(NRMPad, y, restoreWidth, height));
    NRMPlace(self.applyButton, CGRectMake(NRMPad + restoreWidth + NRMSpaceM, y, width - restoreWidth - NRMSpaceM, height));
}

@end

#pragma mark - Footer (safety note + colophon)

// No card: About is reference material, so it closes the page as a footer.
// The safety note sits right under the Apply card, where the user decides;
// the colophon (name, version, author, links) is centred at the very end.
// The hero/header card is gone, so the version lives here, once.

static const CGFloat NRMNoteTop = 2.0;          // + action card inset + section gap ~ 9 pt under the card
static const CGFloat NRMColophonGap = 32.0;     // one step past the 20 pt section rhythm: end of content
static const CGFloat NRMColophonBottom = 24.0;
static const CGFloat NRMLinkHitHeight = 44.0;
static NSString *const NRMRepoURL = @"https://doimty.github.io/";

static UIFont *NRMCaptionFont(void) { return NRMFont(UIFontTextStyleCaption1, 12, UIFontWeightRegular); }
static UIFont *NRMLinkFont(void) { return NRMFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium); }

static NSAttributedString *NRMSafetyNote(UITraitCollection *traits) {
    UIFont *font = NRMFootnoteFont();
    UIColor *color = [UIColor.secondaryLabelColor resolvedColorWithTraitCollection:traits];
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = 3.0;
    NSDictionary *attributes = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: color,
                                  NSParagraphStyleAttributeName: paragraph };
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    UIImage *shield = [NRMSymbol(@"checkmark.shield.fill", 12, UIImageSymbolWeightRegular)
        imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (shield) {
        NSTextAttachment *attachment = [NSTextAttachment new];
        attachment.image = shield;
        CGFloat y = floor((font.capHeight - shield.size.height) / 2.0);
        attachment.bounds = CGRectMake(0, y, shield.size.width, shield.size.height);
        [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:attributes]];
    }
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:
        NRMLocalized(@"Only narrows bands iOS already enables, never adds any. Original band tables are saved on first apply, can be restored anytime, and are restored automatically on uninstall.")
        attributes:attributes]];
    [text addAttributes:@{ NSParagraphStyleAttributeName: paragraph } range:NSMakeRange(0, text.length)];
    return text;
}

static CGFloat NRMAttributedHeight(NSAttributedString *text, CGFloat width) {
    if (text.length == 0 || width <= 0) return 0;
    CGRect rect = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil];
    return ceil(rect.size.height);
}

static NSString *NRMByline(void) {
    return [NSString stringWithFormat:NRMLocalized(@"NR Manager %@ · by doimty"), @NRM_VERSION];
}

static NSString *NRMDiagnosticLine(void) {
    struct utsname info;
    uname(&info);
#if NRM_SCHEME_ROOTLESS
    NSString *scheme = @"rootless";
#else
    NSString *scheme = @"roothide";
#endif
    return [NSString stringWithFormat:@"NR Manager %s · %@ · iOS %@ · %s", NRM_VERSION, scheme,
        UIDevice.currentDevice.systemVersion, info.machine];
}

@interface NRMAboutCell ()
@property (nonatomic, strong) UILabel *noteLabel;
@property (nonatomic, strong) UILabel *bylineLabel;
@property (nonatomic, strong) UIControl *bylineHit;
@property (nonatomic, strong) NSArray<UIButton *> *linkButtons;
@property (nonatomic, strong) NSArray<UILabel *> *dots;
@end

@implementation NRMAboutCell

- (BOOL)drawsCard {
    return NO;
}

/// Footer width the text wraps in: aligned with the text inside the cards.
+ (CGFloat)textWidthForRowWidth:(CGFloat)width {
    return MAX(0.0, width - (NRMCardInsetX + NRMPad) * 2);
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    CGFloat note = NRMAttributedHeight(NRMSafetyNote(UITraitCollection.currentTraitCollection),
                                       [self textWidthForRowWidth:width]);
    return NRMNoteTop + note + NRMColophonGap + NRMLine(NRMCaptionFont()) + NRMLinkHitHeight + NRMColophonBottom;
}

- (UIButton *)linkButtonWithTag:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = tag;
    if (tag == 1) {
        __weak typeof(self) weakSelf = self;
        UIAction *sileo = [UIAction actionWithTitle:NRMLocalized(@"Add to Sileo") image:NRMSymbol(@"plus.circle", 15, UIImageSymbolWeightRegular)
            identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf openURL:[@"sileo://source/" stringByAppendingString:NRMRepoURL] fallback:NRMRepoURL];
            }];
        UIAction *zebra = [UIAction actionWithTitle:NRMLocalized(@"Add to Zebra") image:NRMSymbol(@"plus.circle", 15, UIImageSymbolWeightRegular)
            identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf openURL:[@"zbra://sources/add/" stringByAppendingString:NRMRepoURL] fallback:NRMRepoURL];
            }];
        UIAction *safari = [UIAction actionWithTitle:NRMLocalized(@"Open in Safari") image:NRMSymbol(@"safari", 15, UIImageSymbolWeightRegular)
            identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf openURL:NRMRepoURL fallback:nil];
            }];
        UIAction *copy = [UIAction actionWithTitle:NRMLocalized(@"Copy URL") image:NRMSymbol(@"doc.on.doc", 15, UIImageSymbolWeightRegular)
            identifier:nil handler:^(__kindof UIAction *action) {
                UIPasteboard.generalPasteboard.string = NRMRepoURL;
            }];
        button.menu = [UIMenu menuWithTitle:NRMRepoURL children:@[ sileo, zebra, safari, copy ]];
        button.showsMenuAsPrimaryAction = YES;
    } else {
        [button addTarget:self action:@selector(linkTapped:) forControlEvents:UIControlEventTouchUpInside];
    }
    return button;
}

- (void)setupContent {
    self.noteLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 0);
    self.bylineLabel = NRMLabel(NRMCaptionFont(), UIColor.secondaryLabelColor, 1);
    self.bylineLabel.textAlignment = NSTextAlignmentCenter;
    self.bylineHit = [UIControl new];
    [self.bylineHit addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(bylineLongPressed:)]];
    NSMutableArray *buttons = [NSMutableArray array], *dots = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) [buttons addObject:[self linkButtonWithTag:i]];
    for (NSInteger i = 0; i < 2; i++) {
        UILabel *dot = NRMLabel(NRMLinkFont(), NRMTertiaryText(), 1);
        dot.text = @"·";
        dot.textAlignment = NSTextAlignmentCenter;
        [dots addObject:dot];
    }
    self.linkButtons = buttons;
    self.dots = dots;
    for (UIView *view in @[ self.noteLabel, self.bylineLabel, self.bylineHit ]) [self.contentView addSubview:view];
    for (UIView *view in buttons) [self.contentView addSubview:view];
    for (UIView *view in dots) [self.contentView addSubview:view];
}

- (NSArray<NSString *> *)linkTitles {
    return @[ NRMLocalized(@"Source Code"), NRMLocalized(@"Add Repo"), NRMLocalized(@"Developer") ];
}

- (void)openURL:(NSString *)string fallback:(NSString *)fallback {
    NSURL *url = [NSURL URLWithString:string];
    if (!url) return;
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL ok) {
        if (!ok && fallback.length) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:fallback] options:@{} completionHandler:nil];
        }
    }];
}

- (void)linkTapped:(UIButton *)sender {
    if (sender.tag == 0) [self.model openURLString:@"https://github.com/doimty/NRManager"];
    else if (sender.tag == 2) [self.model openURLString:@"https://github.com/doimty"];
}

- (void)bylineLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIPasteboard.generalPasteboard.string = NRMDiagnosticLine();
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    NSString *previous = self.bylineLabel.text;
    self.bylineLabel.text = NRMLocalized(@"Diagnostic info copied");
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        weakSelf.bylineLabel.text = previous ?: NRMByline();
    });
}

- (void)reloadFromModel {
    UITraitCollection *traits = self.traitCollection;
    self.noteLabel.attributedText = NRMSafetyNote(traits);
    self.bylineLabel.font = NRMCaptionFont();
    self.bylineLabel.text = NRMByline();
    self.bylineHit.accessibilityLabel = self.bylineLabel.text;
    NSArray *titles = [self linkTitles];
    for (NSUInteger i = 0; i < self.linkButtons.count; i++) {
        UIButton *button = self.linkButtons[i];
        NSAttributedString *title = [[NSAttributedString alloc] initWithString:titles[i] attributes:@{
            NSFontAttributeName: NRMLinkFont(), NSForegroundColorAttributeName: NRMInk(NRMAccent()) }];
        [button setAttributedTitle:title forState:UIControlStateNormal];
        button.tintColor = NRMInk(NRMAccent());
    }
    for (UILabel *dot in self.dots) dot.font = NRMLinkFont();
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat x = NRMCardInsetX + NRMPad;
    CGFloat width = [NRMAboutCell textWidthForRowWidth:bounds.size.width];
    CGFloat noteHeight = NRMAttributedHeight(self.noteLabel.attributedText, width);
    NRMPlace(self.noteLabel, CGRectMake(x, NRMNoteTop, width, noteHeight));
    CGFloat y = NRMNoteTop + noteHeight + NRMColophonGap;
    CGFloat line = NRMLine(NRMCaptionFont());
    NRMPlace(self.bylineLabel, CGRectMake(x, y, width, line));
    CGFloat bylineWidth = MIN(width, NRMTextWidth(self.bylineLabel.text, NRMCaptionFont()) + 16);
    NRMPlace(self.bylineHit, CGRectMake(floor((bounds.size.width - bylineWidth) / 2.0), y - 8, bylineWidth, line + 16));
    y += line;
    // Links row, centred: Source Code · Add Repo · Developer, each with a 44 pt hit area.
    CGFloat dotWidth = NRMTextWidth(@"·", NRMLinkFont());
    CGFloat spacing = 8.0;
    NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
    CGFloat total = 0;
    NSArray *titles = [self linkTitles];
    for (NSUInteger i = 0; i < self.linkButtons.count; i++) {
        CGFloat w = NRMTextWidth(titles[i], NRMLinkFont()) + 8;
        [widths addObject:@(w)];
        total += w;
    }
    total += self.dots.count * (dotWidth + spacing * 2);
    CGFloat cx = floor((bounds.size.width - total) / 2.0);
    for (NSUInteger i = 0; i < self.linkButtons.count; i++) {
        CGFloat w = widths[i].doubleValue;
        NRMPlace(self.linkButtons[i], CGRectMake(cx, y, w, NRMLinkHitHeight));
        cx += w;
        if (i < self.dots.count) {
            NRMPlace(self.dots[i], CGRectMake(cx + spacing, y, dotWidth, NRMLinkHitHeight));
            cx += dotWidth + spacing * 2;
        }
    }
}

@end
