//
//  AuthAlert.h
//  AuthDylib - 单实例授权遮罩
//

#import <Foundation/Foundation.h>

@interface AuthAlert : NSObject

+ (instancetype)shared;

@property (nonatomic, copy) void (^onVerify)(NSString *cardKey);

- (void)showLoadingWithTitle:(NSString *)title message:(NSString *)message;
- (void)showInputWithTitle:(NSString *)title
                   message:(NSString *)message
               placeholder:(NSString *)placeholder
                    notice:(NSString *)notice;
- (void)showSuccessWithExpireDate:(NSString *)expireDate;
- (void)showInputError:(NSString *)message;
- (void)setBusy:(BOOL)busy;
- (void)showBlockingMessageWithTitle:(NSString *)title
                             message:(NSString *)message
                         buttonTitle:(NSString *)buttonTitle
                              action:(void (^)(void))action;
- (void)dismiss;

@end
