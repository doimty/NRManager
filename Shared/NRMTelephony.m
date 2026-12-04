#import "NRMTelephony.h"

#import <CoreTelephony/CTCarrier.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <dlfcn.h>
#import <string.h>

NSString *const NRMRATKeyNR = @"kCTRegistrationRadioAccessTechnologyNR";
NSString *const NRMRATKeyLTE = @"kCTRegistrationRadioAccessTechnologyLTE";

@protocol NRMCTClient <NSObject>
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (id)getSubscriptionInfoWithError:(NSError **)error;
- (id)getBandInfo:(id)context error:(NSError **)error;
@optional
- (id)getCurrentDataSubscriptionContextSync:(NSError **)error;
- (id)getRegistrationStatus:(id)context error:(NSError **)error;
@end

@protocol NRMCTSubscriptionInfo <NSObject>
- (NSArray *)subscriptions;
@end

@protocol NRMCTContext <NSObject>
- (long long)slotID;
- (BOOL)isSimGood;
- (BOOL)isSimPresent;
- (NSUUID *)uuid;
@end

@protocol NRMCTBandInfo <NSObject>
- (NSDictionary *)activeBands;
- (NSDictionary *)supportedBands;
@end

@implementation NRMSubscription
- (BOOL)writable {
    return self.present && self.good && self.slot > 0 && self.uuid.length > 0;
}
@end

static const char *NRMSkipQualifiers(const char *type) {
    while (type && *type && strchr("rnNoORV", *type)) {
        type++;
    }
    return type;
}

// `object` returns an object and takes `objectArguments` objects plus NSError **.
static BOOL NRMHasObjectErrorABI(id object, SEL selector, NSUInteger objectArguments) {
    if (!object || ![object respondsToSelector:selector]) {
        return NO;
    }
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    NSUInteger errorIndex = 2 + objectArguments;
    if (!signature || signature.numberOfArguments != errorIndex + 1) {
        return NO;
    }
    const char *returnType = NRMSkipQualifiers(signature.methodReturnType);
    const char *errorType = NRMSkipQualifiers([signature getArgumentTypeAtIndex:errorIndex]);
    if (!returnType || returnType[0] != '@' || !errorType || errorType[0] != '^' || errorType[1] != '@') {
        return NO;
    }
    for (NSUInteger i = 0; i < objectArguments; i++) {
        const char *type = NRMSkipQualifiers([signature getArgumentTypeAtIndex:2 + i]);
        if (!type || type[0] != '@') {
            return NO;
        }
    }
    return YES;
}

id NRMTelephonyClient(NSString **failure) {
    static id client = nil;
    static NSString *clientFailure = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *handle = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony",
            RTLD_LAZY | RTLD_LOCAL);
        Class clientClass = NSClassFromString(@"CoreTelephonyClient");
        if (!handle || !clientClass ||
            ![clientClass instancesRespondToSelector:@selector(initWithQueue:)]) {
            clientFailure = @"CoreTelephonyClient is unavailable.";
            return;
        }
        id candidate = nil;
        @try {
            dispatch_queue_t queue = dispatch_queue_create("com.doimty.nrmanager.ct", DISPATCH_QUEUE_SERIAL);
            candidate = [(id<NRMCTClient>)[clientClass alloc] initWithQueue:queue];
        } @catch (NSException *exception) {
            clientFailure = [NSString stringWithFormat:@"CoreTelephonyClient raised %@.", exception.name];
            return;
        }
        if (!NRMHasObjectErrorABI(candidate, @selector(getSubscriptionInfoWithError:), 0) ||
            !NRMHasObjectErrorABI(candidate, @selector(getBandInfo:error:), 1)) {
            clientFailure = @"CoreTelephonyClient has an unexpected private ABI.";
            return;
        }
        client = candidate;
    });
    if (!client && failure) {
        *failure = clientFailure;
    }
    return client;
}

NSString *NRMCanonicalUUID(id value) {
    NSString *string = nil;
    if ([value isKindOfClass:NSUUID.class]) {
        string = [(NSUUID *)value UUIDString];
    } else if ([value isKindOfClass:NSString.class]) {
        string = [(NSString *)value stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    return string ? [[NSUUID alloc] initWithUUIDString:string].UUIDString : nil;
}

NSString *NRMServiceKeyForSlot(NSInteger slot) {
    return [NSString stringWithFormat:@"00000001%08ld", (long)MAX(slot, 0)];
}

static CTTelephonyNetworkInfo *NRMNetworkInfo(void) {
    static CTTelephonyNetworkInfo *info;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        info = [[CTTelephonyNetworkInfo alloc] init];
    });
    return info;
}

static NSString *NRMCarrierNameForSlot(NSInteger slot) {
    NSDictionary *providers = nil;
    @try {
        providers = NRMNetworkInfo().serviceSubscriberCellularProviders;
    } @catch (__unused NSException *exception) {
        return nil;
    }
    CTCarrier *carrier = [providers isKindOfClass:NSDictionary.class]
        ? providers[NRMServiceKeyForSlot(slot)] : nil;
    NSString *name = [carrier isKindOfClass:CTCarrier.class] ? carrier.carrierName : nil;
    return name.length > 0 ? name : nil;
}

static NSString *NRMDataSubscriptionUUID(id client) {
    if (!NRMHasObjectErrorABI(client, @selector(getCurrentDataSubscriptionContextSync:), 0)) {
        return nil;
    }
    NSError *error = nil;
    id context = nil;
    @try {
        context = [(id<NRMCTClient>)client getCurrentDataSubscriptionContextSync:&error];
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (error || ![context respondsToSelector:@selector(uuid)]) {
        return nil;
    }
    return NRMCanonicalUUID([(id<NRMCTContext>)context uuid]);
}

NSArray<NRMSubscription *> *NRMListSubscriptions(NSString **failure) {
    id client = NRMTelephonyClient(failure);
    if (!client) {
        return nil;
    }
    NSError *error = nil;
    id info = nil;
    @try {
        info = [(id<NRMCTClient>)client getSubscriptionInfoWithError:&error];
    } @catch (NSException *exception) {
        if (failure) *failure = [NSString stringWithFormat:@"Subscription query raised %@.", exception.name];
        return nil;
    }
    NSArray *contexts = [info respondsToSelector:@selector(subscriptions)]
        ? [(id<NRMCTSubscriptionInfo>)info subscriptions] : nil;
    if (error || ![contexts isKindOfClass:NSArray.class]) {
        if (failure) *failure = error.localizedDescription ?: @"No subscription information.";
        return nil;
    }
    NSString *dataUUID = NRMDataSubscriptionUUID(client);
    NSMutableArray<NRMSubscription *> *result = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id context in contexts) {
        if (![context respondsToSelector:@selector(slotID)] ||
            ![context respondsToSelector:@selector(uuid)] ||
            ![context respondsToSelector:@selector(isSimPresent)] ||
            ![context respondsToSelector:@selector(isSimGood)]) {
            continue;
        }
        NRMSubscription *subscription = [NRMSubscription new];
        subscription.uuid = NRMCanonicalUUID([(id<NRMCTContext>)context uuid]) ?: @"";
        subscription.slot = (NSInteger)[(id<NRMCTContext>)context slotID];
        subscription.present = [(id<NRMCTContext>)context isSimPresent];
        subscription.good = [(id<NRMCTContext>)context isSimGood];
        subscription.context = context;
        subscription.isDataSIM = dataUUID && [dataUUID isEqualToString:subscription.uuid];
        subscription.carrierName = subscription.present ? NRMCarrierNameForSlot(subscription.slot) : nil;
        // Two contexts with one identity or one slot is not a shape a write may
        // be resolved against; keep the first and drop the duplicate.
        NSString *slotKey = [NSString stringWithFormat:@"slot%ld", (long)subscription.slot];
        if ((subscription.uuid.length && [seen containsObject:subscription.uuid]) || [seen containsObject:slotKey]) {
            continue;
        }
        if (subscription.uuid.length) [seen addObject:subscription.uuid];
        [seen addObject:slotKey];
        [result addObject:subscription];
    }
    [result sortUsingComparator:^NSComparisonResult(NRMSubscription *a, NRMSubscription *b) {
        return [@(a.slot) compare:@(b.slot)];
    }];
    return result;
}

NRMSubscription *NRMFindSubscription(NSArray<NRMSubscription *> *subscriptions,
                                     NSString *uuid, NSInteger slotHint) {
    NSString *canonical = NRMCanonicalUUID(uuid);
    for (NRMSubscription *subscription in subscriptions) {
        if (canonical && [subscription.uuid isEqualToString:canonical]) {
            if (slotHint > 0 && subscription.slot != slotHint) {
                // The card moved slots. The UUID is the binding key, so it is
                // still the same subscription.
            }
            return subscription;
        }
    }
    return nil;
}

NSArray<NSNumber *> *NRMBandArray(id value) {
    if (![value isKindOfClass:NSArray.class]) {
        return nil;
    }
    NSMutableArray *bands = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id band in (NSArray *)value) {
        if (![band isKindOfClass:NSNumber.class] ||
            CFGetTypeID((__bridge CFTypeRef)band) == CFBooleanGetTypeID()) {
            return nil;
        }
        const char *type = [(NSNumber *)band objCType];
        long long number = [band longLongValue];
        if (!type || !strchr("cCsSiIlLqQ", type[0]) || number <= 0 || number > 1024 ||
            [seen containsObject:band]) {
            return nil;
        }
        [seen addObject:band];
        [bands addObject:@(number)];
    }
    return bands;
}

BOOL NRMValidBandDictionary(id bands) {
    if (![bands isKindOfClass:NSDictionary.class] || [(NSDictionary *)bands count] == 0) {
        return NO;
    }
    for (id key in (NSDictionary *)bands) {
        if (![key isKindOfClass:NSString.class] ||
            ![(NSString *)key hasPrefix:@"kCTRegistrationRadioAccessTechnology"] ||
            !NRMBandArray(((NSDictionary *)bands)[key])) {
            return NO;
        }
    }
    return ((NSDictionary *)bands)[NRMRATKeyLTE] != nil;
}

static NSDictionary *NRMPlistCopy(id dictionary) {
    if (![dictionary isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:dictionary
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    id copy = data ? [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    return [copy isKindOfClass:NSDictionary.class] ? copy : nil;
}

NSDictionary *NRMReadBandInfo(id context, NSString **failure) {
    id client = NRMTelephonyClient(failure);
    if (!client || !context) {
        if (failure && !*failure) *failure = @"No subscription context.";
        return nil;
    }
    NSError *error = nil;
    id info = nil;
    @try {
        info = [(id<NRMCTClient>)client getBandInfo:context error:&error];
    } @catch (NSException *exception) {
        if (failure) *failure = [NSString stringWithFormat:@"BandInfo read raised %@.", exception.name];
        return nil;
    }
    if (error || !info || ![info respondsToSelector:@selector(activeBands)] ||
        ![info respondsToSelector:@selector(supportedBands)]) {
        if (failure) *failure = error.localizedDescription ?: @"BandInfo read returned nothing.";
        return nil;
    }
    NSDictionary *active = NRMPlistCopy([(id<NRMCTBandInfo>)info activeBands]);
    NSDictionary *supported = NRMPlistCopy([(id<NRMCTBandInfo>)info supportedBands]);
    if (!NRMValidBandDictionary(active) || !NRMValidBandDictionary(supported)) {
        if (failure) *failure = @"BandInfo is incomplete or malformed.";
        return nil;
    }
    return @{ @"activeBands": active, @"supportedBands": supported };
}

BOOL NRMBandDictionariesEquivalent(NSDictionary *a, NSDictionary *b) {
    if (![a isKindOfClass:NSDictionary.class] || ![b isKindOfClass:NSDictionary.class] ||
        ![[NSSet setWithArray:a.allKeys] isEqualToSet:[NSSet setWithArray:b.allKeys]]) {
        return NO;
    }
    for (NSString *key in a) {
        NSArray *left = a[key], *right = b[key];
        if (![left isKindOfClass:NSArray.class] || ![right isKindOfClass:NSArray.class] ||
            ![[NSSet setWithArray:left] isEqualToSet:[NSSet setWithArray:right]]) {
            return NO;
        }
    }
    return YES;
}

NSNumber *NRMRegistrationState(NRMSubscription *subscription) {
    id client = NRMTelephonyClient(NULL);
    if (client && subscription.context &&
        NRMHasObjectErrorABI(client, @selector(getRegistrationStatus:error:), 1)) {
        NSError *error = nil;
        id status = nil;
        @try {
            status = [(id<NRMCTClient>)client getRegistrationStatus:subscription.context error:&error];
        } @catch (__unused NSException *exception) {
            status = nil;
        }
        NSString *text = nil;
        if ([status isKindOfClass:NSString.class]) {
            text = status;
        } else if (status && [status respondsToSelector:@selector(description)]) {
            text = [status description];
        }
        if (!error && text.length > 0) {
            BOOL registered = [text containsString:@"RegisteredHome"] ||
                [text containsString:@"RegisteredRoaming"];
            return @(registered);
        }
    }
    // Public fallback: CoreTelephony only reports a radio technology for a
    // service that is attached to a network.
    @try {
        NSDictionary *rats = NRMNetworkInfo().serviceCurrentRadioAccessTechnology;
        if ([rats isKindOfClass:NSDictionary.class]) {
            id rat = rats[NRMServiceKeyForSlot(subscription.slot)];
            return @([rat isKindOfClass:NSString.class] && [(NSString *)rat length] > 0);
        }
    } @catch (__unused NSException *exception) {
    }
    return nil;
}
