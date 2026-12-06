//
//  AuthAlert.h
//  AuthDylib - 全局自适应授权弹窗
//

#import <UIKit/UIKit.h>

@interface AuthAlert : NSObject

// 单例
+ (instancetype)shared;

// 配置
@property (nonatomic, copy) NSString *title;        // 标题
@property (nonatomic, copy) NSString *content;      // 内容
@property (nonatomic, copy) NSString *notice;       // 公告
@property (nonatomic, copy) NSString *placeholder;  // 输入框提示

// 验证回调
@property (nonatomic, copy) void(^onVerify)(NSString *cardKey);

// 配置错误后的重新检测回调
@property (nonatomic, copy) void(^onRetry)(void);

// 显示卡密输入弹窗（不可取消）
- (void)showInputAlert;

// 显示授权成功信息（用户点击“进入应用”后关闭）
- (void)showSuccessWithExpireDate:(NSString *)expireDate
                     activateDate:(NSString *)activateDate
                        totalDays:(NSInteger)totalDays
                       remainDays:(NSInteger)remainDays;

// 显示自动授权成功信息，并提供主动更换卡密入口
- (void)showSuccessWithExpireDate:(NSString *)expireDate
                     activateDate:(NSString *)activateDate
                        totalDays:(NSInteger)totalDays
                       remainDays:(NSInteger)remainDays
                  allowSwitchCard:(BOOL)allowSwitchCard;

// 显示验证失败（带重试按钮）
- (void)showError:(NSString *)message;

// 显示卡密错误（带重试按钮）
- (void)showCardError:(NSString *)message;

// 显示冻结状态（带重新验证按钮）
- (void)showFrozenWithReason:(NSString *)reason;

// 显示封禁状态（带重新验证按钮）
- (void)showBannedWithReason:(NSString *)reason;

// 显示过期状态（带重新验证按钮）
- (void)showExpired;

// 显示配置错误（不可关闭）
- (void)showConfigError:(NSString *)message;

// 关闭弹窗
- (void)dismiss;

@end
