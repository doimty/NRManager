// Control Center tile: shows the serving band of the data SIM ("n78", "B3").
//
// Read-only. The tile is a CCUIButtonModuleViewController whose glyphImage is
// writable, so it publishes a freshly rendered glyph itself; it never asks the
// framework to re-read state (contentViewController / reconfigureView style
// calls aborted SpringBoard on iOS 15). Refreshes only while Control Center is
// visible: on present, every 10 s, on RAT / data-line changes, and on tap.
// The glyph is indigo (the Settings page accent) on the lit tile while the data
// SIM has an NR Manager restriction.

#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <UIKit/UIKit.h>

#import "../include/NRManagerControlCenterUIKitPrivate.h"
#import "../Shared/NRMPaths.h"
#import "../Shared/NRMServing.h"
#import "../Shared/NRMTelephony.h"

static const NSTimeInterval NRMTileRefreshInterval = 10.0;

static CGRect NRMIntegralRect(CGRect rect) {
    CGFloat minX = floor(rect.origin.x), minY = floor(rect.origin.y);
    return CGRectMake(minX, minY, ceil(rect.origin.x + rect.size.width) - minX,
        ceil(rect.origin.y + rect.size.height) - minY);
}

static UIImage *NRMTextGlyph(NSString *text, UIColor *color) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 70, 70)];
    label.text = text;
    label.textColor = color;
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.65;
    UIFont *font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    UIFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    label.font = rounded ? [UIFont fontWithDescriptor:rounded size:16.0] : font;
    UIGraphicsBeginImageContextWithOptions(label.bounds.size, NO, 0.0);
    [label.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *NRMSymbolGlyph(UIColor *color) {
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:25.0 weight:UIImageSymbolWeightMedium];
    UIImage *symbol = [UIImage systemImageNamed:@"antenna.radiowaves.left.and.right" withConfiguration:configuration];
    if (!symbol) return NRMTextGlyph(@"…", color);
    CGFloat scale = MIN(30.0 / MAX(symbol.size.width, 1.0), 30.0 / MAX(symbol.size.height, 1.0));
    CGSize size = CGSizeMake(symbol.size.width * scale, symbol.size.height * scale);
    UIImage *tinted = [symbol imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(70, 70), NO, 0.0);
    [tinted drawInRect:NRMIntegralRect(CGRectMake((70 - size.width) / 2.0, (70 - size.height) / 2.0, size.width, size.height))];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static void NRMTileStateChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                const void *object, CFDictionaryRef userInfo);

// Same accent as the Settings page (systemIndigo, light variant: the lit tile is white).
static UIColor *NRMTileAccent(void) {
    return [UIColor colorWithRed:0.345 green:0.337 blue:0.839 alpha:1.0];
}

// Three tiers, fastest first:
//   0  instant  public CTTelephonyNetworkInfo (data line + RAT), no XPC on main
//   1  fast     data SIM only, CommCenter's current cell info, no measurement
//   2  measured data SIM only, refreshCellMonitor + copyCellInfo (on tap)
// A band reading older than this, or one whose RAT disagrees with tier 0, is
// replaced by the tier-0 "5G"/"4G" text until a fresh reading lands.
static const long long NRMBandFreshMilliseconds = 60 * 1000;

@interface CCNRManagerViewController : CCUIButtonModuleViewController <CTTelephonyNetworkInfoDelegate>
@property (nonatomic, strong) CTTelephonyNetworkInfo *networkInfo;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, copy) NSString *glyphKey;
@property (nonatomic, copy) NSDictionary *restrictedByUUID;
@property (nonatomic, assign) long long visibleSince;
- (void)render;
- (void)reloadRestriction;
@end

@implementation CCNRManagerViewController

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NR Manager";
    // Created once on main and kept: RAT and data-line changes arrive without polling.
    self.networkInfo = [[CTTelephonyNetworkInfo alloc] init];
    self.networkInfo.delegate = self;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(radioChanged:)
        name:CTServiceRadioAccessTechnologyDidChangeNotification object:nil];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
        NRMTileStateChanged, (__bridge CFStringRef)NRMStateDidChangeNotification, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    self.observing = YES;
    [self reloadRestriction];
    NRMLog(@"tile: viewDidLoad dataService=%@ rats=%@", self.networkInfo.dataServiceIdentifier,
        self.networkInfo.serviceCurrentRadioAccessTechnology);
    [self render];
}

- (BOOL)shouldBeginTransitionToExpandedContentModule {
    return NO;
}

- (void)controlCenterWillPresent {
    [self beginVisible:@"willPresent"];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self beginVisible:@"viewWillAppear"];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self endVisible:@"viewDidDisappear"];
}

- (void)controlCenterDidDismiss {
    [self endVisible:@"didDismiss"];
}

- (void)dealloc {
    [self.refreshTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.observing) {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
            (__bridge CFStringRef)NRMStateDidChangeNotification, NULL);
    }
}

- (void)radioChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        NRMLog(@"tile: RAT changed %@ visible=%d", notification.object, self.visible);
        [self telephonyChanged];
    });
}

- (void)dataServiceIdentifierDidChange:(NSString *)identifier {
    dispatch_async(dispatch_get_main_queue(), ^{
        NRMLog(@"tile: data service -> %@", identifier);
        [self telephonyChanged];
    });
}

- (void)telephonyChanged {
    [self render];
    if (self.visible) [self refreshMeasuring:NO reason:@"telephony"];
}

- (void)beginVisible:(NSString *)why {
    [self render]; // tier 0, immediately
    if (self.visible) return;
    self.visible = YES;
    self.visibleSince = NRMNowMilliseconds();
    NRMLog(@"tile: visible (%@)", why);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(servingUpdated)
        name:NRMServingDidUpdateNotification object:nil];
    __weak typeof(self) weakSelf = self;
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:NRMTileRefreshInterval repeats:YES
        block:^(__unused NSTimer *timer) { [weakSelf refreshMeasuring:NO reason:@"timer"]; }];
    self.refreshTimer.tolerance = 2.0;
    [self refreshMeasuring:NO reason:@"present"]; // tier 1
}

- (void)endVisible:(NSString *)why {
    if (!self.visible) return;
    self.visible = NO;
    NRMLog(@"tile: hidden (%@) after %lld ms", why, NRMNowMilliseconds() - self.visibleSince);
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NRMServingDidUpdateNotification object:nil];
}

- (void)servingUpdated {
    if (self.visibleSince) {
        NRMLog(@"tile: serving update %lld ms after visible", NRMNowMilliseconds() - self.visibleSince);
    }
    [self render];
}

- (void)refreshMeasuring:(BOOL)measure reason:(NSString *)reason {
    if (!self.visible) return;
    [[NRMServing shared] refreshWithOptions:NRMSampleDataSIMOnly | (measure ? 0 : NRMSampleNoMeasure)
        timeout:measure ? 3.0 : 1.5 reason:[@"tile-" stringByAppendingString:reason] completion:nil];
}

- (void)refresh {
    [self refreshMeasuring:NO reason:@"refresh"];
}

- (NSInteger)dataSlot {
    NSString *service = self.networkInfo.dataServiceIdentifier;
    for (NSInteger slot = 1; slot <= 2; slot++) {
        if ([service isEqualToString:NRMServiceKeyForSlot(slot)]) return slot;
    }
    return 0;
}

- (NSString *)instantRATText {
    NSString *service = self.networkInfo.dataServiceIdentifier;
    NSString *rat = nil;
    @try {
        rat = service ? self.networkInfo.serviceCurrentRadioAccessTechnology[service] : nil;
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (@available(iOS 14.1, *)) {
        if ([rat isEqualToString:CTRadioAccessTechnologyNR] || [rat isEqualToString:CTRadioAccessTechnologyNRNSA]) {
            return @"5G";
        }
    }
    return [rat isEqualToString:CTRadioAccessTechnologyLTE] ? @"4G" : nil;
}

- (NSDictionary *)dataSample {
    NSInteger slot = [self dataSlot];
    NSArray<NSDictionary *> *samples = [NRMServing shared].samples;
    for (NSDictionary *sample in samples) {
        if (slot ? [sample[@"slot"] integerValue] == slot : [sample[@"dataSIM"] boolValue]) return sample;
    }
    return slot ? nil : samples.firstObject;
}

- (void)render {
    if (!self.isViewLoaded) return;
    NSDictionary *sample = [self dataSample];
    NSString *band = NRMServingBandText(sample);
    NSString *ratText = [self instantRATText];
    long long age = sample ? NRMNowMilliseconds() - [sample[@"sampledAt"] longLongValue] : -1;
    BOOL fresh = sample && age >= 0 && age < NRMBandFreshMilliseconds;
    BOOL sameRAT = band && (!ratText || ([ratText isEqualToString:@"5G"] == [sample[@"rat"] isEqual:@"NR"]));
    NSString *text = (band && fresh && sameRAT) ? band : (ratText ?: (fresh ? band : nil));
    BOOL restricted = sample && [self.restrictedByUUID[sample[@"uuid"] ?: @""] boolValue];
    [self publishText:text restricted:restricted
        detail:[NSString stringWithFormat:@"slot=%ld band=%@ age=%lldms rat=%@", (long)[self dataSlot],
            band ?: @"-", age, ratText ?: @"-"]];
}

- (void)publishText:(NSString *)text restricted:(BOOL)restricted detail:(NSString *)detail {
    // Always drawn unselected (white glyph on the dark platter): the band is
    // information, not an on/off state, and the selected white platter read
    // as a pressed button.
    if (self.selected) self.selected = NO;
    NSString *key = text ?: @"";
    if ([key isEqualToString:self.glyphKey]) return;
    NRMLog(@"tile: glyph %@ -> %@ (%@ restricted=%d)", self.glyphKey ?: @"(none)", key.length ? key : @"(symbol)",
        detail, restricted);
    self.glyphKey = key;
    UIColor *accent = NRMTileAccent();
    [UIView performWithoutAnimation:^{
        self.glyphColor = UIColor.whiteColor;
        self.selectedGlyphColor = accent;
        self.glyphImage = text.length ? NRMTextGlyph(text, UIColor.whiteColor) : NRMSymbolGlyph(UIColor.whiteColor);
        self.selectedGlyphImage = text.length ? NRMTextGlyph(text, accent) : NRMSymbolGlyph(accent);
    }];
}

- (void)reloadRestriction {
    NSDictionary *sims = NRMReadStateFile()[@"sims"];
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    if ([sims isKindOfClass:NSDictionary.class]) {
        for (NSString *uuid in sims) map[uuid] = @(NRMRecordIsRestricting(sims[uuid]));
    }
    self.restrictedByUUID = map;
}

// Read-only tile: a tap re-renders at once (putting back a selection the
// button flipped) and asks for a measured reading of the data SIM, which is
// queued rather than dropped if a sweep is already running.
- (void)buttonTapped:(id)button forEvent:(UIEvent *)event {
    NRMLog(@"tile: tap");
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self render];
    [self refreshMeasuring:YES reason:@"tap"];
}

@end

static void NRMTileStateChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                const void *object, CFDictionaryRef userInfo) {
    CCNRManagerViewController *controller = (__bridge CCNRManagerViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller reloadRestriction];
        [controller render];
    });
}

@interface CCNRManager : NSObject <CCUIContentModule>
@property (nonatomic, strong, readonly) UIViewController<CCUIContentModuleContentViewController> *contentViewController;
@property (nonatomic, strong, readonly) UIViewController *backgroundViewController;
@end

@implementation CCNRManager
@synthesize backgroundViewController;

- (instancetype)init {
    self = [super init];
    if (self) {
        _contentViewController = [[CCNRManagerViewController alloc] init];
    }
    return self;
}

@end
