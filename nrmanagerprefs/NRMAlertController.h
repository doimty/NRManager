#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NRMAlertActionStyle) {
    NRMAlertActionStyleDefault = 0,   // 着色强调胶囊；Return 触发
    NRMAlertActionStyleCancel,        // 中性玻璃胶囊；点背景 / Esc / VoiceOver 退出触发；单独一个时画成着色
    NRMAlertActionStyleDestructive,   // 红色着色胶囊；Return / 点背景 / Esc 都不会触发
};

@interface NRMAlertController : UIViewController
+ (instancetype)alertWithTitle:(nullable NSString *)title message:(nullable NSString *)message;
@property (nonatomic, copy, nullable) NSString *alertTitle;
@property (nonatomic, copy, nullable) NSString *message;
@property (nonatomic, copy, nullable) NSString *symbolName;
@property (nonatomic, strong, nullable) UIColor *symbolTint;
@property (nonatomic, assign) BOOL dismissesOnBackgroundTap; // 默认 YES，只会执行 Cancel
- (void)addActionWithTitle:(NSString *)title style:(NRMAlertActionStyle)style handler:(nullable void (^)(void))handler;
- (void)presentFromViewController:(UIViewController *)presenter;
@end

NS_ASSUME_NONNULL_END
