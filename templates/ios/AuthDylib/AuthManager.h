//
//  AuthManager.h
//  AuthDylib - 授权管理器
//

#import <Foundation/Foundation.h>

@interface AuthManager : NSObject

+ (instancetype)shared;

// 开始授权验证
- (void)startAuth;

@end
