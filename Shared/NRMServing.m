#import "NRMServing.h"
#import "NRMPaths.h"
#import "NRMTelephony.h"

#import <dlfcn.h>

NSString *const NRMServingDidUpdateNotification = @"NRMServingDidUpdateNotification";

static const NSTimeInterval NRMCellMonitorDefaultTimeout = 4.0;

@protocol NRMCellClient <NSObject>
- (void)copyCellInfo:(id)context completion:(void (^)(id cellInfo, NSError *error))completion;
- (void)refreshCellMonitor:(id)context completion:(void (^)(NSError *error))completion;
@end

@protocol NRMCellInfo <NSObject>
- (id)legacyInfo;
@end

static NSString *NRMCTSymbol(const char *name) {
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony",
            RTLD_LAZY | RTLD_LOCAL);
    });
    if (!handle) return nil;
    CFStringRef *address = (CFStringRef *)dlsym(handle, name);
    CFStringRef value = address ? *address : NULL;
    return value && CFGetTypeID(value) == CFStringGetTypeID() ? (__bridge NSString *)value : nil;
}

static BOOL NRMHasAsyncABI(id client, SEL selector) {
    if (![client respondsToSelector:selector]) return NO;
    NSMethodSignature *signature = [client methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 4) return NO;
    const char *ret = signature.methodReturnType;
    const char *block = [signature getArgumentTypeAtIndex:3];
    return ret && ret[0] == 'v' && block && block[0] == '@' && block[1] == '?';
}

static long long NRMBandNumber(id value) {
    if ([value isKindOfClass:NSNumber.class]) {
        return [value longLongValue];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [[(NSString *)value lowercaseString] stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        for (NSString *prefix in @[ @"band", @"lte", @"nr", @"n", @"b" ]) {
            if ([text hasPrefix:prefix]) {
                text = [text substringFromIndex:prefix.length];
                break;
            }
        }
        return text.longLongValue;
    }
    return 0;
}

// One bounded asynchronous CoreTelephony call. YES when the callback arrived in
// time. A callback that never arrives poisons the sweep but cannot block it.
static BOOL NRMWait(dispatch_semaphore_t semaphore, int64_t timeoutNs) {
    return dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, timeoutNs)) == 0;
}

static NSDictionary *NRMSampleSubscription(NRMSubscription *subscription, BOOL measure, int64_t timeoutNs) {
    NSMutableDictionary *sample = [@{
        @"uuid": subscription.uuid ?: @"",
        @"slot": @(subscription.slot),
        @"dataSIM": @(subscription.isDataSIM),
        @"rat": @"none",
        @"sampledAt": @(NRMNowMilliseconds())
    } mutableCopy];
    if (subscription.carrierName) sample[@"carrier"] = subscription.carrierName;
    NSNumber *registered = NRMRegistrationState(subscription);
    if (registered) sample[@"registered"] = registered;

    id client = NRMTelephonyClient(NULL);
    if (!client || !subscription.context ||
        !NRMHasAsyncABI(client, @selector(copyCellInfo:completion:))) {
        return sample;
    }
    long long t0 = NRMNowMilliseconds();
    if (measure && NRMHasAsyncABI(client, @selector(refreshCellMonitor:completion:))) {
        dispatch_semaphore_t refreshed = dispatch_semaphore_create(0);
        @try {
            [(id<NRMCellClient>)client refreshCellMonitor:subscription.context
                completion:^(__unused NSError *error) { dispatch_semaphore_signal(refreshed); }];
            BOOL ok = NRMWait(refreshed, timeoutNs);
            NRMLog(@"serving: slot %ld refreshCellMonitor %@ in %lld ms", (long)subscription.slot,
                ok ? @"done" : @"TIMEOUT", NRMNowMilliseconds() - t0);
        } @catch (NSException *exception) {
            NRMLog(@"serving: refreshCellMonitor raised %@", exception.name);
        }
    }
    __block id cellInfo = nil;
    dispatch_semaphore_t copied = dispatch_semaphore_create(0);
    @try {
        [(id<NRMCellClient>)client copyCellInfo:subscription.context
            completion:^(id info, NSError *error) {
                if (!error) cellInfo = info;
                dispatch_semaphore_signal(copied);
            }];
    } @catch (__unused NSException *exception) {
        return sample;
    }
    long long t1 = NRMNowMilliseconds();
    BOOL copiedOK = NRMWait(copied, timeoutNs);
    NRMLog(@"serving: slot %ld copyCellInfo %@ in %lld ms (measure=%d)", (long)subscription.slot,
        copiedOK ? @"done" : @"TIMEOUT", NRMNowMilliseconds() - t1, measure);
    if (!copiedOK || ![cellInfo respondsToSelector:@selector(legacyInfo)]) {
        return sample;
    }
    id legacy = nil;
    @try {
        legacy = [(id<NRMCellInfo>)cellInfo legacyInfo];
    } @catch (__unused NSException *exception) {
        return sample;
    }
    NSString *typeKey = NRMCTSymbol("kCTCellMonitorCellType");
    NSString *servingValue = NRMCTSymbol("kCTCellMonitorCellTypeServing");
    NSString *ratKey = NRMCTSymbol("kCTCellMonitorCellRadioAccessTechnology");
    NSString *bandKey = NRMCTSymbol("kCTCellMonitorBandInfo");
    if (![legacy isKindOfClass:NSArray.class] || !typeKey || !servingValue || !ratKey || !bandKey) {
        return sample;
    }
    long long nrBand = 0, lteBand = 0;
    BOOL otherServing = NO;
    for (id entry in (NSArray *)legacy) {
        if (![entry isKindOfClass:NSDictionary.class] ||
            ![[(NSDictionary *)entry objectForKey:typeKey] isEqual:servingValue]) {
            continue;
        }
        NSString *rat = [entry[ratKey] isKindOfClass:NSString.class] ? entry[ratKey] : @"";
        long long band = NRMBandNumber(entry[bandKey]);
        if ([rat hasSuffix:@"NR"] || [rat hasSuffix:@"NRNSA"]) {
            if (band > 0 && band <= 1024) nrBand = band;
        } else if ([rat hasSuffix:@"LTE"]) {
            if (band > 0 && band <= 1024) lteBand = band;
        } else if (rat.length) {
            otherServing = YES;
        }
    }
    if (nrBand > 0) {
        sample[@"rat"] = @"NR";
        sample[@"band"] = @(nrBand);
    } else if (lteBand > 0) {
        sample[@"rat"] = @"LTE";
        sample[@"band"] = @(lteBand);
    } else if (otherServing) {
        sample[@"rat"] = @"other";
    }
    if (lteBand > 0) sample[@"lteBand"] = @(lteBand);
    if (!sample[@"registered"] && ![sample[@"rat"] isEqual:@"none"]) {
        sample[@"registered"] = @YES;
    }
    return sample;
}

NSString *NRMServingBandText(NSDictionary *sample) {
    long long band = [sample[@"band"] longLongValue];
    if (band <= 0) return nil;
    if ([sample[@"rat"] isEqual:@"NR"]) return [NSString stringWithFormat:@"n%lld", band];
    if ([sample[@"rat"] isEqual:@"LTE"]) return [NSString stringWithFormat:@"B%lld", band];
    return nil;
}

@interface NRMServing ()
@property (nonatomic, copy) NSArray<NSDictionary *> *samples;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableArray *waiters;
@property (nonatomic, assign) BOOL sweeping;
@property (nonatomic, assign) BOOL rerun;
@property (nonatomic, assign) NRMSampleOptions rerunOptions;
@property (nonatomic, assign) NSTimeInterval rerunTimeout;
@end

// Samples not re-read this sweep keep their last value; the dataSIM flag and
// the order follow the fresh subscription list.
static NSArray<NSDictionary *> *NRMMergeSamples(NSArray<NSDictionary *> *old, NSArray<NSDictionary *> *fresh,
                                                NSArray<NRMSubscription *> *subscriptions) {
    NSMutableDictionary *byUUID = [NSMutableDictionary dictionary];
    for (NSDictionary *sample in old) if ([sample[@"uuid"] length]) byUUID[sample[@"uuid"]] = sample;
    for (NSDictionary *sample in fresh) if ([sample[@"uuid"] length]) byUUID[sample[@"uuid"]] = sample;
    NSMutableArray *merged = [NSMutableArray array];
    for (NRMSubscription *subscription in subscriptions) {
        if (!subscription.present || !subscription.uuid.length) continue;
        NSMutableDictionary *sample = [byUUID[subscription.uuid] mutableCopy];
        if (!sample) continue;
        sample[@"dataSIM"] = @(subscription.isDataSIM);
        [merged addObject:sample];
    }
    return merged;
}

@implementation NRMServing

+ (instancetype)shared {
    static NRMServing *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _samples = @[];
        _queue = dispatch_queue_create("com.doimty.nrmanager.serving", DISPATCH_QUEUE_SERIAL);
        _waiters = [NSMutableArray array];
    }
    return self;
}

- (void)refreshWithCompletion:(void (^)(NSArray<NSDictionary *> *))completion {
    [self refreshWithOptions:NRMSampleAllSIMs timeout:NRMCellMonitorDefaultTimeout reason:nil completion:completion];
}

- (void)refreshWithOptions:(NRMSampleOptions)options timeout:(NSTimeInterval)timeout
                    reason:(NSString *)reason
                completion:(void (^)(NSArray<NSDictionary *> *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) [self.waiters addObject:[completion copy]];
        if (self.sweeping) {
            // Fewer option bits is the heavier request (all SIMs, measured).
            self.rerunOptions = self.rerun ? (self.rerunOptions & options) : options;
            self.rerunTimeout = MAX(self.rerunTimeout, timeout);
            self.rerun = YES;
            NRMLog(@"serving: queued rerun opts=%lu (%@) during sweep", (unsigned long)self.rerunOptions, reason ?: @"-");
            return;
        }
        [self startSweep:options timeout:timeout reason:reason];
    });
}

- (void)startSweep:(NRMSampleOptions)options timeout:(NSTimeInterval)timeout reason:(NSString *)reason {
    self.sweeping = YES;
    BOOL dataOnly = (options & NRMSampleDataSIMOnly) != 0;
    BOOL measure = (options & NRMSampleNoMeasure) == 0;
    int64_t timeoutNs = (int64_t)(MAX(timeout, 0.2) * NSEC_PER_SEC);
    long long started = NRMNowMilliseconds();
    NRMLog(@"serving: sweep start opts=%lu timeout=%.1fs reason=%@", (unsigned long)options, timeout, reason ?: @"-");
    dispatch_async(self.queue, ^{
        NSArray<NRMSubscription *> *subscriptions = nil;
        NSMutableArray *fresh = [NSMutableArray array];
        @autoreleasepool {
            NSString *failure = nil;
            subscriptions = NRMListSubscriptions(&failure) ?: @[];
            NRMLog(@"serving: %lu subscriptions listed in %lld ms%@", (unsigned long)subscriptions.count,
                NRMNowMilliseconds() - started, failure ? [@" failure=" stringByAppendingString:failure] : @"");
            for (NRMSubscription *subscription in subscriptions) {
                if (!subscription.present) continue;
                if (dataOnly && !subscription.isDataSIM) continue;
                [fresh addObject:NRMSampleSubscription(subscription, measure, timeoutNs)];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.samples = dataOnly ? NRMMergeSamples(self.samples, fresh, subscriptions) : fresh;
            self.sweeping = NO;
            NSMutableArray *summary = [NSMutableArray array];
            for (NSDictionary *sample in self.samples) {
                [summary addObject:[NSString stringWithFormat:@"slot%@%@:%@/%@",
                    sample[@"slot"], [sample[@"dataSIM"] boolValue] ? @"*" : @"",
                    sample[@"rat"], NRMServingBandText(sample) ?: @"-"]];
            }
            NRMLog(@"serving: sweep done in %lld ms -> %@", NRMNowMilliseconds() - started,
                [summary componentsJoinedByString:@" "]);
            NSArray *waiters = [self.waiters copy];
            [self.waiters removeAllObjects];
            for (void (^waiter)(NSArray *) in waiters) waiter(self.samples);
            [[NSNotificationCenter defaultCenter]
                postNotificationName:NRMServingDidUpdateNotification object:self];
            if (self.rerun) {
                self.rerun = NO;
                NSTimeInterval rerunTimeout = self.rerunTimeout;
                self.rerunTimeout = 0;
                [self startSweep:self.rerunOptions timeout:rerunTimeout reason:@"rerun"];
            }
        });
    });
}

- (NSDictionary *)sampleSubscriptionUUID:(NSString *)uuid {
    NRMSubscription *subscription = NRMFindSubscription(NRMListSubscriptions(NULL) ?: @[], uuid, 0);
    return subscription.present
        ? NRMSampleSubscription(subscription, YES, (int64_t)(NRMCellMonitorDefaultTimeout * NSEC_PER_SEC)) : nil;
}

@end
