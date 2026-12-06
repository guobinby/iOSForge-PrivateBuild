//
//  Main.m
//  AuthDylib - 轻量入口
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "AuthManager.h"

static void scheduleAuthStart(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSLog(@"[AuthDylib] 启动授权验证");
            [[AuthManager shared] startAuth];
        });
    });
}

__attribute__((constructor))
static void AuthDylibInitialize(void) {
    @autoreleasepool {
        NSLog(@"[AuthDylib] ========== 初始化 ==========");

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserverForName:UIApplicationDidFinishLaunchingNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            scheduleAuthStart();
        }];
        [center addObserverForName:UIApplicationDidBecomeActiveNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            scheduleAuthStart();
        }];

        // 兼容宿主未发送通知或注入时机较晚的情况。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            scheduleAuthStart();
        });

        NSLog(@"[AuthDylib] ========== 加载完成 ==========");
    }
}
