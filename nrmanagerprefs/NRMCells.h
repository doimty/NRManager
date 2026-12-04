#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>

#import "NRMRootListController.h"

NS_ASSUME_NONNULL_BEGIN

/// Base for every row on the page: a transparent table cell that draws its own
/// frosted-glass card (blur material, hairline edge, soft shadow), so no system
/// grouped background shows through in either appearance.
///
/// Layout is manual. `heightForKind:width:model:` takes the cell's contentView
/// width, and every subclass computes its height from the same metrics
/// functions its layout uses, so the two can never disagree. Layout only sets
/// frames: nothing in layoutSubviews creates views or touches the cell's
/// background, which is what hung Settings in 2.0.0.
@interface NRMCardCell : PSTableCell
@property (nonatomic, weak, nullable) id<NRMPageModel> model;
@property (nonatomic, copy) NSString *kind;
/// The card's content view: every card subview goes here. It is clipped to the
/// card's rounded shape on all four corners.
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

/// Soft, appearance-adaptive gradient used as the table's background view, so
/// the frosted cards have something to blur.
@interface NRMBackdropView : UIView
@end

NS_ASSUME_NONNULL_END
