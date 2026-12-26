//
//  AuthManager.m
//  AuthDylib - 授权流程管理器
//

#import "AuthManager.h"

#import "AuthAlert.h"
#import "AuthAPI.h"
#import "AuthRuntimeConfig.h"
#import "DeviceInfo.h"

#import <stdlib.h>

static NSString * const AuthCompletedDefaultsKey = @"com.yunque.auth.completed";

@interface AuthManager ()

@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, strong) AuthConfigResponse *config;
@property (nonatomic, assign) NSInteger heartbeatInterval;
@property (nonatomic, strong) NSTimer *heartbeatTimer;
@property (nonatomic, assign) BOOL heartbeatInFlight;
@property (nonatomic, assign) NSUInteger authGeneration;
@property (nonatomic, assign) NSUInteger verifyGeneration;
@property (nonatomic, strong) dispatch_block_t verifyTimeoutWorkItem;
@property (nonatomic, assign) BOOL silentAuth;
@property (nonatomic, assign) BOOL terminatingForExpiry;
@property (nonatomic, assign) NSInteger authorizationExpireTime;
@property (nonatomic, strong) dispatch_block_t expiryWorkItem;
@property (nonatomic, copy) NSString *statusNotice;
@property (nonatomic, assign) NSInteger lastCardExpireTime;

- (void)startAuthOnMainThread;
- (void)fetchConfigForGeneration:(NSUInteger)generation;
- (void)checkStatusForGeneration:(NSUInteger)generation;
- (BOOL)hasPersistedAuthorization;
- (void)persistAuthorization;
- (void)clearPersistedAuthorization;
- (void)showInput;
- (void)showStatusForResponse:(AuthStatusResponse *)response;
- (void)showBlockingErrorWithTitle:(NSString *)title
                            message:(NSString *)message
                           retry:(dispatch_block_t)retry;
- (void)completeAuthorization;
- (void)showFirstVerificationSuccess:(NSString *)expireDate;
- (void)verify:(NSString *)cardKey;
- (void)cancelVerifyTimeout;
- (void)unbind:(NSString *)cardKey;
- (void)scheduleExpiryCheckForTimestamp:(NSInteger)expireTime;
- (void)scheduleNextExpiryCheck;
- (void)cancelExpiryCheck;
- (void)terminateForExpiry;
- (void)recheckExpiryBeforeTerminating;
- (void)enforceMemberStatusForGeneration:(NSUInteger)generation;
- (void)exitForMemberExpiry;
- (void)exitForExpiry;
- (void)startHeartbeat;
- (void)stopHeartbeat;
- (void)heartbeatCheck;

@end

@implementation AuthManager

+ (instancetype)shared {
    static AuthManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AuthManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _heartbeatInterval = 60;
    }
    return self;
}

- (void)startAuth {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf startAuthOnMainThread];
        });
        return;
    }
    [self startAuthOnMainThread];
}

- (void)startAuthOnMainThread {
    self.authGeneration += 1;
    self.verifyGeneration += 1;
    [self cancelVerifyTimeout];
    [self stopHeartbeat];
    [self cancelExpiryCheck];

    self.deviceID = [DeviceInfo getUDID];
    self.heartbeatInFlight = NO;
    self.silentAuth = [self hasPersistedAuthorization];
    [[AuthAlert shared] dismiss];
    if (self.silentAuth) {
        NSLog(@"[AuthManager] 静默检查授权状态");
    } else {
        [[AuthAlert shared] showLoadingWithTitle:@"授权验证"
                                         message:@"正在检查授权..."];
    }
    [self fetchConfigForGeneration:self.authGeneration];
}

- (void)fetchConfigForGeneration:(NSUInteger)generation {
    if (generation != self.authGeneration) return;

    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] getAppConfig:[AuthRuntimeConfig serverURL]
                            appKey:[AuthRuntimeConfig appKey]
                        completion:^(AuthConfigResponse *response, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration) return;

        if (error.length > 0) {
            [strongSelf showBlockingErrorWithTitle:@"连接服务器失败"
                                            message:error
                                              retry:^{
                [weakSelf fetchConfigForGeneration:generation];
            }];
            return;
        }
        if (!response) {
            [strongSelf showBlockingErrorWithTitle:@"连接服务器失败"
                                            message:@"服务器没有返回应用配置"
                                              retry:^{
                [weakSelf fetchConfigForGeneration:generation];
            }];
            return;
        }

        strongSelf.config = response;
        [AuthAlert shared].buyURL = response.buyUrl ?: @"";
        [AuthAlert shared].showUnbind = response.showUnbind;
        strongSelf.heartbeatInterval = response.heartbeat > 0 ? response.heartbeat : 60;
        [strongSelf checkStatusForGeneration:generation];
    }];
}

- (void)checkStatusForGeneration:(NSUInteger)generation {
    if (generation != self.authGeneration) return;

    if (!self.silentAuth) {
        [[AuthAlert shared] showLoadingWithTitle:@"授权验证"
                                         message:@"正在检查授权..."];
    }
    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] checkAuthStatus:[AuthRuntimeConfig serverURL]
                               appKey:[AuthRuntimeConfig appKey]
                             deviceID:self.deviceID ?: @""
                           completion:^(AuthStatusResponse *response, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration) return;

        if (error.length > 0) {
            [strongSelf showBlockingErrorWithTitle:@"检查授权失败"
                                            message:error
                                              retry:^{
                [weakSelf checkStatusForGeneration:generation];
            }];
            return;
        }
        if (!response) {
            [strongSelf showBlockingErrorWithTitle:@"检查授权失败"
                                            message:@"服务器没有返回授权状态"
                                              retry:^{
                [weakSelf checkStatusForGeneration:generation];
            }];
            return;
        }

        NSInteger now = (NSInteger)[[NSDate date] timeIntervalSince1970];
        strongSelf.lastCardExpireTime = response.expireTime;
        if (response.expired || (response.expireTime > 0 && response.expireTime <= now)) {
            [strongSelf terminateForExpiry];
            return;
        }

        if (response.authorized) {
            // 卡密有效也可能是会员已到期：授权前强制复核会员套餐。
            [strongSelf enforceMemberStatusForGeneration:generation];
            return;
        }

        if (response.frozen || response.banned) {
            [strongSelf showStatusForResponse:response];
            return;
        }

        [strongSelf showInput];
    }];
}

- (void)showStatusForResponse:(AuthStatusResponse *)response {
    if (response.expired) {
        [self terminateForExpiry];
        return;
    }
    [self clearPersistedAuthorization];
    [self cancelExpiryCheck];
    // 冻结、封禁、禁用、删除或未授权都直接回到卡密验证框；
    // reason 通过 notice 显示在验证框内。
    NSString *reason = [response.reason ?: @"" stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.statusNotice = reason;
    [self showInput];
}

- (void)showInput {
    [self clearPersistedAuthorization];
    [self cancelExpiryCheck];
    self.silentAuth = NO;
    AuthConfigResponse *config = self.config;
    NSString *notice = config.notice ?: @"";
    if (self.statusNotice.length > 0) {
        notice = self.statusNotice;
        self.statusNotice = nil;
    }
    __weak typeof(self) weakSelf = self;
    [AuthAlert shared].onVerify = ^(NSString *cardKey) {
        [weakSelf verify:cardKey];
    };
    [AuthAlert shared].onUnbind = ^(NSString *cardKey) {
        [weakSelf unbind:cardKey];
    };
    [AuthAlert shared].buyURL = config.buyUrl ?: @"";
    [AuthAlert shared].showUnbind = config.showUnbind;
    [[AuthAlert shared] showInputWithTitle:config.popupTitle.length > 0 ? config.popupTitle : @"授权验证"
                                   message:config.popupContent ?: @""
                               placeholder:config.popupPlaceholder.length > 0 ? config.popupPlaceholder : @"请输入卡密"
                                    notice:notice];
}

- (void)showBlockingErrorWithTitle:(NSString *)title
                            message:(NSString *)message
                              retry:(dispatch_block_t)retry {
    __weak typeof(self) weakSelf = self;
    [[AuthAlert shared] showBlockingMessageWithTitle:title
                                             message:message.length > 0 ? message : @"未知错误"
                                         buttonTitle:@"重试"
                                              action:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (retry) retry();
    }];
}

- (void)completeAuthorization {
    [self persistAuthorization];
    self.verifyGeneration += 1;
    [self cancelVerifyTimeout];
    [[AuthAlert shared] dismiss];
    [self startHeartbeat];
}

- (void)showFirstVerificationSuccess:(NSString *)expireDate {
    [self persistAuthorization];
    NSUInteger generation = self.verifyGeneration;
    [self cancelVerifyTimeout];
    [[AuthAlert shared] showSuccessWithExpireDate:expireDate];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.verifyGeneration) return;
        [strongSelf completeAuthorization];
    });
}

- (BOOL)hasPersistedAuthorization {
    return [[NSUserDefaults standardUserDefaults] boolForKey:AuthCompletedDefaultsKey];
}

- (void)persistAuthorization {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:AuthCompletedDefaultsKey];
    [defaults synchronize];
}

- (void)clearPersistedAuthorization {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:AuthCompletedDefaultsKey];
    [defaults synchronize];
}

- (void)scheduleExpiryCheckForTimestamp:(NSInteger)expireTime {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf scheduleExpiryCheckForTimestamp:expireTime];
        });
        return;
    }

    [self cancelExpiryCheck];
    self.authorizationExpireTime = expireTime;
    [self scheduleNextExpiryCheck];
}

- (void)scheduleNextExpiryCheck {
    if (self.terminatingForExpiry || self.authorizationExpireTime <= 0) {
        return;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval remaining = (NSTimeInterval)self.authorizationExpireTime - now;
    if (remaining <= 0) {
        [self terminateForExpiry];
        return;
    }

    // 长有效期分段检查，避免设备时间被调整后仍长时间放行。
    NSTimeInterval delay = MIN(remaining, 3600.0);
    __weak typeof(self) weakSelf = self;
    dispatch_block_t workItem = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.terminatingForExpiry) return;
        strongSelf.expiryWorkItem = nil;
        // 本地时间已到点，但服务器可能已经续期；先复核，确认到期才退出。
        [strongSelf recheckExpiryBeforeTerminating];
    });
    self.expiryWorkItem = workItem;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
        dispatch_get_main_queue(),
        workItem
    );
}

- (void)cancelExpiryCheck {
    if (self.expiryWorkItem) {
        dispatch_block_cancel(self.expiryWorkItem);
        self.expiryWorkItem = nil;
    }
    self.authorizationExpireTime = 0;
}

- (void)recheckExpiryBeforeTerminating {
    NSUInteger generation = self.authGeneration;
    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] checkAuthStatus:[AuthRuntimeConfig serverURL]
                               appKey:[AuthRuntimeConfig appKey]
                             deviceID:self.deviceID ?: @""
                           completion:^(AuthStatusResponse *response, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration
            || strongSelf.terminatingForExpiry) return;

        NSInteger now = (NSInteger)[[NSDate date] timeIntervalSince1970];
        if (response) {
            strongSelf.lastCardExpireTime = response.expireTime;
        }
        BOOL cardUnavailable = !response || !response.authorized
            || response.expired
            || (response.expireTime > 0 && response.expireTime <= now);
        if (cardUnavailable) {
            // 卡密到期不等于会员到期：由 terminateForExpiry 区分，会员到期才退出。
            [strongSelf terminateForExpiry];
            return;
        }
        // 卡密仍有效（服务器可能已续期）：更新到期时间并继续正常使用。
        [strongSelf scheduleExpiryCheckForTimestamp:response.expireTime];
    }];
}

- (void)terminateForExpiry {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf terminateForExpiry];
        });
        return;
    }
    if (self.terminatingForExpiry) return;

    // 卡密到期不等于会员到期：先查询会员套餐状态。
    // 会员仍有效时只弹出卡密验证框；会员到期时才退出应用。
    NSUInteger generation = self.authGeneration;
    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] checkMemberStatus:[AuthRuntimeConfig serverURL]
                                 appKey:[AuthRuntimeConfig appKey]
                               deviceID:self.deviceID ?: @""
                             completion:^(BOOL memberExpired, NSInteger expireTime, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration) return;
        if (error.length > 0) {
            // 不能确认会员状态时只回到验证框，避免误杀应用。
            [strongSelf showInput];
            return;
        }
        if (!memberExpired) {
            [strongSelf showInput];
            return;
        }
        [strongSelf exitForMemberExpiry];
    }];
}

- (void)exitForMemberExpiry {
    if (self.terminatingForExpiry) return;
    self.terminatingForExpiry = YES;
    self.authGeneration += 1;
    self.verifyGeneration += 1;
    [self cancelVerifyTimeout];
    [self stopHeartbeat];
    [self cancelExpiryCheck];
    [self clearPersistedAuthorization];

    __weak typeof(self) weakSelf = self;
    [[AuthAlert shared] showBlockingMessageWithTitle:@"会员已到期"
                                             message:@"会员已到期，应用将退出"
                                         buttonTitle:@"已续期，重试"
                                              action:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.terminatingForExpiry = NO;
        [strongSelf recheckExpiryBeforeTerminating];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf exitForExpiry];
    });
}

- (void)enforceMemberStatusForGeneration:(NSUInteger)generation {
    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] checkMemberStatus:[AuthRuntimeConfig serverURL]
                                 appKey:[AuthRuntimeConfig appKey]
                               deviceID:self.deviceID ?: @""
                             completion:^(BOOL memberExpired, NSInteger expireTime, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration
            || strongSelf.terminatingForExpiry) return;

        if (memberExpired) {
            [strongSelf exitForMemberExpiry];
            return;
        }
        // 会员有效（或无法确认时按卡密状态放行）：
        [strongSelf scheduleExpiryCheckForTimestamp:strongSelf.lastCardExpireTime];
        [strongSelf completeAuthorization];
    }];
}

- (void)exitForExpiry {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            exit(0);
        });
        return;
    }
    exit(0);
}

- (void)verify:(NSString *)cardKey {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf verify:cardKey];
        });
        return;
    }

    NSString *trimmedCardKey = [cardKey ?: @"" stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmedCardKey.length == 0) {
        [[AuthAlert shared] showInputError:@"请输入卡密"];
        return;
    }

    NSUInteger generation = ++self.verifyGeneration;
    [self cancelVerifyTimeout];
    [[AuthAlert shared] setBusy:YES];

    __weak typeof(self) weakSelf = self;
    dispatch_block_t timeoutWorkItem = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.verifyGeneration) return;
        strongSelf.verifyGeneration += 1;
        strongSelf.verifyTimeoutWorkItem = nil;
        [[AuthAlert shared] showInputError:@"验证请求超时，请检查网络后重试"];
    });
    self.verifyTimeoutWorkItem = timeoutWorkItem;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), timeoutWorkItem);

    [[AuthAPI shared] verifyCard:[AuthRuntimeConfig serverURL]
                          appKey:[AuthRuntimeConfig appKey]
                        deviceID:self.deviceID ?: @""
                         cardKey:trimmedCardKey
                      completion:^(AuthVerifyResponse *response, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.verifyGeneration) return;

        [strongSelf cancelVerifyTimeout];
        if (error.length > 0) {
            [[AuthAlert shared] showInputError:error];
            return;
        }
        if (!response) {
            [[AuthAlert shared] showInputError:@"服务器没有返回验证结果"];
            return;
        }
        NSInteger now = (NSInteger)[[NSDate date] timeIntervalSince1970];
        strongSelf.lastCardExpireTime = response.expireTime;
        if (response.expired || (response.expireTime > 0 && response.expireTime <= now)) {
            [strongSelf terminateForExpiry];
            return;
        }
        if (response.success) {
            strongSelf.lastCardExpireTime = response.expireTime;
            [strongSelf scheduleExpiryCheckForTimestamp:response.expireTime];
            [strongSelf showFirstVerificationSuccess:response.expireDate];
            return;
        }

        NSString *message = [response.message ?: @"" stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [[AuthAlert shared] showInputError:message.length > 0 ? message : @"卡密错误"];
    }];
}

- (void)cancelVerifyTimeout {
    if (self.verifyTimeoutWorkItem) {
        dispatch_block_cancel(self.verifyTimeoutWorkItem);
        self.verifyTimeoutWorkItem = nil;
    }
}

- (void)unbind:(NSString *)cardKey {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf unbind:cardKey];
        });
        return;
    }

    NSString *trimmedCardKey = [cardKey ?: @"" stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmedCardKey.length == 0) {
        [[AuthAlert shared] showInputError:@"请输入卡密"];
        return;
    }

    NSUInteger generation = ++self.verifyGeneration;
    [self cancelVerifyTimeout];
    [[AuthAlert shared] setBusy:YES];

    __weak typeof(self) weakSelf = self;
    dispatch_block_t timeoutWorkItem = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.verifyGeneration) return;
        strongSelf.verifyGeneration += 1;
        strongSelf.verifyTimeoutWorkItem = nil;
        [[AuthAlert shared] showInputError:@"解绑请求超时，请检查网络后重试"];
    });
    self.verifyTimeoutWorkItem = timeoutWorkItem;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), timeoutWorkItem);

    [[AuthAPI shared] unbindCard:[AuthRuntimeConfig serverURL]
                           appKey:[AuthRuntimeConfig appKey]
                         deviceID:self.deviceID ?: @""
                          cardKey:trimmedCardKey
                       completion:^(BOOL success, NSString *message) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.verifyGeneration) return;
        [strongSelf cancelVerifyTimeout];

        if (!success) {
            [[AuthAlert shared] showInputError:message.length > 0 ? message : @"解绑失败，请重试"];
            return;
        }

        // 解绑成功：当前设备不再保持授权，回到卡密输入状态并提示。
        [strongSelf stopHeartbeat];
        [strongSelf cancelExpiryCheck];
        [strongSelf clearPersistedAuthorization];
        [strongSelf showInput];
        [[AuthAlert shared] showInputSuccess:message.length > 0 ? message : @"解绑成功"];
    }];
}

- (void)startHeartbeat {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf startHeartbeat];
        });
        return;
    }

    [self stopHeartbeat];
    self.heartbeatInFlight = NO;
    NSTimeInterval interval = self.heartbeatInterval > 0 ? self.heartbeatInterval : 60;
    self.heartbeatTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                          target:self
                                                        selector:@selector(heartbeatCheck)
                                                        userInfo:nil
                                                         repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.heartbeatTimer forMode:NSRunLoopCommonModes];
}

- (void)stopHeartbeat {
    if (self.heartbeatTimer) {
        [self.heartbeatTimer invalidate];
        self.heartbeatTimer = nil;
    }
    self.heartbeatInFlight = NO;
}

- (void)heartbeatCheck {
    if (self.heartbeatInFlight) return;
    self.heartbeatInFlight = YES;

    NSUInteger generation = self.authGeneration;
    __weak typeof(self) weakSelf = self;
    [[AuthAPI shared] checkAuthStatus:[AuthRuntimeConfig serverURL]
                               appKey:[AuthRuntimeConfig appKey]
                             deviceID:self.deviceID ?: @""
                           completion:^(AuthStatusResponse *response, NSString *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.authGeneration) return;
        strongSelf.heartbeatInFlight = NO;

        if (error.length > 0) {
            [strongSelf stopHeartbeat];
            [strongSelf showBlockingErrorWithTitle:@"授权连接中断"
                                            message:error
                                              retry:^{
                [weakSelf checkStatusForGeneration:generation];
            }];
            return;
        }
        if (!response) {
            [strongSelf stopHeartbeat];
            [strongSelf showBlockingErrorWithTitle:@"授权连接中断"
                                            message:@"服务器没有返回授权状态"
                                              retry:^{
                [weakSelf checkStatusForGeneration:generation];
            }];
            return;
        }
        NSInteger now = (NSInteger)[[NSDate date] timeIntervalSince1970];
        strongSelf.lastCardExpireTime = response.expireTime;
        if (response.expired || (response.expireTime > 0 && response.expireTime <= now)) {
            [strongSelf terminateForExpiry];
            return;
        }
        if (response.authorized) {
            // 会员到期时即使卡密有效也必须退出。
            [strongSelf enforceMemberStatusForGeneration:generation];
            return;
        }

        [strongSelf stopHeartbeat];
        if (response.frozen || response.banned) {
            [strongSelf showStatusForResponse:response];
        } else {
            [strongSelf showInput];
        }
    }];
}

@end
