#import "AuthManager.h"

#import "DeviceInfo.h"
#import "AuthAPI.h"
#import "AuthAlert.h"
#import "AuthRuntimeConfig.h"

@interface AuthManager ()
@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, assign) NSInteger heartbeatInterval;
@property (nonatomic, strong) NSTimer *heartbeatTimer;
@property (nonatomic, assign) NSUInteger verifyGeneration;
@property (nonatomic, strong) dispatch_block_t verifyTimeoutWorkItem;
- (void)cancelVerifyTimeout;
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
    if (self) { _heartbeatInterval = 60; }
    return self;
}

- (void)startAuth {
    self.deviceID = [DeviceInfo getUDID];
    [self fetchConfig];
}

- (void)fetchConfig {
    __weak typeof(self) ws = self;
    [[AuthAPI shared] getAppConfig:[AuthRuntimeConfig serverURL] appKey:[AuthRuntimeConfig appKey] completion:^(AuthConfigResponse *resp, NSString *err) {
        if (err) { [[AuthAlert shared] showConfigError:err]; return; }
        self.heartbeatInterval = resp.heartbeat > 0 ? resp.heartbeat : 60;
        [AuthAlert shared].title = resp.popupTitle;
        [AuthAlert shared].content = resp.popupContent;
        [AuthAlert shared].notice = resp.notice;
        [AuthAlert shared].placeholder = resp.popupPlaceholder;
        [self checkStatus];
    }];
    [AuthAlert shared].onRetry = ^{
        [ws fetchConfig];
    };
}

- (void)checkStatus {
    [[AuthAPI shared] checkAuthStatus:[AuthRuntimeConfig serverURL] appKey:[AuthRuntimeConfig appKey] deviceID:self.deviceID completion:^(AuthStatusResponse *resp, NSString *err) {
        if (err) { [self showInput]; return; }
        if (resp.authorized) { [self showSuccess:resp]; }
        else if (resp.frozen) { [[AuthAlert shared] showFrozenWithReason:resp.reason]; }
        else if (resp.banned) { [[AuthAlert shared] showBannedWithReason:resp.reason]; }
        else if (resp.expired) { [[AuthAlert shared] showExpired]; }
        else { [self showInput]; }
    }];
}

- (void)showInput {
    __weak typeof(self) ws = self;
    [AuthAlert shared].onVerify = ^(NSString *key) { [ws verify:key]; };
    [[AuthAlert shared] showInputAlert];
}

- (void)verify:(NSString *)key {
    NSUInteger generation = ++self.verifyGeneration;
    [self cancelVerifyTimeout];
    __weak typeof(self) ws = self;
    dispatch_block_t timeoutWorkItem = dispatch_block_create(0, ^{
        if (generation != ws.verifyGeneration) return;
        ws.verifyGeneration += 1;
        ws.verifyTimeoutWorkItem = nil;
        [[AuthAlert shared] showError:@"验证请求超时，请检查网络后重试"];
    });
    self.verifyTimeoutWorkItem = timeoutWorkItem;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), timeoutWorkItem);

    [[AuthAPI shared] verifyCard:[AuthRuntimeConfig serverURL] appKey:[AuthRuntimeConfig appKey] deviceID:self.deviceID cardKey:key completion:^(AuthVerifyResponse *resp, NSString *err) {
        if (generation != self.verifyGeneration) return;
        [self cancelVerifyTimeout];
        if (err.length > 0) {
            [[AuthAlert shared] showError:err];
            return;
        }
        if (!resp) {
            [[AuthAlert shared] showError:@"服务器无响应"];
            return;
        }
        if (resp.success) {
            [[AuthAlert shared] showSuccessWithExpireDate:resp.expireDate
                                            activateDate:resp.activateDate
                                               totalDays:resp.totalDays
                                              remainDays:resp.remainDays];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [self startHB]; });
        } else {
            NSString *detail = [resp.message stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (detail.length == 0) detail = @"卡密错误";
            [[AuthAlert shared] showCardError:detail];
        }
    }];
}

- (void)cancelVerifyTimeout {
    [self.verifyTimeoutWorkItem cancel];
    self.verifyTimeoutWorkItem = nil;
}

- (void)showSuccess:(AuthStatusResponse *)s {
    [[AuthAlert shared] showSuccessWithExpireDate:s.expireDate
                                    activateDate:s.activateDate
                                       totalDays:s.totalDays
                                      remainDays:s.remainDays
                                  allowSwitchCard:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self startHB]; });
}

- (void)startHB {
    [self stopHB];
    self.heartbeatTimer = [NSTimer scheduledTimerWithTimeInterval:self.heartbeatInterval target:self selector:@selector(hbCheck) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.heartbeatTimer forMode:NSRunLoopCommonModes];
}

- (void)stopHB { if (self.heartbeatTimer) { [self.heartbeatTimer invalidate]; self.heartbeatTimer = nil; } }

- (void)hbCheck {
    [[AuthAPI shared] checkAuthStatus:[AuthRuntimeConfig serverURL] appKey:[AuthRuntimeConfig appKey] deviceID:self.deviceID completion:^(AuthStatusResponse *resp, NSString *err) {
        if (err) return;
        if (!resp.authorized) {
            [self stopHB];
            if (resp.frozen) [[AuthAlert shared] showFrozenWithReason:resp.reason];
            else if (resp.banned) [[AuthAlert shared] showBannedWithReason:resp.reason];
            else if (resp.expired) [[AuthAlert shared] showExpired];
            else [self showInput];
        }
    }];
}

@end
