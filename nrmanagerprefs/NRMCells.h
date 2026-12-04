#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>

#import "NRMRootListController.h"

NS_ASSUME_NONNULL_BEGIN

/// Base for every row on the page: a transparent table cell that draws its own
/// rounded card, so no system grouped background shows through in either
/// appearance. Layout is manual and height is computed from the same fonts, so
/// Dynamic Type sizes the page instead of clipping it.
@interface NRMCardCell : PSTableCell
@property (nonatomic, weak, nullable) id<NRMPageModel> model;
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, strong) UIView *card;
+ (CGFloat)heightForKind:(NSString *)kind width:(CGFloat)width model:(id<NRMPageModel>)model;
- (void)reloadFromModel;
@end

@interface NRMHeaderCell : NRMCardCell
@end

@interface NRMSIMSelectorCell : NRMCardCell
@end

@interface NRMStatusCell : NRMCardCell
@end

@interface NRMBannerCell : NRMCardCell
@end

@interface NRMBandGridCell : NRMCardCell
@end

@interface NRMActionCell : NRMCardCell
@end

@interface NRMAboutCell : NRMCardCell
@end

NS_ASSUME_NONNULL_END
