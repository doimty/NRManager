// Control Center tile: cellular data SIM (SIM 1 / SIM 2), as a menu module.
//
// Collapsed (1x1): a SIM-card glyph with the data SIM's number cut out of it.
// SIM 1 draws unlit (white); SIM 2 draws lit (orange, the band tile's colour).
// A tap switches between the two SIMs at once.
//
// Long press opens the system menu, "Cellular Data", one row per SIM: the
// SIM's own name as title and its network as subtitle ("5G n78", "4G B3").
// The data SIM is checked. Tapping the other row switches to it; the row shows
// "Switching…" until the data line moves, and the menu stays open.
//
// State comes from public CTTelephonyNetworkInfo.dataServiceIdentifier and its
// delegate. SIM names and networks are read off the main thread and cached,
// so the menu opens with what was last read and refreshes in place. The switch
// is one asynchronous CoreTelephonyClient call on a background queue
// (setActiveUserDataSelection:completion:, verified on iOS 15.1.1), bounded by
// a timeout. A failure never shows an alert (unreliable in Control Center's
// window): the haptic says it failed and the row's subtitle names the reason
// for a few seconds.

#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import "../include/NRManagerControlCenterUIKitPrivate.h"
#import "../Shared/NRMPaths.h"
#import "../Shared/NRMServing.h"
#import "../Shared/NRMTelephony.h"

static NSString *const NRMDataSelectionSelector = @"setActiveUserDataSelection:completion:";
static const NSTimeInterval NRMSwitchTimeout = 3.0;   // the call itself (3 ms on device)
static const NSTimeInterval NRMConfirmGrace = 4.0;    // data line moving after the call
static const NSTimeInterval NRMPendingDimDelay = 0.25; // most switches finish before this
static const NSTimeInterval NRMFailureShown = 3.0;

static UIColor *NRMDataTileAccent(void) {
    return [UIColor colorWithRed:1.00 green:0.58 blue:0.00 alpha:1.0]; // systemOrange, as the band tile
}

static BOOL NRMPrefersChinese(void) {
    NSString *language = NSLocale.preferredLanguages.firstObject ?: @"";
    return [language hasPrefix:@"zh"];
}

static NSString *NRMLocalized(NSString *zh, NSString *en) {
    return NRMPrefersChinese() ? zh : en;
}

static NSString *NRMSlotIdentifier(NSInteger slot) {
    return [NSString stringWithFormat:@"slot%ld", (long)slot];
}

static NSInteger NRMSlotFromIdentifier(id identifier) {
    if (![identifier isKindOfClass:NSString.class] || ![identifier hasPrefix:@"slot"]) return 0;
    NSInteger slot = [[identifier substringFromIndex:4] integerValue];
    return (slot == 1 || slot == 2) ? slot : 0;
}

// SIM outline (top-right corner cut) with the number knocked out. Template
// image: Control Center tints it with glyphColor / selectedGlyphColor.
// The system cellular-data antenna with the slot number in a badge at the
// bottom right (the badge is separated from the antenna by a cut-out ring).
static UIImage *NRMSimGlyph(NSString *mark) {
    CGSize size = CGSizeMake(38, 34);
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:25 weight:UIImageSymbolWeightSemibold];
    UIImage *antenna = [[UIImage systemImageNamed:@"antenna.radiowaves.left.and.right" withConfiguration:config] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        if (antenna) {
            CGSize a = antenna.size;
            [antenna drawInRect:CGRectMake((size.width - a.width) / 2.0, (size.height - a.height) / 2.0 - 1, a.width, a.height)];
        }
        if (!mark.length) return;
        CGFloat r = 8.0, gap = 2.0;
        CGPoint c = CGPointMake(size.width - r, size.height - r);
        CGContextSetBlendMode(cg, kCGBlendModeClear);
        CGContextFillEllipseInRect(cg, CGRectMake(c.x - r - gap, c.y - r - gap, 2 * (r + gap), 2 * (r + gap)));
        CGContextSetBlendMode(cg, kCGBlendModeNormal);
        [UIColor.whiteColor setFill];
        CGContextFillEllipseInRect(cg, CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r));
        NSDictionary *attributes = @{
            NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: UIColor.whiteColor,
        };
        CGSize text = [mark sizeWithAttributes:attributes];
        CGContextSetBlendMode(cg, kCGBlendModeDestinationOut);
        [mark drawAtPoint:CGPointMake(c.x - text.width / 2.0, c.y - text.height / 2.0) withAttributes:attributes];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static NSString *NRMNetworkText(NSDictionary *sample) {
    NSString *rat = sample[@"rat"];
    NSString *generation = [rat isEqual:@"NR"] ? @"5G" : ([rat isEqual:@"LTE"] ? @"4G" : nil);
    if (!generation) {
        if ([rat isEqual:@"none"] || [sample[@"registered"] isEqual:@NO]) return NRMLocalized(@"无服务", @"No service");
        return nil;
    }
    NSString *band = NRMServingBandText(sample);
    return band ? [NSString stringWithFormat:@"%@ %@", generation, band] : generation;
}

// The SIM's own name (Settings > Cellular label), then the carrier, then "SIM n".
static NSString *NRMSimName(NRMSubscription *subscription) {
    id label = nil;
    @try {
        label = [subscription.context valueForKey:@"label"];
    } @catch (__unused NSException *exception) {
        label = nil;
    }
    if ([label isKindOfClass:NSString.class] && [label length]) return label;
    if (subscription.carrierName.length) return subscription.carrierName;
    return [NSString stringWithFormat:NRMLocalized(@"卡 %ld", @"SIM %ld"), (long)subscription.slot];
}

static BOOL NRMDataHasAsyncABI(id client, SEL selector) {
    if (![client respondsToSelector:selector]) return NO;
    NSMethodSignature *signature = [client methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 4) return NO;
    const char *ret = signature.methodReturnType;
    const char *arg = [signature getArgumentTypeAtIndex:2];
    const char *block = [signature getArgumentTypeAtIndex:3];
    return ret && ret[0] == 'v' && arg && arg[0] == '@' && block && block[0] == '@' && block[1] == '?';
}

static NSError *NRMDataError(NSString *reason) {
    return [NSError errorWithDomain:@"com.doimty.nrmanager.datasim" code:1
        userInfo:@{ NSLocalizedDescriptionKey: reason ?: NRMLocalized(@"切换失败", @"Switch failed") }];
}

// Background queue only. The error's description is user-facing.
static NSError *NRMSetDataSlotSync(NSInteger slot) {
    long long started = NRMNowMilliseconds();
    NSString *failure = nil;
    NRMSubscription *target = nil;
    for (NRMSubscription *subscription in NRMListSubscriptions(&failure) ?: @[]) {
        if (subscription.slot == slot) target = subscription;
    }
    if (!target || !target.present) {
        NRMLog(@"datasim: slot %ld absent (%@)", (long)slot, failure ?: @"-");
        return NRMDataError(NRMLocalized(@"未插卡", @"No SIM"));
    }
    if (!target.good || !target.context) {
        NRMLog(@"datasim: slot %ld unusable good=%d", (long)slot, target.good);
        return NRMDataError(NRMLocalized(@"卡不可用", @"SIM unavailable"));
    }
    if (target.isDataSIM) return nil;
    id client = NRMTelephonyClient(&failure);
    SEL selector = NSSelectorFromString(NRMDataSelectionSelector);
    if (!client || !NRMDataHasAsyncABI(client, selector)) {
        NRMLog(@"datasim: no usable %@ (%@)", NRMDataSelectionSelector, failure ?: @"ABI mismatch");
        return NRMDataError(NRMLocalized(@"系统接口不兼容", @"Unsupported system"));
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *result = nil;
    @try {
        ((void (*)(id, SEL, id, void (^)(NSError *)))objc_msgSend)(client, selector, target.context,
            ^(NSError *error) {
                result = error;
                dispatch_semaphore_signal(done);
            });
    } @catch (NSException *exception) {
        NRMLog(@"datasim: %@ raised %@: %@", NRMDataSelectionSelector, exception.name, exception.reason);
        return NRMDataError(NRMLocalized(@"系统接口不兼容", @"Unsupported system"));
    }
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMSwitchTimeout * NSEC_PER_SEC))) != 0) {
        NRMLog(@"datasim: %@ timed out after %.0fs", NRMDataSelectionSelector, NRMSwitchTimeout);
        return NRMDataError(NRMLocalized(@"切换超时", @"Timed out"));
    }
    NRMLog(@"datasim: switch to slot %ld returned in %lld ms error=%@", (long)slot,
        NRMNowMilliseconds() - started, result);
    return result ? NRMDataError(NRMLocalized(@"切换失败", @"Switch failed")) : nil;
}

@interface CCNRMDataSIMViewController : CCUIMenuModuleViewController <CTTelephonyNetworkInfoDelegate>
@property (nonatomic, strong) CTTelephonyNetworkInfo *networkInfo;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) NSInteger pendingSlot;      // 0 = idle
@property (nonatomic, assign) long long pendingSince;
@property (nonatomic, assign) BOOL pendingDimmed;
@property (nonatomic, assign) NSUInteger switchToken;
@property (nonatomic, copy) NSArray<NSDictionary *> *cards; // slot, name, usable; ordered by slot
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *networks; // slot -> "5G n78"
@property (nonatomic, assign) NSInteger failedSlot;
@property (nonatomic, copy) NSString *failureText;
@property (nonatomic, copy) NSString *glyphKey;
@property (nonatomic, assign) BOOL nrmExpanded;
@end

@implementation CCNRMDataSIMViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _queue = dispatch_queue_create("com.doimty.nrmanager.datasim", DISPATCH_QUEUE_SERIAL);
        _cards = @[];
        _networks = @{};
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(servingDidUpdate:)
            name:NRMServingDidUpdateNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NRMLocalized(@"蜂窝数据", @"Cellular Data");
    self.indentation = 2;
    self.useTrailingCheckmarkLayout = YES;
    self.shouldProvideOwnPlatter = YES;
    self.networkInfo = [[CTTelephonyNetworkInfo alloc] init];
    self.networkInfo.delegate = self;
    __weak typeof(self) weakSelf = self;
    self.networkInfo.serviceSubscriberCellularProvidersDidUpdateNotifier = ^(NSString *service) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf reloadCards]; });
    };
    [self forceWhiteHeaderTitle];
    [self reloadCards];
    [self render];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self forceWhiteHeaderTitle];
    [self render];
}

- (void)controlCenterWillPresent {
    [self render];
    [self reloadCards];
    [self refreshNetworks];
}

- (BOOL)shouldBeginTransitionToExpandedContentModule {
    return YES;
}

- (void)willTransitionToExpandedContentMode:(BOOL)expanded {
    [super willTransitionToExpandedContentMode:expanded];
    self.nrmExpanded = expanded;
    if (expanded) {
        [self rebuildMenuItems];
        [self reloadCards];
        [self refreshNetworks];
    }
    [self forceWhiteHeaderTitle];
}

- (BOOL)_canShowWhileLocked {
    return YES;
}

#pragma mark - Data

- (NSInteger)currentDataSlot {
    NSString *service = self.networkInfo.dataServiceIdentifier;
    for (NSInteger slot = 1; slot <= 2; slot++) {
        if ([service isEqualToString:NRMServiceKeyForSlot(slot)]) return slot;
    }
    return 0;
}

- (BOOL)switchable {
    NSInteger usable = 0;
    for (NSDictionary *card in self.cards) usable += [card[@"usable"] boolValue];
    return usable >= 2;
}

- (void)reloadCards {
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        NSMutableArray *cards = [NSMutableArray array];
        for (NRMSubscription *subscription in NRMListSubscriptions(NULL) ?: @[]) {
            if (subscription.slot != 1 && subscription.slot != 2) continue;
            [cards addObject:@{
                @"slot": @(subscription.slot),
                @"name": NRMSimName(subscription),
                @"usable": @(subscription.present && subscription.good && subscription.context != nil),
                @"present": @(subscription.present),
            }];
        }
        [cards sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"slot" ascending:YES] ]];
        dispatch_async(dispatch_get_main_queue(), ^{
            CCNRMDataSIMViewController *strongSelf = weakSelf;
            if (!strongSelf || [cards isEqualToArray:strongSelf.cards]) return;
            strongSelf.cards = cards;
            [strongSelf render];
            [strongSelf menuContentChanged];
        });
    });
}

- (void)refreshNetworks {
    [[NRMServing shared] refreshWithOptions:NRMSampleAllSIMs | NRMSampleNoMeasure timeout:1.5
                                     reason:@"datasim" completion:nil];
}

- (void)servingDidUpdate:(NSNotification *)notification {
    NSMutableDictionary *networks = [NSMutableDictionary dictionary];
    for (NSDictionary *sample in [NRMServing shared].samples) {
        NSString *text = NRMNetworkText(sample);
        if (text && [sample[@"slot"] integerValue] > 0) networks[sample[@"slot"]] = text;
    }
    if ([networks isEqualToDictionary:self.networks]) return;
    self.networks = networks;
    [self menuContentChanged];
}

- (void)dataServiceIdentifierDidChange:(NSString *)identifier {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSInteger slot = [self currentDataSlot];
        NRMLog(@"datasim: data service -> slot %ld pending=%ld after %lld ms", (long)slot, (long)self.pendingSlot,
            self.pendingSince ? NRMNowMilliseconds() - self.pendingSince : 0);
        if (self.pendingSlot && slot == self.pendingSlot) {
            [self endPending];
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
            [self refreshNetworks];
        }
        [self render];
        [self syncMenuSelection];
    });
}

#pragma mark - Switching

- (void)switchToSlot:(NSInteger)target {
    NSInteger from = [self currentDataSlot];
    NRMLog(@"datasim: switch %ld -> %ld pending=%ld switchable=%d", (long)from, (long)target,
        (long)self.pendingSlot, [self switchable]);
    if (target == from) return;
    if (self.pendingSlot || from == 0 || ![self switchable]) {
        NSString *reason = nil;
        for (NSDictionary *card in self.cards) {
            if ([card[@"slot"] integerValue] == target && ![card[@"usable"] boolValue]) {
                reason = [card[@"present"] boolValue] ? NRMLocalized(@"卡不可用", @"SIM unavailable")
                                                      : NRMLocalized(@"未插卡", @"No SIM");
            }
        }
        if (!self.pendingSlot) [self showFailure:reason forSlot:target];
        else [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
        return;
    }
    NSUInteger token = ++self.switchToken;
    self.pendingSlot = target;
    self.pendingSince = NRMNowMilliseconds();
    self.pendingDimmed = NO;
    self.failedSlot = 0;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self render];
    [self syncMenuSelection];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMPendingDimDelay * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            if (self.switchToken != token || !self.pendingSlot) return;
            self.pendingDimmed = YES;
            [self render];
        });
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        NSError *error = NRMSetDataSlotSync(target);
        dispatch_async(dispatch_get_main_queue(), ^{
            CCNRMDataSIMViewController *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.switchToken != token || strongSelf.pendingSlot != target) return;
            if (error) {
                [strongSelf endPending];
                [strongSelf showFailure:error.localizedDescription forSlot:target];
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMConfirmGrace * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                    if (strongSelf.switchToken != token || strongSelf.pendingSlot != target) return;
                    NRMLog(@"datasim: data line still on slot %ld after %.0fs", (long)[strongSelf currentDataSlot],
                        NRMConfirmGrace);
                    [strongSelf endPending];
                    [strongSelf showFailure:NRMLocalized(@"切换超时", @"Timed out") forSlot:target];
                });
        });
    });
}

- (void)endPending {
    self.pendingSlot = 0;
    self.pendingSince = 0;
    self.pendingDimmed = NO;
}

- (void)showFailure:(NSString *)reason forSlot:(NSInteger)slot {
    NRMLog(@"datasim: switch to slot %ld failed: %@", (long)slot, reason ?: @"-");
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
    self.failedSlot = slot;
    self.failureText = reason ?: NRMLocalized(@"切换失败", @"Switch failed");
    [self render];
    [self syncMenuSelection];
    NSUInteger token = self.switchToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMFailureShown * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            if (self.failedSlot != slot || self.switchToken != token) return;
            self.failedSlot = 0;
            self.failureText = nil;
            [self syncMenuSelection];
        });
}

// Collapsed tap: the other SIM, at once. super flips `selected`; render puts
// the real state back.
- (void)buttonTapped:(id)button forEvent:(UIEvent *)event {
    NSInteger from = [self currentDataSlot];
    [self switchToSlot:from == 1 ? 2 : 1];
    [super buttonTapped:button forEvent:event];
    self.glyphKey = nil;
    [self render];
}

// Menu row tap.
- (void)_handleActionTapped:(CCUIMenuModuleItemView *)view {
    NSInteger slot = 0;
    if ([view isKindOfClass:NSClassFromString(@"CCUIMenuModuleItemView")]) {
        id item = view.menuItem;
        if ([item respondsToSelector:@selector(identifier)]) slot = NRMSlotFromIdentifier([item identifier]);
    }
    if (!slot) {
        [super _handleActionTapped:view];
        return;
    }
    [self switchToSlot:slot];
    [super _handleActionTapped:view];
    [self syncMenuSelection];
}

#pragma mark - Collapsed glyph

- (void)render {
    if (!self.isViewLoaded) return;
    NSInteger current = [self currentDataSlot];
    NSInteger slot = self.pendingSlot ?: current;
    BOOL lit = slot == 2;
    BOOL dim = self.pendingDimmed || (slot != 0 && ![self switchable] && self.cards.count > 0);
    if (self.selected != lit) self.selected = lit;
    NSString *key = [NSString stringWithFormat:@"%ld|%d|%d", (long)slot, lit, dim];
    if ([key isEqualToString:self.glyphKey]) return;
    NRMLog(@"datasim: glyph %@ -> %@", self.glyphKey ?: @"(none)", key);
    self.glyphKey = key;
    CGFloat alpha = dim ? 0.45 : 1.0;
    UIColor *white = [UIColor.whiteColor colorWithAlphaComponent:alpha];
    UIColor *accent = [NRMDataTileAccent() colorWithAlphaComponent:alpha];
    [UIView performWithoutAnimation:^{
        self.glyphImage = NRMSimGlyph(slot > 0 ? [NSString stringWithFormat:@"%ld", (long)slot] : nil);
        self.glyphColor = white;
        self.selectedGlyphColor = accent;
        CCUIButtonModuleView *buttonView = [self respondsToSelector:@selector(buttonView)] ? self.buttonView : nil;
        if ([buttonView isKindOfClass:NSClassFromString(@"CCUIButtonModuleView")]) {
            buttonView.glyphColor = white;
            buttonView.selectedGlyphColor = accent;
            if ([buttonView respondsToSelector:@selector(_updateForStateChange)]) [buttonView _updateForStateChange];
        }
    }];
}

#pragma mark - Menu

- (void)forceWhiteHeaderTitle {
    id titleLabel = nil;
    @try {
        titleLabel = [self valueForKey:@"_titleLabel"];
    } @catch (__unused NSException *exception) {
        titleLabel = nil;
    }
    if ([titleLabel isKindOfClass:UILabel.class]) ((UILabel *)titleLabel).textColor = UIColor.whiteColor;
}

- (NSArray *)menuItemViews {
    id views = nil;
    @try {
        views = [self valueForKey:@"_menuItemsViews"];
    } @catch (__unused NSException *exception) {
        views = nil;
    }
    if ([views isKindOfClass:NSArray.class] && [views count]) return views;
    id container = nil;
    @try {
        container = [self valueForKey:@"_menuItemsContainer"];
    } @catch (__unused NSException *exception) {
        container = nil;
    }
    return [container isKindOfClass:UIStackView.class] ? ((UIStackView *)container).arrangedSubviews : @[];
}

- (NSString *)subtitleForSlot:(NSInteger)slot usable:(BOOL)usable present:(BOOL)present {
    if (slot == self.failedSlot && self.failureText) return self.failureText;
    if (slot == self.pendingSlot) return NRMLocalized(@"正在切换…", @"Switching…");
    if (!present) return NRMLocalized(@"未插卡", @"No SIM");
    if (!usable) return NRMLocalized(@"卡不可用", @"SIM unavailable");
    return self.networks[@(slot)] ?: @" ";
}

- (NSArray<NSDictionary *> *)menuRows {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *card in self.cards) {
        NSInteger slot = [card[@"slot"] integerValue];
        [rows addObject:@{
            @"id": NRMSlotIdentifier(slot),
            @"title": card[@"name"] ?: @"",
            @"subtitle": [self subtitleForSlot:slot usable:[card[@"usable"] boolValue]
                                       present:[card[@"present"] boolValue]],
        }];
    }
    return rows;
}

- (void)rebuildMenuItems {
    Class itemClass = NSClassFromString(@"CCUIMenuModuleItem");
    if (!itemClass) return;
    NSInteger checked = self.pendingSlot ?: [self currentDataSlot];
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *row in [self menuRows]) {
        CCUIMenuModuleItem *item = [(CCUIMenuModuleItem *)[itemClass alloc] initWithTitle:row[@"title"] identifier:row[@"id"] handler:nil];
        item.subtitle = row[@"subtitle"];
        item.selected = NRMSlotFromIdentifier(row[@"id"]) == checked;
        [items addObject:item];
    }
    self.menuItems = items;
    [self syncMenuSelection];
}

// Names or the set of SIMs changed: rebuild. Only subtitles changed: write them
// in place (setMenuItems rebuilds every row view, which flickers).
- (void)menuContentChanged {
    if (!self.nrmExpanded) return;
    NSArray *views = [self menuItemViews];
    NSArray *rows = [self menuRows];
    BOOL sameRows = views.count == rows.count;
    for (NSUInteger i = 0; sameRows && i < rows.count; i++) {
        id view = views[i];
        CCUIMenuModuleItem *item = [view respondsToSelector:@selector(menuItem)] ? [view menuItem] : nil;
        sameRows = [item.identifier isEqual:rows[i][@"id"]] && [item.title isEqual:rows[i][@"title"]];
    }
    if (!sameRows) {
        [self rebuildMenuItems];
        return;
    }
    [self syncMenuSelection];
}

- (void)syncMenuSelection {
    if (!self.isViewLoaded) return;
    NSInteger checked = self.pendingSlot ?: [self currentDataSlot];
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    for (NSDictionary *row in [self menuRows]) byID[row[@"id"]] = row;
    for (id view in [self menuItemViews]) {
        if (![view isKindOfClass:NSClassFromString(@"CCUIMenuModuleItemView")]) continue;
        CCUIMenuModuleItemView *itemView = view;
        CCUIMenuModuleItem *item = itemView.menuItem;
        NSInteger slot = NRMSlotFromIdentifier(item.identifier);
        if (!slot) continue;
        BOOL selected = slot == checked;
        item.selected = selected;
        item.busy = slot == self.pendingSlot;
        if (!selected && !item.busy) itemView.trailingView = nil;
        NSString *subtitle = byID[item.identifier][@"subtitle"];
        if (subtitle && ![subtitle isEqualToString:item.subtitle]) item.subtitle = subtitle;
        id label = nil;
        @try {
            label = [itemView valueForKey:@"_subtitleLabel"];
        } @catch (__unused NSException *exception) {
            label = nil;
        }
        if ([label isKindOfClass:UILabel.class]) {
            UILabel *subtitleLabel = label;
            if (subtitle && ![subtitleLabel.text isEqualToString:subtitle]) subtitleLabel.text = subtitle;
            BOOL failed = slot == self.failedSlot && self.failureText;
            static char NRMOriginalColorKey;
            UIColor *original = objc_getAssociatedObject(subtitleLabel, &NRMOriginalColorKey);
            if (failed && !original && subtitleLabel.textColor) {
                objc_setAssociatedObject(subtitleLabel, &NRMOriginalColorKey, subtitleLabel.textColor,
                    OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                subtitleLabel.textColor = UIColor.systemRedColor;
            } else if (!failed && original) {
                subtitleLabel.textColor = original;
                objc_setAssociatedObject(subtitleLabel, &NRMOriginalColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    if ([self respondsToSelector:@selector(_updateLeadingAndTrailingViews)]) [self _updateLeadingAndTrailingViews];
}

@end

@interface CCNRMDataSIM : NSObject <CCUIContentModule>
@property (nonatomic, strong, readonly) UIViewController<CCUIContentModuleContentViewController> *contentViewController;
@property (nonatomic, strong, readonly) UIViewController *backgroundViewController;
@end

@implementation CCNRMDataSIM
@synthesize backgroundViewController;

- (instancetype)init {
    self = [super init];
    if (self) {
        _contentViewController = (UIViewController<CCUIContentModuleContentViewController> *)
            [[CCNRMDataSIMViewController alloc] init];
    }
    return self;
}

@end
