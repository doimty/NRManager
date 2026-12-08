// Control Center tile: switches cellular data between SIM 1 and SIM 2.
//
// Diagnostic ("log") build. Everything the tile does is written to the NR
// Manager log (/var/tmp/com.doimty.nrmanager.log under the jailbreak root):
// the CoreTelephonyClient selectors that look like data-line selection, with
// their type encodings, SpringBoard's CommCenter entitlements, and every
// switch attempt with its result and timing.
//
// State comes from public CTTelephonyNetworkInfo.dataServiceIdentifier and
// its delegate (no polling, no XPC on the main thread). The switch itself is
// one asynchronous CoreTelephonyClient call on a background queue, bounded by
// a timeout; the tile shows the target SIM dimmed until the data line moves.
// Like the band tile, it only sets its own glyph/selected properties and never
// asks the framework to reconfigure.

#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>

#import "../include/NRManagerControlCenterUIKitPrivate.h"
#import "../Shared/NRMPaths.h"
#import "../Shared/NRMTelephony.h"

typedef CFTypeRef (*NRMSecTaskCreateFromSelfFn)(CFAllocatorRef allocator);
typedef CFTypeRef (*NRMSecTaskCopyValueFn)(CFTypeRef task, CFStringRef entitlement, CFErrorRef *error);

static NSString *const NRMDataSelectionSelector = @"setActiveUserDataSelection:completion:";
static const NSTimeInterval NRMSwitchTimeout = 8.0;
static const NSTimeInterval NRMConfirmGrace = 4.0;

static UIColor *NRMDataTileAccent(void) {
    return [UIColor colorWithRed:0.345 green:0.337 blue:0.839 alpha:1.0];
}

static UIImage *NRMDataGlyph(NSString *text, UIColor *color) {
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

static BOOL NRMPrefersChinese(void) {
    NSString *language = NSLocale.preferredLanguages.firstObject ?: @"";
    return [language hasPrefix:@"zh"];
}

static NSString *NRMSlotText(NSInteger slot) {
    if (slot <= 0) return @"—";
    return [NSString stringWithFormat:NRMPrefersChinese() ? @"卡%ld" : @"SIM%ld", (long)slot];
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

static NSError *NRMDataError(NSString *message) {
    return [NSError errorWithDomain:@"com.doimty.nrmanager.datasim" code:1
        userInfo:@{ NSLocalizedDescriptionKey: message ?: @"failed" }];
}

// One-time diagnostics: candidate selectors and SpringBoard's entitlements.
static void NRMDataLogDiagnostics(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *failure = nil;
        id client = NRMTelephonyClient(&failure);
        NRMLog(@"datasim: client %@%@", client ? NSStringFromClass([client class]) : @"nil",
            failure ? [@" failure=" stringByAppendingString:failure] : @"");
        for (Class cls = client ? [client class] : Nil; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
            unsigned int count = 0;
            Method *methods = class_copyMethodList(cls, &count);
            for (unsigned int i = 0; i < count; i++) {
                NSString *name = NSStringFromSelector(method_getName(methods[i]));
                NSString *lower = name.lowercaseString;
                BOOL dataish = [lower containsString:@"data"];
                BOOL selectionish = [lower containsString:@"selection"] || [lower containsString:@"preferred"] ||
                    [lower containsString:@"userdata"] || [lower containsString:@"subscription"] ||
                    [lower containsString:@"defaultvoice"];
                if (dataish && selectionish) {
                    NRMLog(@"datasim: sel %@ -[%@ %@] %s", NSStringFromClass(cls), NSStringFromClass(cls), name,
                        method_getTypeEncoding(methods[i]) ?: "?");
                }
            }
            free(methods);
        }
        void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_LOCAL);
        NRMSecTaskCreateFromSelfFn createFromSelf =
            security ? (NRMSecTaskCreateFromSelfFn)dlsym(security, "SecTaskCreateFromSelf") : NULL;
        NRMSecTaskCopyValueFn copyValue =
            security ? (NRMSecTaskCopyValueFn)dlsym(security, "SecTaskCopyValueForEntitlement") : NULL;
        if (createFromSelf && copyValue) {
            CFTypeRef task = createFromSelf(kCFAllocatorDefault);
            if (task) {
                CFTypeRef value = copyValue(task,
                    CFSTR("com.apple.CommCenter.fine-grained"), NULL);
                NRMLog(@"datasim: SpringBoard com.apple.CommCenter.fine-grained = %@",
                    value ? (__bridge id)value : @"(none)");
                if (value) CFRelease(value);
                CFRelease(task);
            }
        } else {
            NRMLog(@"datasim: SecTask unavailable, entitlements not logged");
        }
    });
}

// Background queue only.
static NSError *NRMSetDataSlotSync(NSInteger slot) {
    long long started = NRMNowMilliseconds();
    NSString *failure = nil;
    NRMSubscription *target = nil;
    for (NRMSubscription *subscription in NRMListSubscriptions(&failure) ?: @[]) {
        if (subscription.slot == slot) target = subscription;
    }
    if (!target) return NRMDataError(failure ?: @"target slot not found");
    NRMLog(@"datasim: target slot %ld present=%d good=%d data=%d context=%@", (long)slot, target.present,
        target.good, target.isDataSIM, target.context);
    if (!target.present || !target.good || !target.context) return NRMDataError(@"target SIM unusable");
    if (target.isDataSIM) return nil;
    id client = NRMTelephonyClient(&failure);
    SEL selector = NSSelectorFromString(NRMDataSelectionSelector);
    if (!client) return NRMDataError(failure ?: @"no CoreTelephonyClient");
    if (!NRMDataHasAsyncABI(client, selector)) {
        Method method = class_getInstanceMethod([client class], selector);
        return NRMDataError([NSString stringWithFormat:@"%@ missing or unexpected ABI (%s)",
            NRMDataSelectionSelector, method ? method_getTypeEncoding(method) : "absent"]);
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *result = nil;
    __block BOOL called = NO;
    @try {
        ((void (*)(id, SEL, id, void (^)(NSError *)))objc_msgSend)(client, selector, target.context,
            ^(NSError *error) {
                called = YES;
                result = error;
                dispatch_semaphore_signal(done);
            });
    } @catch (NSException *exception) {
        return NRMDataError([NSString stringWithFormat:@"raised %@: %@", exception.name, exception.reason]);
    }
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMSwitchTimeout * NSEC_PER_SEC))) != 0) {
        return NRMDataError([NSString stringWithFormat:@"timeout after %.0fs", NRMSwitchTimeout]);
    }
    NRMLog(@"datasim: %@ completion in %lld ms error=%@ (called=%d)", NRMDataSelectionSelector,
        NRMNowMilliseconds() - started, result, called);
    return result;
}

@interface CCNRMDataSIMViewController : CCUIButtonModuleViewController <CTTelephonyNetworkInfoDelegate>
@property (nonatomic, strong) CTTelephonyNetworkInfo *networkInfo;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) NSInteger pendingSlot;      // 0 = idle
@property (nonatomic, assign) long long pendingSince;
@property (nonatomic, assign) BOOL switchable;            // two present, good SIMs
@property (nonatomic, copy) NSString *glyphKey;
- (void)render;
@end

@implementation CCNRMDataSIMViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _queue = dispatch_queue_create("com.doimty.nrmanager.datasim", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NRMPrefersChinese() ? @"蜂窝数据卡" : @"Cellular Data SIM";
    self.networkInfo = [[CTTelephonyNetworkInfo alloc] init];
    self.networkInfo.delegate = self;
    __weak typeof(self) weakSelf = self;
    self.networkInfo.serviceSubscriberCellularProvidersDidUpdateNotifier = ^(NSString *service) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NRMLog(@"datasim: providers updated %@", service);
            [weakSelf reloadSwitchable];
        });
    };
    NRMLog(@"datasim: viewDidLoad dataService=%@", self.networkInfo.dataServiceIdentifier);
    dispatch_async(self.queue, ^{ NRMDataLogDiagnostics(); });
    [self reloadSwitchable];
    [self render];
}

- (BOOL)shouldBeginTransitionToExpandedContentModule {
    return NO;
}

- (void)controlCenterWillPresent {
    [self render];
    [self reloadSwitchable];
}

- (void)reloadSwitchable {
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        NSInteger usable = 0;
        NSMutableArray *summary = [NSMutableArray array];
        for (NRMSubscription *subscription in NRMListSubscriptions(NULL) ?: @[]) {
            if (subscription.present && subscription.good && subscription.slot > 0) usable++;
            [summary addObject:[NSString stringWithFormat:@"slot%ld present=%d good=%d data=%d",
                (long)subscription.slot, subscription.present, subscription.good, subscription.isDataSIM]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            CCNRMDataSIMViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            BOOL switchable = usable >= 2;
            if (switchable != strongSelf.switchable) {
                NRMLog(@"datasim: switchable=%d [%@]", switchable, [summary componentsJoinedByString:@"; "]);
            }
            strongSelf.switchable = switchable;
            [strongSelf render];
        });
    });
}

- (NSInteger)currentDataSlot {
    NSString *service = self.networkInfo.dataServiceIdentifier;
    for (NSInteger slot = 1; slot <= 2; slot++) {
        if ([service isEqualToString:NRMServiceKeyForSlot(slot)]) return slot;
    }
    return 0;
}

- (void)dataServiceIdentifierDidChange:(NSString *)identifier {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSInteger slot = [self currentDataSlot];
        NRMLog(@"datasim: data service -> %@ (slot %ld) pending=%ld after %lld ms", identifier, (long)slot,
            (long)self.pendingSlot, self.pendingSince ? NRMNowMilliseconds() - self.pendingSince : 0);
        if (self.pendingSlot && slot == self.pendingSlot) {
            self.pendingSlot = 0;
            self.pendingSince = 0;
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        }
        [self render];
    });
}

- (void)buttonTapped:(id)button forEvent:(UIEvent *)event {
    NSInteger from = [self currentDataSlot];
    NRMLog(@"datasim: tap from slot %ld pending=%ld switchable=%d", (long)from, (long)self.pendingSlot,
        self.switchable);
    if (self.pendingSlot || from == 0 || !self.switchable) {
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
        [self render];
        return;
    }
    NSInteger to = from == 1 ? 2 : 1;
    self.pendingSlot = to;
    self.pendingSince = NRMNowMilliseconds();
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self render];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.queue, ^{
        NRMDataLogDiagnostics();
        NSError *error = NRMSetDataSlotSync(to);
        dispatch_async(dispatch_get_main_queue(), ^{
            CCNRMDataSIMViewController *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.pendingSlot != to) return;
            if (error) {
                NRMLog(@"datasim: switch to slot %ld FAILED: %@", (long)to, error.localizedDescription);
                strongSelf.pendingSlot = 0;
                strongSelf.pendingSince = 0;
                [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];
                [strongSelf render];
                return;
            }
            NRMLog(@"datasim: switch to slot %ld accepted, waiting for data line", (long)to);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NRMConfirmGrace * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                    if (strongSelf.pendingSlot != to) return;
                    NRMLog(@"datasim: no data-line change within %.0fs; now slot %ld (service %@)", NRMConfirmGrace,
                        (long)[strongSelf currentDataSlot], strongSelf.networkInfo.dataServiceIdentifier);
                    strongSelf.pendingSlot = 0;
                    strongSelf.pendingSince = 0;
                    [strongSelf render];
                });
        });
    });
}

- (void)render {
    if (!self.isViewLoaded) return;
    NSInteger current = [self currentDataSlot];
    BOOL pending = self.pendingSlot != 0;
    NSInteger slot = pending ? self.pendingSlot : (self.switchable ? current : 0);
    BOOL lit = slot == 2;
    if (self.selected != lit) self.selected = lit;
    NSString *text = NRMSlotText(slot);
    NSString *key = [NSString stringWithFormat:@"%@|%d", text, pending];
    if ([key isEqualToString:self.glyphKey]) return;
    NRMLog(@"datasim: glyph %@ -> %@ (current=%ld switchable=%d)", self.glyphKey ?: @"(none)", key,
        (long)current, self.switchable);
    self.glyphKey = key;
    CGFloat alpha = pending ? 0.55 : 1.0;
    UIColor *white = [UIColor.whiteColor colorWithAlphaComponent:alpha];
    UIColor *accent = [NRMDataTileAccent() colorWithAlphaComponent:alpha];
    [UIView performWithoutAnimation:^{
        self.glyphColor = white;
        self.selectedGlyphColor = accent;
        self.glyphImage = NRMDataGlyph(text, white);
        self.selectedGlyphImage = NRMDataGlyph(text, accent);
    }];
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
        _contentViewController = [[CCNRMDataSIMViewController alloc] init];
    }
    return self;
}

@end
