#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Serving-cell reader (Cell Monitor). Read-only; never writes to the modem.
//
// A sample is a dictionary:
//   uuid      subscription UUID
//   slot      @1 / @2
//   dataSIM   @YES on the current data line
//   carrier   carrier name, when known
//   rat       @"NR", @"LTE", @"other" or @"none"
//   band      serving band of the highest RAT (NR beats its LTE anchor)
//   lteBand   LTE anchor band in NSA, when reported
//   registered @YES/@NO when known
//   sampledAt ms since epoch

FOUNDATION_EXPORT NSString *const NRMServingDidUpdateNotification; // NSNotification, main queue

typedef NS_OPTIONS(NSUInteger, NRMSampleOptions) {
    NRMSampleAllSIMs = 0,
    NRMSampleDataSIMOnly = 1 << 0, // sample only the data SIM; others keep their last sample
    NRMSampleNoMeasure = 1 << 1,   // skip refreshCellMonitor, read the cell info CommCenter already has
};

@interface NRMServing : NSObject
+ (instancetype)shared;
/// Last samples, one per present SIM, ordered by slot. Never nil.
@property (nonatomic, readonly, copy) NSArray<NSDictionary *> *samples;
/// Samples every present SIM off the main thread; completion on main.
/// Overlapping requests coalesce into one sweep.
- (void)refreshWithCompletion:(void (^_Nullable)(NSArray<NSDictionary *> *samples))completion;
/// Same, with a scope and a per-call timeout. A request that arrives during a
/// sweep is never dropped: it runs once more when the sweep ends (requests
/// queued meanwhile merge into the heavier of them).
- (void)refreshWithOptions:(NRMSampleOptions)options timeout:(NSTimeInterval)timeout
                    reason:(nullable NSString *)reason
                completion:(void (^_Nullable)(NSArray<NSDictionary *> *samples))completion;
/// Blocking sample of one subscription (bounded by a few seconds).
- (nullable NSDictionary *)sampleSubscriptionUUID:(NSString *)uuid;
@end

/// "n78", "B3", or nil.
FOUNDATION_EXPORT NSString *_Nullable NRMServingBandText(NSDictionary *_Nullable sample);

NS_ASSUME_NONNULL_END
