// Control Center tile: shows the serving band of the data SIM ("n78", "B3").
//
// Read-only. The tile is a CCUIButtonModuleViewController whose glyphImage is
// writable, so it publishes a freshly rendered glyph itself; it never asks the
// framework to re-read state (contentViewController / reconfigureView style
// calls aborted SpringBoard on iOS 15). Refreshes only while Control Center is
// visible: on present, every 15 s, on RAT changes, and on tap.
// The glyph is indigo (the Settings page accent) on the lit tile while the data
// SIM has an NR Manager restriction.

#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <UIKit/UIKit.h>

#import "../include/NRManagerControlCenterUIKitPrivate.h"
#import "../Shared/NRMPaths.h"
#import "../Shared/NRMServing.h"

static const NSTimeInterval NRMTileRefreshInterval = 15.0;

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

@interface CCNRManagerViewController : CCUIButtonModuleViewController
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, assign) BOOL visible;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, copy) NSString *lastText;
- (void)render;
@end

@implementation CCNRManagerViewController

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NR Manager";
    [self render];
}

- (BOOL)shouldBeginTransitionToExpandedContentModule {
    return NO;
}

- (void)controlCenterWillPresent {
    [self beginVisible];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self beginVisible];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self endVisible];
}

- (void)controlCenterDidDismiss {
    [self endVisible];
}

- (void)dealloc {
    [self endVisible];
}

- (void)beginVisible {
    if (!self.visible) {
        self.visible = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
            name:CTServiceRadioAccessTechnologyDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(render)
            name:NRMServingDidUpdateNotification object:nil];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
            NRMTileStateChanged, (__bridge CFStringRef)NRMStateDidChangeNotification, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        self.observing = YES;
        __weak typeof(self) weakSelf = self;
        self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:NRMTileRefreshInterval repeats:YES
            block:^(__unused NSTimer *timer) { [weakSelf refresh]; }];
        self.refreshTimer.tolerance = 3.0;
    }
    [self render];
    [self refresh];
}

- (void)endVisible {
    if (!self.visible) return;
    self.visible = NO;
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.observing) {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
            (__bridge CFStringRef)NRMStateDidChangeNotification, NULL);
        self.observing = NO;
    }
}

- (void)refresh {
    if (!self.visible) return;
    [[NRMServing shared] refreshWithCompletion:nil];
}

- (NSDictionary *)dataSample {
    NSArray<NSDictionary *> *samples = [NRMServing shared].samples;
    for (NSDictionary *sample in samples) {
        if ([sample[@"dataSIM"] boolValue]) return sample;
    }
    return samples.firstObject;
}

- (void)render {
    NSDictionary *sample = [self dataSample];
    NSString *text = NRMServingBandText(sample);
    NSDictionary *sims = NRMReadStateFile()[@"sims"];
    BOOL restricted = sample && [sims isKindOfClass:NSDictionary.class] &&
        NRMRecordIsRestricting(sims[sample[@"uuid"] ?: @""]);
    UIColor *accent = NRMTileAccent();
    self.glyphColor = UIColor.whiteColor;
    self.selectedGlyphColor = accent;
    self.glyphImage = text.length ? NRMTextGlyph(text, UIColor.whiteColor) : NRMSymbolGlyph(UIColor.whiteColor);
    self.selectedGlyphImage = text.length ? NRMTextGlyph(text, accent) : NRMSymbolGlyph(accent);
    self.selected = restricted;
    self.lastText = text;
}

// Read-only tile: a tap only refreshes the reading. It keeps the current glyph
// and selection (swapping to a placeholder glyph made the icon flash), and puts
// the lit state straight back if the button toggled it.
- (void)buttonTapped:(id)button forEvent:(UIEvent *)event {
    [self render];
    [self refresh];
}

@end

static void NRMTileStateChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                const void *object, CFDictionaryRef userInfo) {
    CCNRManagerViewController *controller = (__bridge CCNRManagerViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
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
