//
//  Main.m
//  AuthDylib - 入口文件
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AuthManager.h"

static BOOL _authStarted = NO;

#pragma mark - 启动授权

static void startAuth(void) {
    if (_authStarted) return;
    _authStarted = YES;
    
    NSLog(@"[AuthDylib] 启动授权验证");
    [[AuthManager shared] startAuth];
}

#pragma mark - Hook AppDelegate

static IMP _originalDidFinishLaunching = NULL;

static BOOL hooked_didFinishLaunching(id self, SEL _cmd, UIApplication *app, NSDictionary *options) {
    BOOL result = YES;
    if (_originalDidFinishLaunching) {
        result = ((BOOL(*)(id, SEL, UIApplication *, NSDictionary *))_originalDidFinishLaunching)(self, _cmd, app, options);
    }
    
    // 延迟启动，确保 UI 已准备好
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        startAuth();
    });
    
    return result;
}

#pragma mark - Hook SceneDelegate

static IMP _originalSceneWillConnect = NULL;

static void hooked_sceneWillConnect(id self, SEL _cmd, id scene, id session, id options) {
    if (_originalSceneWillConnect) {
        ((void(*)(id, SEL, id, id, id))_originalSceneWillConnect)(self, _cmd, scene, session, options);
    }
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        startAuth();
    });
}

#pragma mark - Swizzle 方法

static void swizzleMethod(Class cls, SEL selector, IMP newImp, IMP *originalImp) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method) {
        *originalImp = method_setImplementation(method, newImp);
        NSLog(@"[AuthDylib] Hooked %@ in %@", NSStringFromSelector(selector), NSStringFromClass(cls));
    }
}

#pragma mark - 构造函数

__attribute__((constructor))
static void authDylibInit(void) {
    NSLog(@"[AuthDylib] ========== 初始化 ==========");
    
    @autoreleasepool {
        // 常见的 AppDelegate 类名
        NSArray *appDelegateNames = @[
            @"AppDelegate",
            @"MicroMessengerAppDelegate",
            @"QQAppDelegate",
            @"TBAppDelegate",
            @"JDAppDelegate",
            @"WBAppDelegate",
            @"DYAppDelegate",
            @"AWEAppDelegate"
        ];
        
        BOOL hooked = NO;
        
        // 尝试 Hook 已知的 AppDelegate
        for (NSString *name in appDelegateNames) {
            Class cls = NSClassFromString(name);
            if (cls) {
                Method m = class_getInstanceMethod(cls, @selector(application:didFinishLaunchingWithOptions:));
                if (m) {
                    swizzleMethod(cls, @selector(application:didFinishLaunchingWithOptions:),
                                  (IMP)hooked_didFinishLaunching, &_originalDidFinishLaunching);
                    hooked = YES;
                    break;
                }
            }
        }
        
        // 如果没找到，遍历所有类
        if (!hooked) {
            unsigned int count = 0;
            Class *classes = objc_copyClassList(&count);
            
            for (unsigned int i = 0; i < count; i++) {
                Class cls = classes[i];
                if (cls && class_conformsToProtocol(cls, @protocol(UIApplicationDelegate))) {
                    Method m = class_getInstanceMethod(cls, @selector(application:didFinishLaunchingWithOptions:));
                    if (m) {
                        swizzleMethod(cls, @selector(application:didFinishLaunchingWithOptions:),
                                      (IMP)hooked_didFinishLaunching, &_originalDidFinishLaunching);
                        hooked = YES;
                        break;
                    }
                }
            }
            free(classes);
        }
        
        // Hook SceneDelegate (iOS 13+)
        NSArray *sceneDelegateNames = @[@"SceneDelegate", @"MicroMessengerSceneDelegate", @"AWESceneDelegate"];
        for (NSString *name in sceneDelegateNames) {
            Class cls = NSClassFromString(name);
            if (cls) {
                Method m = class_getInstanceMethod(cls, @selector(scene:willConnectToSession:options:));
                if (m) {
                    swizzleMethod(cls, @selector(scene:willConnectToSession:options:),
                                  (IMP)hooked_sceneWillConnect, &_originalSceneWillConnect);
                    break;
                }
            }
        }
        
        // 备用方案：监听通知
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                startAuth();
            });
        }];
        
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            startAuth();
        }];
    }
    
    NSLog(@"[AuthDylib] ========== 加载完成 ==========");
}
