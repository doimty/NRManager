#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Thin, defensive wrapper over the private CoreTelephonyClient SPI.
// Every selector is checked with -respondsToSelector: and its runtime type
// encoding before it is called; nothing here raises into the host process.

FOUNDATION_EXPORT NSString *const NRMRATKeyNR;   // kCTRegistrationRadioAccessTechnologyNR
FOUNDATION_EXPORT NSString *const NRMRATKeyLTE;  // kCTRegistrationRadioAccessTechnologyLTE

@interface NRMSubscription : NSObject
@property (nonatomic, copy) NSString *uuid;       // canonical upper-case UUID
@property (nonatomic, assign) NSInteger slot;     // 1 or 2
@property (nonatomic, assign) BOOL present;
@property (nonatomic, assign) BOOL good;
@property (nonatomic, assign) BOOL isDataSIM;
@property (nonatomic, copy, nullable) NSString *carrierName;
@property (nonatomic, strong) id context;         // CTXPCServiceSubscriptionContext
@property (nonatomic, readonly) BOOL writable;    // present, good, slot > 0
@end

/// The process-wide CoreTelephonyClient, or nil with a reason.
FOUNDATION_EXPORT id _Nullable NRMTelephonyClient(NSString *_Nullable *_Nullable failure);

/// Every subscription slot CoreTelephony reports, ordered by slot.
FOUNDATION_EXPORT NSArray<NRMSubscription *> *_Nullable NRMListSubscriptions(
    NSString *_Nullable *_Nullable failure);

FOUNDATION_EXPORT NRMSubscription *_Nullable NRMFindSubscription(
    NSArray<NRMSubscription *> *subscriptions, NSString *uuid, NSInteger slotHint);

/// Fresh { activeBands, supportedBands } for one subscription, each validated:
/// string RAT keys mapping to arrays of unique positive integer bands.
FOUNDATION_EXPORT NSDictionary *_Nullable NRMReadBandInfo(id context,
    NSString *_Nullable *_Nullable failure);

FOUNDATION_EXPORT BOOL NRMValidBandDictionary(id bands);

/// YES/NO when CoreTelephony answered, nil when registration is unknown.
FOUNDATION_EXPORT NSNumber *_Nullable NRMRegistrationState(NRMSubscription *subscription);

/// "0000000100000001"-style service key CTTelephonyNetworkInfo uses for a slot.
FOUNDATION_EXPORT NSString *NRMServiceKeyForSlot(NSInteger slot);

FOUNDATION_EXPORT NSString *_Nullable NRMCanonicalUUID(id _Nullable value);

/// Integer band array from a plist value, or nil when malformed.
FOUNDATION_EXPORT NSArray<NSNumber *> *_Nullable NRMBandArray(id _Nullable value);

/// Whether two BandInfo dictionaries hold the same key set and, per key, the
/// same set of bands (order ignored).
FOUNDATION_EXPORT BOOL NRMBandDictionariesEquivalent(NSDictionary *a, NSDictionary *b);

NS_ASSUME_NONNULL_END
