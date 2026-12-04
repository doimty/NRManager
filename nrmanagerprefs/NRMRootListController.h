#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

#import "../Shared/NRMCore.h"
#import "../Shared/NRMEngine.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *NRMLocalized(NSString *key);

/// What the cells read from and talk back to.
@protocol NRMPageModel <NSObject>
@property (nonatomic, readonly, copy) NSArray<NRMSIM *> *sims;
@property (nonatomic, readonly, nullable) NRMSIM *currentSIM;
@property (nonatomic, readonly) NSInteger currentIndex;
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) BOOL loaded;
@property (nonatomic, readonly, copy, nullable) NSString *loadError;
@property (nonatomic, readonly, copy) NSArray<NSDictionary *> *servingSamples;
- (nullable NSDictionary *)servingSampleForUUID:(NSString *)uuid;
- (NSSet<NSNumber *> *)draftForRAT:(NRMRAT)rat;
- (BOOL)hasUnappliedChanges;
- (nullable NSString *)bannerText;
- (nullable UIColor *)bannerColor;
- (nullable NSString *)bannerSymbol;
- (NSString *)statusTitleForSIM:(NRMSIM *)sim;
- (UIColor *)statusColorForSIM:(NRMSIM *)sim;

- (void)selectSIMAtIndex:(NSInteger)index;
- (void)toggleBand:(NSInteger)band rat:(NRMRAT)rat;
- (void)selectAll:(BOOL)all rat:(NRMRAT)rat;
- (void)applyTapped;
- (void)restoreTapped;
- (void)refreshTapped;
- (void)openRepository;
@end

@interface NRMRootListController : PSListController <NRMPageModel>
@end

NS_ASSUME_NONNULL_END
