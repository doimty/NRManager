#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NRMPolicyState) {
    NRMPolicyStateDefault = 0,      // system band table, nothing restricted
    NRMPolicyStateRestricted,       // our verified selection is in force
    NRMPolicyStateProbation,        // restricted, still being watched for service
    NRMPolicyStateReverted,         // we restricted it, but the modem fell back
    NRMPolicyStateNeedsRecovery,    // an interrupted write must be undone
};

/// One SIM as Settings sees it.
@interface NRMSIM : NSObject
@property (nonatomic, copy) NSString *uuid;
@property (nonatomic, assign) NSInteger slot;
@property (nonatomic, assign) BOOL present;
@property (nonatomic, assign) BOOL writable;
@property (nonatomic, assign) BOOL isDataSIM;
@property (nonatomic, copy, nullable) NSString *carrierName;
@property (nonatomic, copy) NSArray<NSNumber *> *domainNR;   // selectable, ascending
@property (nonatomic, copy) NSArray<NSNumber *> *domainLTE;
/// Stored selection; nil means "all" (RAT untouched).
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *selectedNR;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *selectedLTE;
@property (nonatomic, assign) NRMPolicyState policy;
@property (nonatomic, assign) BOOL hasBaseline;
@property (nonatomic, assign) long long appliedAt;
@property (nonatomic, copy, nullable) NSDictionary *lastEvent; // kind, message, at
@property (nonatomic, copy, nullable) NSString *readError;
@end

FOUNDATION_EXPORT NSString *const NRMResultSuccessKey;    // @YES / @NO
FOUNDATION_EXPORT NSString *const NRMResultErrorKey;      // error code (NSString)
FOUNDATION_EXPORT NSString *const NRMResultMessageKey;    // technical detail
FOUNDATION_EXPORT NSString *const NRMResultProbationKey;  // @YES when a service watch started
FOUNDATION_EXPORT NSString *const NRMResultRolledBackKey; // @YES when the baseline was put back
FOUNDATION_EXPORT NSString *const NRMResultNoWriteKey;    // @YES when no modem write was needed

// Error codes
FOUNDATION_EXPORT NSString *const NRMErrorBusy;
FOUNDATION_EXPORT NSString *const NRMErrorSIMUnavailable;
FOUNDATION_EXPORT NSString *const NRMErrorBandRead;
FOUNDATION_EXPORT NSString *const NRMErrorLTEEmpty;
FOUNDATION_EXPORT NSString *const NRMErrorOutsideDomain;
FOUNDATION_EXPORT NSString *const NRMErrorNoLTE;
FOUNDATION_EXPORT NSString *const NRMErrorBaselineIncompatible;
FOUNDATION_EXPORT NSString *const NRMErrorNeedsRecovery;
FOUNDATION_EXPORT NSString *const NRMErrorPersistence;
FOUNDATION_EXPORT NSString *const NRMErrorSetterFailed;
FOUNDATION_EXPORT NSString *const NRMErrorSetterUncertain;
FOUNDATION_EXPORT NSString *const NRMErrorReadBackMismatch;
FOUNDATION_EXPORT NSString *const NRMErrorNoService;
FOUNDATION_EXPORT NSString *const NRMErrorInternal;

typedef void (^NRMResultBlock)(NSDictionary *result);
typedef void (^NRMProbationProgress)(NSTimeInterval elapsed, NSNumber *_Nullable registered);

@interface NRMEngine : NSObject

+ (instancetype)shared;

// Asynchronous, for Settings. Completions run on the main queue.
- (void)loadSIMsWithCompletion:(void (^)(NSArray<NRMSIM *> *sims, NSString *_Nullable error))completion;
/// nr / lte: the bands to keep, or nil for "all" (that RAT untouched).
- (void)applyToSIM:(NSString *)uuid
                nr:(nullable NSArray<NSNumber *> *)nr
               lte:(nullable NSArray<NSNumber *> *)lte
        completion:(NRMResultBlock)completion;
- (void)restoreSIM:(NSString *)uuid completion:(NRMResultBlock)completion;
- (void)watchProbationForSIM:(NSString *)uuid
                    progress:(nullable NRMProbationProgress)progress
                  completion:(NRMResultBlock)completion;

// Synchronous, for the daemon.
- (BOOL)migrateLegacyIfNeeded;
/// One event-driven maintenance pass. Returns:
///   resident   @YES when some SIM still carries a restriction
///   retryAfter seconds until a backed-off retry is due (absent when none)
///   probation  UUIDs whose service watch is still open
- (NSDictionary *)performMaintenancePass;
- (NSDictionary *)runProbationSyncForSIM:(NSString *)uuid progress:(nullable NRMProbationProgress)progress;
/// Restores every SIM and removes every NR Manager file. Used on uninstall.
- (NSDictionary *)performRestoreAllAndPurge;

@end

NS_ASSUME_NONNULL_END
