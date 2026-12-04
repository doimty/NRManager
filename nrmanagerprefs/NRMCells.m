#import "NRMCells.h"

#import <QuartzCore/QuartzCore.h>

#import "../Shared/NRMCore.h"
#import "../Shared/NRMServing.h"

#ifndef NRM_VERSION
#define NRM_VERSION "2.0.0"
#endif

static const CGFloat NRMPad = 16.0;
static const CGFloat NRMCardRadius = 18.0;
static const CGFloat NRMTileSpacing = 8.0;
static const CGFloat NRMTileMinWidth = 70.0;

#pragma mark - Style helpers

static UIFont *NRMFont(UIFontTextStyle style, CGFloat size, UIFontWeight weight) {
    UIFont *base = [UIFont systemFontOfSize:size weight:weight];
    return [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:base];
}

static UIFont *NRMTitleFont(void) { return NRMFont(UIFontTextStyleTitle3, 20, UIFontWeightBold); }
static UIFont *NRMHeadlineFont(void) { return NRMFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold); }
static UIFont *NRMBodyFont(void) { return NRMFont(UIFontTextStyleBody, 16, UIFontWeightMedium); }
static UIFont *NRMFootnoteFont(void) { return NRMFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular); }
static UIFont *NRMChipFont(void) { return NRMFont(UIFontTextStyleCaption1, 12, UIFontWeightSemibold); }
static UIFont *NRMHintFont(void) { return NRMFont(UIFontTextStyleCaption2, 11, UIFontWeightMedium); }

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

static UILabel *NRMLabel(UIFont *font, UIColor *color, NSInteger lines) {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.numberOfLines = lines;
    label.adjustsFontForContentSizeCategory = NO; // fonts are re-read on every reload
    label.backgroundColor = UIColor.clearColor;
    return label;
}

static UIColor *NRMAccentForRAT(NRMRAT rat) {
    return rat == NRMRATNR ? UIColor.systemIndigoColor : UIColor.systemBlueColor;
}

static NSString *NRMSIMName(NRMSIM *sim) {
    NSString *slot = [NSString stringWithFormat:NRMLocalized(@"SIM %ld"), (long)sim.slot];
    return sim.carrierName.length ? [NSString stringWithFormat:@"%@ · %@", slot, sim.carrierName] : slot;
}

/// A rounded "chip": tinted capsule with a short label.
@interface NRMChip : UIView
@property (nonatomic, strong) UILabel *label;
- (void)setText:(NSString *)text color:(UIColor *)color filled:(BOOL)filled;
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
    }
    return self;
}
- (void)setText:(NSString *)text color:(UIColor *)color filled:(BOOL)filled {
    self.label.font = NRMChipFont();
    self.label.text = text;
    self.label.textColor = filled ? UIColor.whiteColor : color;
    self.backgroundColor = filled ? color : [color colorWithAlphaComponent:0.16];
}
+ (CGSize)sizeForText:(NSString *)text {
    CGSize size = [text sizeWithAttributes:@{ NSFontAttributeName: NRMChipFont() }];
    return CGSizeMake(ceil(size.width) + 16.0, NRMLine(NRMChipFont()) + 8.0);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2.0;
    self.label.frame = CGRectInset(self.bounds, 6.0, 0);
}
@end

#pragma mark - Base card cell

@interface NRMCardCell ()
@property (nonatomic, assign) BOOL nrmInLayout;
@property (nonatomic, assign) BOOL nrmClearedConfiguration;
@end

@implementation NRMCardCell

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    return 44.0;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _card = [UIView new];
        _card.layer.cornerRadius = NRMCardRadius;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        [self.contentView addSubview:_card];
        _kind = [specifier propertyForKey:@"id"] ?: @"";
        _model = specifier.target;
        [self setupContent];
        [self clearSystemBackground];
    }
    return self;
}

- (BOOL)drawsCard {
    return YES;
}

- (void)setupContent {
}

// Idempotent: every assignment is skipped when the value is already in place.
// Assigning backgroundConfiguration / backgroundView marks the cell for layout,
// so doing it unconditionally from layoutSubviews spun Settings' main thread
// in an endless layout pass (2.0.0 hang on open).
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

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.kind = [specifier propertyForKey:@"id"] ?: self.kind;
    if (specifier.target) self.model = specifier.target;
    [self clearSystemBackground];
    [self reloadFromModel];
}

- (void)reloadFromModel {
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.nrmInLayout) return;
    self.nrmInLayout = YES;
    BOOL hide = ![self drawsCard];
    if (self.card.hidden != hide) self.card.hidden = hide;
    if (!CGRectEqualToRect(self.card.frame, self.contentView.bounds)) self.card.frame = self.contentView.bounds;
    [self layoutCardContent:self.card.bounds];
    self.nrmInLayout = NO;
}

- (void)layoutCardContent:(CGRect)bounds {
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self reloadFromModel];
}

@end

#pragma mark - Header

@interface NRMHeaderCell ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) NRMChip *versionChip;
@end

@implementation NRMHeaderCell

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    CGFloat text = NRMLine(NRMFont(UIFontTextStyleTitle1, 26, UIFontWeightBold)) + 2 +
        NRMLine(NRMFootnoteFont()) + 6 + [NRMChip sizeForText:@"v2"].height;
    return MAX(64.0, text) + 20.0;
}

- (BOOL)drawsCard {
    return NO;
}

- (void)setupContent {
    self.iconView = [UIImageView new];
    self.iconView.image = [UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
    self.iconView.layer.cornerRadius = 15.0;
    self.iconView.layer.cornerCurve = kCACornerCurveContinuous;
    self.iconView.clipsToBounds = YES;
    self.headingLabel = NRMLabel(NRMFont(UIFontTextStyleTitle1, 26, UIFontWeightBold), UIColor.labelColor, 1);
    self.subtitleLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.versionChip = [NRMChip new];
    for (UIView *view in @[ self.iconView, self.headingLabel, self.subtitleLabel, self.versionChip ]) {
        [self.contentView addSubview:view];
    }
}

- (void)reloadFromModel {
    self.headingLabel.font = NRMFont(UIFontTextStyleTitle1, 26, UIFontWeightBold);
    self.subtitleLabel.font = NRMFootnoteFont();
    self.headingLabel.text = @"NR Manager";
    self.subtitleLabel.text = NRMLocalized(@"5G & 4G band control, per SIM");
    [self.versionChip setText:[@"v" stringByAppendingString:@NRM_VERSION] color:UIColor.systemIndigoColor filled:NO];
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGRect content = self.contentView.bounds;
    CGFloat iconSize = 64.0;
    self.iconView.frame = CGRectMake(4.0, (content.size.height - iconSize) / 2.0, iconSize, iconSize);
    CGFloat x = CGRectGetMaxX(self.iconView.frame) + 14.0;
    CGFloat width = content.size.width - x - 4.0;
    CGFloat titleHeight = NRMLine(self.headingLabel.font);
    CGFloat subtitleHeight = NRMLine(self.subtitleLabel.font);
    CGSize chip = [NRMChip sizeForText:self.versionChip.label.text ?: @"v"];
    CGFloat total = titleHeight + 2 + subtitleHeight + 6 + chip.height;
    CGFloat y = (content.size.height - total) / 2.0;
    self.headingLabel.frame = CGRectMake(x, y, width, titleHeight);
    self.subtitleLabel.frame = CGRectMake(x, y + titleHeight + 2, width, subtitleHeight);
    self.versionChip.frame = CGRectMake(x, y + titleHeight + 2 + subtitleHeight + 6, chip.width, chip.height);
}

@end

#pragma mark - SIM selector

@interface NRMSIMSegment : UIControl
@property (nonatomic, strong) UILabel *slotLabel;
@property (nonatomic, strong) UILabel *carrierLabel;
@property (nonatomic, strong) NRMChip *dataChip;
@property (nonatomic, assign) BOOL chosen;
@end

@implementation NRMSIMSegment
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _slotLabel = NRMLabel(NRMHeadlineFont(), UIColor.labelColor, 1);
        _carrierLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
        _dataChip = [NRMChip new];
        [self addSubview:_slotLabel];
        [self addSubview:_carrierLabel];
        [self addSubview:_dataChip];
        self.layer.cornerRadius = 12.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.isAccessibilityElement = YES;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width - 20.0;
    CGFloat line1 = NRMLine(self.slotLabel.font);
    CGFloat line2 = NRMLine(self.carrierLabel.font);
    CGFloat y = (self.bounds.size.height - line1 - 2 - line2) / 2.0;
    CGSize slotSize = [self.slotLabel sizeThatFits:CGSizeMake(w, line1)];
    CGSize chip = [NRMChip sizeForText:self.dataChip.label.text ?: @""];
    self.slotLabel.frame = CGRectMake(10, y, MIN(slotSize.width, w - (self.dataChip.hidden ? 0 : chip.width + 6)), line1);
    self.dataChip.frame = CGRectMake(CGRectGetMaxX(self.slotLabel.frame) + 6, y + (line1 - chip.height) / 2.0, chip.width, chip.height);
    self.carrierLabel.frame = CGRectMake(10, y + line1 + 2, w, line2);
}
@end

@interface NRMSIMSelectorCell ()
@property (nonatomic, strong) NSMutableArray<NRMSIMSegment *> *segments;
@end

@implementation NRMSIMSelectorCell

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    if (model.sims.count < 2) return 0.0;
    return NRMLine(NRMHeadlineFont()) + 2 + NRMLine(NRMFootnoteFont()) + 20.0 + 12.0;
}

- (void)setupContent {
    self.segments = [NSMutableArray array];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    NSArray<NRMSIM *> *sims = model.sims;
    self.hidden = sims.count < 2;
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
        segment.slotLabel.font = NRMHeadlineFont();
        segment.carrierLabel.font = NRMFootnoteFont();
        segment.slotLabel.text = [NSString stringWithFormat:NRMLocalized(@"SIM %ld"), (long)sim.slot];
        segment.carrierLabel.text = sim.carrierName.length ? sim.carrierName :
            (sim.present ? NRMLocalized(@"Unknown carrier") : NRMLocalized(@"Not inserted"));
        segment.dataChip.hidden = !sim.isDataSIM;
        [segment.dataChip setText:NRMLocalized(@"Data") color:UIColor.systemGreenColor filled:chosen];
        segment.backgroundColor = chosen ? [UIColor.systemIndigoColor colorWithAlphaComponent:0.18] : UIColor.clearColor;
        segment.layer.borderWidth = chosen ? 1.5 : 0.0;
        segment.layer.borderColor = UIColor.systemIndigoColor.CGColor;
        segment.slotLabel.textColor = chosen ? UIColor.systemIndigoColor : UIColor.labelColor;
        segment.accessibilityLabel = [NSString stringWithFormat:@"%@ %@%@", segment.slotLabel.text,
            segment.carrierLabel.text, sim.isDataSIM ? [@" " stringByAppendingString:NRMLocalized(@"Data")] : @""];
        segment.selected = chosen;
        [segment setNeedsLayout];
    }
    [super reloadFromModel];
}

- (void)segmentTapped:(NRMSIMSegment *)segment {
    [self.model selectSIMAtIndex:segment.tag];
}

- (void)layoutCardContent:(CGRect)bounds {
    NSUInteger count = 0;
    for (NRMSIMSegment *segment in self.segments) count += segment.hidden ? 0 : 1;
    if (count == 0) return;
    CGFloat inset = 6.0;
    CGFloat width = (bounds.size.width - inset * (count + 1)) / count;
    NSUInteger i = 0;
    for (NRMSIMSegment *segment in self.segments) {
        if (segment.hidden) continue;
        segment.frame = CGRectMake(inset + i * (width + inset), inset, width, bounds.size.height - inset * 2);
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
@property (nonatomic, strong) NRMChip *policyChip;
@end
@implementation NRMStatusRow
@end

@interface NRMStatusCell ()
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UIButton *refreshButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) NSMutableArray<NRMStatusRow *> *rows;
@property (nonatomic, assign) NSUInteger visibleRows;
@end

@implementation NRMStatusCell

+ (CGFloat)rowHeight {
    return MAX(32.0, NRMLine(NRMBodyFont()) + 6 + [NRMChip sizeForText:@"x"].height);
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    NSUInteger rows = MAX((NSUInteger)1, model.sims.count);
    return NRMPad + NRMLine(NRMHeadlineFont()) + 10 + rows * [self rowHeight] + (rows - 1) * 12 + NRMPad;
}

- (void)setupContent {
    self.headingLabel = NRMLabel(NRMHeadlineFont(), UIColor.labelColor, 1);
    [self.card addSubview:self.headingLabel];
    self.refreshButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.refreshButton setImage:[UIImage systemImageNamed:@"arrow.clockwise"] forState:UIControlStateNormal];
    [self.refreshButton addTarget:self action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];
    self.refreshButton.accessibilityLabel = NRMLocalized(@"Refresh");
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
        *color = UIColor.systemGreenColor;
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
    self.headingLabel.font = NRMHeadlineFont();
    self.headingLabel.text = NRMLocalized(@"Live status");
    if (!model.loaded || model.busy) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    NSArray<NRMSIM *> *sims = model.sims;
    while (self.rows.count < MAX((NSUInteger)1, sims.count)) {
        NRMStatusRow *row = [NRMStatusRow new];
        row.badge = NRMLabel(NRMChipFont(), UIColor.whiteColor, 1);
        row.badge.textAlignment = NSTextAlignmentCenter;
        row.badge.layer.cornerRadius = 7.0;
        row.badge.layer.cornerCurve = kCACornerCurveContinuous;
        row.badge.clipsToBounds = YES;
        row.name = NRMLabel(NRMBodyFont(), UIColor.labelColor, 1);
        row.dataChip = [NRMChip new];
        row.servingChip = [NRMChip new];
        row.policyChip = [NRMChip new];
        for (UIView *view in @[ row.badge, row.name, row.dataChip, row.servingChip, row.policyChip ]) {
            [self.card addSubview:view];
        }
        [self.rows addObject:row];
    }
    self.visibleRows = sims.count;
    for (NSUInteger i = 0; i < self.rows.count; i++) {
        NRMStatusRow *row = self.rows[i];
        BOOL visible = i < sims.count || (i == 0 && sims.count == 0);
        for (UIView *view in @[ row.badge, row.name, row.dataChip, row.servingChip, row.policyChip ]) {
            view.hidden = !visible;
        }
        if (!visible) continue;
        row.name.font = NRMBodyFont();
        row.badge.font = NRMChipFont();
        if (sims.count == 0) {
            row.badge.text = @"–";
            row.badge.backgroundColor = UIColor.systemGrayColor;
            row.name.text = model.loaded ? NRMLocalized(@"No SIM card found.") : NRMLocalized(@"Reading SIM information…");
            row.dataChip.hidden = row.servingChip.hidden = row.policyChip.hidden = YES;
            continue;
        }
        NRMSIM *sim = sims[i];
        BOOL current = (NSInteger)i == model.currentIndex;
        row.badge.text = [NSString stringWithFormat:@"%ld", (long)sim.slot];
        row.badge.backgroundColor = current ? UIColor.systemIndigoColor : UIColor.systemGray2Color;
        row.name.text = NRMSIMName(sim);
        row.dataChip.hidden = !sim.isDataSIM;
        [row.dataChip setText:NRMLocalized(@"Data") color:UIColor.systemGreenColor filled:NO];
        UIColor *servingColor = nil;
        NSString *serving = [self servingTextForSample:[model servingSampleForUUID:sim.uuid] color:&servingColor];
        [row.servingChip setText:serving color:servingColor filled:YES];
        [row.policyChip setText:[model statusTitleForSIM:sim] color:[model statusColorForSIM:sim] filled:NO];
        row.servingChip.hidden = !sim.present;
    }
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat titleHeight = NRMLine(self.headingLabel.font);
    self.headingLabel.frame = CGRectMake(NRMPad, NRMPad, width - 60, titleHeight);
    self.refreshButton.frame = CGRectMake(bounds.size.width - NRMPad - 32, NRMPad + (titleHeight - 32) / 2.0, 32, 32);
    self.spinner.center = CGPointMake(CGRectGetMinX(self.refreshButton.frame) - 18, CGRectGetMidY(self.refreshButton.frame));
    CGFloat y = NRMPad + titleHeight + 10;
    CGFloat rowHeight = [NRMStatusCell rowHeight];
    for (NRMStatusRow *row in self.rows) {
        if (row.name.hidden) continue;
        CGFloat badgeSize = 24.0;
        row.badge.frame = CGRectMake(NRMPad, y + 2, badgeSize, badgeSize);
        CGFloat x = NRMPad + badgeSize + 10;
        CGFloat nameLine = NRMLine(row.name.font);
        CGSize data = [NRMChip sizeForText:row.dataChip.label.text ?: @""];
        CGFloat nameWidth = MIN([row.name sizeThatFits:CGSizeMake(CGFLOAT_MAX, nameLine)].width,
            bounds.size.width - x - NRMPad - (row.dataChip.hidden ? 0 : data.width + 6));
        row.name.frame = CGRectMake(x, y, nameWidth, nameLine);
        row.dataChip.frame = CGRectMake(CGRectGetMaxX(row.name.frame) + 6, y + (nameLine - data.height) / 2.0, data.width, data.height);
        CGFloat chipY = y + nameLine + 6;
        CGSize serving = [NRMChip sizeForText:row.servingChip.label.text ?: @""];
        CGSize policy = [NRMChip sizeForText:row.policyChip.label.text ?: @""];
        CGFloat chipX = x;
        if (!row.servingChip.hidden) {
            row.servingChip.frame = CGRectMake(chipX, chipY, serving.width, serving.height);
            chipX += serving.width + 6;
        }
        row.policyChip.frame = CGRectMake(chipX, chipY, MIN(policy.width, bounds.size.width - chipX - NRMPad), policy.height);
        y += rowHeight + 12;
    }
}

@end

#pragma mark - Banner

@interface NRMBannerCell ()
@property (nonatomic, strong) UIImageView *symbol;
@property (nonatomic, strong) UILabel *message;
@end

@implementation NRMBannerCell

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    NSString *text = model.bannerText;
    if (text.length == 0) return 0.0;
    return MAX(24.0, NRMTextHeight(text, NRMFootnoteFont(), width - NRMPad * 2 - 34)) + 28.0;
}

- (void)setupContent {
    self.symbol = [UIImageView new];
    self.symbol.contentMode = UIViewContentModeScaleAspectFit;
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
    self.symbol.image = [UIImage systemImageNamed:model.bannerSymbol ?: @"info.circle.fill"];
    self.symbol.tintColor = color;
    self.card.backgroundColor = [color colorWithAlphaComponent:0.14];
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    self.symbol.frame = CGRectMake(NRMPad, 14, 22, 22);
    self.message.frame = CGRectMake(NRMPad + 34, 14, bounds.size.width - NRMPad * 2 - 34, bounds.size.height - 28);
}

@end

#pragma mark - Band grid

@interface NRMBandTile : UIControl
@property (nonatomic, assign) NSInteger band;
@property (nonatomic, strong) UILabel *bandLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIView *servingDot;
@end

@implementation NRMBandTile
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _bandLabel = NRMLabel(NRMHeadlineFont(), UIColor.labelColor, 1);
        _bandLabel.textAlignment = NSTextAlignmentCenter;
        _hintLabel = NRMLabel(NRMHintFont(), UIColor.secondaryLabelColor, 1);
        _hintLabel.textAlignment = NSTextAlignmentCenter;
        _hintLabel.adjustsFontSizeToFitWidth = YES;
        _hintLabel.minimumScaleFactor = 0.7;
        _servingDot = [UIView new];
        _servingDot.backgroundColor = UIColor.systemGreenColor;
        _servingDot.layer.cornerRadius = 4.0;
        for (UIView *view in @[ _bandLabel, _hintLabel, _servingDot ]) {
            view.userInteractionEnabled = NO;
            [self addSubview:view];
        }
        self.layer.cornerRadius = 12.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.6 : 1.0;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat line1 = NRMLine(self.bandLabel.font);
    CGFloat line2 = self.hintLabel.text.length ? NRMLine(self.hintLabel.font) : 0;
    CGFloat y = (self.bounds.size.height - line1 - line2) / 2.0;
    self.bandLabel.frame = CGRectMake(4, y, self.bounds.size.width - 8, line1);
    self.hintLabel.frame = CGRectMake(4, y + line1, self.bounds.size.width - 8, line2);
    self.servingDot.frame = CGRectMake(self.bounds.size.width - 13, 5, 8, 8);
}
@end

@interface NRMBandGridCell ()
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIButton *allButton;
@property (nonatomic, strong) UIButton *noneButton;
@property (nonatomic, strong) UILabel *noteLabel;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSMutableArray<NRMBandTile *> *tiles;
@property (nonatomic, copy) NSArray<NSNumber *> *domain;
@end

@implementation NRMBandGridCell

+ (NRMRAT)ratForKind:(NSString *)kind {
    return [kind isEqual:@"lte"] ? NRMRATLTE : NRMRATNR;
}

+ (CGFloat)tileHeight {
    return MAX(52.0, NRMLine(NRMHeadlineFont()) + NRMLine(NRMHintFont()) + 14.0);
}

+ (NSUInteger)columnsForWidth:(CGFloat)width {
    CGFloat inner = width - NRMPad * 2;
    NSUInteger columns = (NSUInteger)floor((inner + NRMTileSpacing) / (NRMTileMinWidth + NRMTileSpacing));
    return MAX((NSUInteger)3, MIN(columns, (NSUInteger)6));
}

+ (NSString *)noteForRAT:(NRMRAT)rat {
    return rat == NRMRATNR
        ? NRMLocalized(@"All selected = 5G untouched. None selected = 5G off for this SIM.")
        : NRMLocalized(@"All selected = LTE untouched. Keep at least one band.");
}

+ (CGFloat)headerHeight {
    return NRMLine(NRMTitleFont()) + 2 + NRMLine(NRMFootnoteFont());
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    NRMRAT rat = [self ratForKind:kind];
    NRMSIM *sim = model.currentSIM;
    NSArray *domain = rat == NRMRATNR ? sim.domainNR : sim.domainLTE;
    CGFloat height = NRMPad + [self headerHeight] + 14;
    if (domain.count == 0) {
        height += NRMTextHeight(NRMLocalized(@"No selectable band reported for this SIM."), NRMFootnoteFont(), width - NRMPad * 2);
    } else {
        NSUInteger columns = [self columnsForWidth:width];
        NSUInteger rows = (domain.count + columns - 1) / columns;
        height += rows * [self tileHeight] + (rows - 1) * NRMTileSpacing;
    }
    height += 12 + NRMTextHeight([self noteForRAT:rat], NRMFootnoteFont(), width - NRMPad * 2) + NRMPad;
    return height;
}

- (UIButton *)smallButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = NRMChipFont();
    button.backgroundColor = UIColor.tertiarySystemFillColor;
    button.layer.cornerRadius = 14.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.contentEdgeInsets = UIEdgeInsetsMake(5, 12, 5, 12);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)setupContent {
    self.headingLabel = NRMLabel(NRMTitleFont(), UIColor.labelColor, 1);
    self.countLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.noteLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 0);
    self.emptyLabel = NRMLabel(NRMFootnoteFont(), UIColor.tertiaryLabelColor, 0);
    self.allButton = [self smallButton:NRMLocalized(@"All") action:@selector(selectAllTapped)];
    self.noneButton = [self smallButton:NRMLocalized(@"None") action:@selector(selectNoneTapped)];
    for (UIView *view in @[ self.headingLabel, self.countLabel, self.noteLabel, self.emptyLabel, self.allButton, self.noneButton ]) {
        [self.card addSubview:view];
    }
    self.tiles = [NSMutableArray array];
}

- (NRMRAT)rat {
    return [NRMBandGridCell ratForKind:self.kind];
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
    NRMRAT rat = self.rat;
    NRMSIM *sim = model.currentSIM;
    UIColor *accent = NRMAccentForRAT(rat);
    self.domain = (rat == NRMRATNR ? sim.domainNR : sim.domainLTE) ?: @[];
    NSSet *draft = [model draftForRAT:rat];
    BOOL editable = sim.present && sim.writable && !model.busy && sim.policy != NRMPolicyStateNeedsRecovery && !sim.readError;

    self.headingLabel.font = NRMTitleFont();
    self.countLabel.font = NRMFootnoteFont();
    self.noteLabel.font = NRMFootnoteFont();
    self.emptyLabel.font = NRMFootnoteFont();
    self.headingLabel.text = rat == NRMRATNR ? @"5G NR" : @"4G LTE";
    self.headingLabel.textColor = accent;
    NSUInteger selected = 0;
    for (NSNumber *band in self.domain) selected += [draft containsObject:band] ? 1 : 0;
    self.countLabel.text = [NSString stringWithFormat:NRMLocalized(@"%lu of %lu selected"),
        (unsigned long)selected, (unsigned long)self.domain.count];
    self.noteLabel.text = [NRMBandGridCell noteForRAT:rat];
    self.emptyLabel.text = NRMLocalized(@"No selectable band reported for this SIM.");
    self.emptyLabel.hidden = self.domain.count > 0;
    self.allButton.enabled = editable && selected < self.domain.count;
    self.noneButton.enabled = editable && selected > 0;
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
        const char *hint = NRMBandHint(rat, (int)band);
        tile.band = band;
        tile.bandLabel.font = NRMHeadlineFont();
        tile.hintLabel.font = NRMHintFont();
        tile.bandLabel.text = [NSString stringWithFormat:rat == NRMRATNR ? @"n%ld" : @"B%ld", (long)band];
        tile.hintLabel.text = hint ? [NSString stringWithUTF8String:hint] : nil;
        tile.backgroundColor = on ? accent : UIColor.tertiarySystemFillColor;
        tile.bandLabel.textColor = on ? UIColor.whiteColor : UIColor.secondaryLabelColor;
        tile.hintLabel.textColor = on ? [UIColor.whiteColor colorWithAlphaComponent:0.85] : UIColor.tertiaryLabelColor;
        tile.servingDot.hidden = servingBand != band;
        tile.servingDot.layer.borderWidth = on ? 1.5 : 0;
        tile.servingDot.layer.borderColor = UIColor.whiteColor.CGColor;
        tile.enabled = editable;
        tile.alpha = editable ? 1.0 : 0.55;
        tile.selected = on;
        tile.accessibilityLabel = [NSString stringWithFormat:@"%@%@%@", tile.bandLabel.text,
            tile.hintLabel.text ? [@" " stringByAppendingString:tile.hintLabel.text] : @"",
            servingBand == band ? [@", " stringByAppendingString:NRMLocalized(@"in use")] : @""];
        tile.accessibilityValue = on ? NRMLocalized(@"Selected") : NRMLocalized(@"Not selected");
        [tile setNeedsLayout];
    }
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat titleLine = NRMLine(self.headingLabel.font);
    CGFloat countLine = NRMLine(self.countLabel.font);
    [self.allButton sizeToFit];
    [self.noneButton sizeToFit];
    CGFloat buttonHeight = MAX(28.0, self.noneButton.bounds.size.height);
    CGFloat right = bounds.size.width - NRMPad;
    self.noneButton.frame = CGRectMake(right - self.noneButton.bounds.size.width, NRMPad, self.noneButton.bounds.size.width, buttonHeight);
    self.allButton.frame = CGRectMake(CGRectGetMinX(self.noneButton.frame) - 8 - self.allButton.bounds.size.width, NRMPad,
        self.allButton.bounds.size.width, buttonHeight);
    CGFloat labelWidth = CGRectGetMinX(self.allButton.frame) - NRMPad - 8;
    self.headingLabel.frame = CGRectMake(NRMPad, NRMPad, labelWidth, titleLine);
    self.countLabel.frame = CGRectMake(NRMPad, NRMPad + titleLine + 2, labelWidth, countLine);
    CGFloat y = NRMPad + [NRMBandGridCell headerHeight] + 14;
    if (self.domain.count == 0) {
        CGFloat h = NRMTextHeight(self.emptyLabel.text, self.emptyLabel.font, width);
        self.emptyLabel.frame = CGRectMake(NRMPad, y, width, h);
        y += h;
    } else {
        NSUInteger columns = [NRMBandGridCell columnsForWidth:bounds.size.width];
        CGFloat tileWidth = floor((width - (columns - 1) * NRMTileSpacing) / columns);
        CGFloat tileHeight = [NRMBandGridCell tileHeight];
        NSUInteger index = 0;
        for (NRMBandTile *tile in self.tiles) {
            if (tile.hidden) continue;
            NSUInteger row = index / columns, column = index % columns;
            tile.frame = CGRectMake(NRMPad + column * (tileWidth + NRMTileSpacing),
                y + row * (tileHeight + NRMTileSpacing), tileWidth, tileHeight);
            index++;
        }
        NSUInteger rows = (index + columns - 1) / columns;
        y += rows * tileHeight + (rows - 1) * NRMTileSpacing;
    }
    y += 12;
    CGFloat noteHeight = NRMTextHeight(self.noteLabel.text, self.noteLabel.font, width);
    self.noteLabel.frame = CGRectMake(NRMPad, y, width, noteHeight);
}

@end

#pragma mark - Action bar

@interface NRMActionCell ()
@property (nonatomic, strong) UILabel *summary;
@property (nonatomic, strong) UIView *dot;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) UIButton *restoreButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation NRMActionCell

+ (CGFloat)buttonHeight {
    return MAX(50.0, NRMLine(NRMHeadlineFont()) + 24.0);
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    return NRMPad + NRMLine(NRMFootnoteFont()) + 12 + [self buttonHeight] + 10 + MAX(44.0, NRMLine(NRMBodyFont()) + 20) + NRMPad;
}

- (void)setupContent {
    self.summary = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.dot = [UIView new];
    self.dot.layer.cornerRadius = 4.0;
    self.applyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.applyButton.layer.cornerRadius = 14.0;
    self.applyButton.layer.cornerCurve = kCACornerCurveContinuous;
    [self.applyButton addTarget:self action:@selector(applyTapped) forControlEvents:UIControlEventTouchUpInside];
    self.restoreButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.restoreButton.layer.cornerRadius = 12.0;
    self.restoreButton.layer.cornerCurve = kCACornerCurveContinuous;
    [self.restoreButton addTarget:self action:@selector(restoreTapped) forControlEvents:UIControlEventTouchUpInside];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.color = UIColor.whiteColor;
    self.spinner.hidesWhenStopped = YES;
    for (UIView *view in @[ self.summary, self.dot, self.applyButton, self.restoreButton ]) {
        [self.card addSubview:view];
    }
    [self.applyButton addSubview:self.spinner];
}

- (void)applyTapped {
    [self.model applyTapped];
}

- (void)restoreTapped {
    [self.model restoreTapped];
}

- (void)reloadFromModel {
    id<NRMPageModel> model = self.model;
    NRMSIM *sim = model.currentSIM;
    BOOL changes = model.hasUnappliedChanges;
    BOOL usable = sim.present && sim.writable && !sim.readError;
    BOOL canApply = usable && changes && !model.busy && sim.policy != NRMPolicyStateNeedsRecovery;
    BOOL canRestore = sim && !model.busy && sim.writable &&
        (sim.hasBaseline || sim.policy != NRMPolicyStateDefault || sim.selectedNR || sim.selectedLTE);

    self.summary.font = NRMFootnoteFont();
    if (model.busy) {
        self.summary.text = NRMLocalized(@"Writing and verifying…");
        self.dot.backgroundColor = UIColor.systemBlueColor;
    } else if (changes) {
        self.summary.text = NRMLocalized(@"Unapplied changes");
        self.dot.backgroundColor = UIColor.systemOrangeColor;
    } else if (sim.policy == NRMPolicyStateRestricted || sim.policy == NRMPolicyStateProbation) {
        self.summary.text = NRMLocalized(@"Your selection is in force");
        self.dot.backgroundColor = UIColor.systemGreenColor;
    } else {
        self.summary.text = NRMLocalized(@"Using the system band table");
        self.dot.backgroundColor = UIColor.systemGrayColor;
    }

    UIFont *headline = NRMHeadlineFont();
    NSAttributedString *applyTitle = [[NSAttributedString alloc] initWithString:NRMLocalized(@"Apply")
        attributes:@{ NSFontAttributeName: headline,
                      NSForegroundColorAttributeName: canApply ? UIColor.whiteColor : UIColor.tertiaryLabelColor }];
    [self.applyButton setAttributedTitle:applyTitle forState:UIControlStateNormal];
    [self.applyButton setAttributedTitle:applyTitle forState:UIControlStateDisabled];
    self.applyButton.backgroundColor = canApply ? UIColor.systemIndigoColor : UIColor.tertiarySystemFillColor;
    self.applyButton.enabled = canApply;
    if (model.busy) [self.spinner startAnimating]; else [self.spinner stopAnimating];

    NSAttributedString *restoreTitle = [[NSAttributedString alloc] initWithString:NRMLocalized(@"Restore default")
        attributes:@{ NSFontAttributeName: NRMBodyFont(),
                      NSForegroundColorAttributeName: canRestore ? UIColor.systemRedColor : UIColor.tertiaryLabelColor }];
    [self.restoreButton setAttributedTitle:restoreTitle forState:UIControlStateNormal];
    [self.restoreButton setAttributedTitle:restoreTitle forState:UIControlStateDisabled];
    self.restoreButton.backgroundColor = canRestore ? [UIColor.systemRedColor colorWithAlphaComponent:0.12] : UIColor.clearColor;
    self.restoreButton.enabled = canRestore;
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat line = NRMLine(self.summary.font);
    self.dot.frame = CGRectMake(NRMPad, NRMPad + (line - 8) / 2.0, 8, 8);
    self.summary.frame = CGRectMake(NRMPad + 14, NRMPad, width - 14, line);
    CGFloat y = NRMPad + line + 12;
    CGFloat applyHeight = [NRMActionCell buttonHeight];
    self.applyButton.frame = CGRectMake(NRMPad, y, width, applyHeight);
    self.spinner.center = CGPointMake(width - 28, applyHeight / 2.0);
    y += applyHeight + 10;
    self.restoreButton.frame = CGRectMake(NRMPad, y, width, MAX(44.0, NRMLine(NRMBodyFont()) + 20));
}

@end

#pragma mark - About

@interface NRMAboutCell ()
@property (nonatomic, strong) UILabel *headingLabel;
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UIButton *linkButton;
@property (nonatomic, strong) UILabel *noteLabel;
@end

@implementation NRMAboutCell

+ (NSString *)note {
    return NRMLocalized(@"NR Manager only narrows the bands iOS already enables; it never adds one. Each SIM's original table is saved on the first apply and can be restored at any time; uninstalling restores it too.");
}

+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model {
    return NRMPad + NRMLine(NRMHeadlineFont()) + 10 + MAX(32.0, NRMLine(NRMBodyFont()) + 8) + 8 +
        NRMTextHeight([self note], NRMFootnoteFont(), width - NRMPad * 2) + NRMPad;
}

- (void)setupContent {
    self.headingLabel = NRMLabel(NRMHeadlineFont(), UIColor.labelColor, 1);
    self.versionLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 1);
    self.versionLabel.textAlignment = NSTextAlignmentRight;
    self.noteLabel = NRMLabel(NRMFootnoteFont(), UIColor.secondaryLabelColor, 0);
    self.linkButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.linkButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [self.linkButton setImage:[UIImage systemImageNamed:@"chevron.left.forwardslash.chevron.right"] forState:UIControlStateNormal];
    self.linkButton.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 8);
    self.linkButton.titleEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 0);
    [self.linkButton addTarget:self action:@selector(openLink) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *view in @[ self.headingLabel, self.versionLabel, self.noteLabel, self.linkButton ]) {
        [self.card addSubview:view];
    }
}

- (void)openLink {
    [self.model openRepository];
}

- (void)reloadFromModel {
    self.headingLabel.font = NRMHeadlineFont();
    self.versionLabel.font = NRMFootnoteFont();
    self.noteLabel.font = NRMFootnoteFont();
    self.headingLabel.text = NRMLocalized(@"About");
    self.versionLabel.text = [NSString stringWithFormat:NRMLocalized(@"Version %@"), @NRM_VERSION];
    self.noteLabel.text = [NRMAboutCell note];
    self.linkButton.titleLabel.font = NRMBodyFont();
    [self.linkButton setTitle:@"github.com/doimty/NRManager" forState:UIControlStateNormal];
    [super reloadFromModel];
}

- (void)layoutCardContent:(CGRect)bounds {
    CGFloat width = bounds.size.width - NRMPad * 2;
    CGFloat line = NRMLine(self.headingLabel.font);
    self.headingLabel.frame = CGRectMake(NRMPad, NRMPad, width / 2, line);
    self.versionLabel.frame = CGRectMake(NRMPad + width / 2, NRMPad, width / 2, line);
    CGFloat y = NRMPad + line + 10;
    CGFloat linkHeight = MAX(32.0, NRMLine(NRMBodyFont()) + 8);
    self.linkButton.frame = CGRectMake(NRMPad, y, width, linkHeight);
    y += linkHeight + 8;
    self.noteLabel.frame = CGRectMake(NRMPad, y, width, NRMTextHeight(self.noteLabel.text, self.noteLabel.font, width));
}

@end
