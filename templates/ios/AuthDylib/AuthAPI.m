#import "AuthAPI.h"

@implementation AuthConfigResponse
@end

@implementation AuthStatusResponse
@end

@implementation AuthVerifyResponse
@end

@interface AuthAPI () <NSURLSessionDelegate>
@property (nonatomic, strong) NSURLSession *session;
@end

static NSString *AuthNormalizedServerURL(NSString *serverURL) {
    if (![serverURL isKindOfClass:[NSString class]]) {
        return @"";
    }
    NSString *value = [serverURL stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([value hasSuffix:@"/"]) {
        value = [value substringToIndex:value.length - 1];
    }
    return value;
}

static NSURL *AuthAPIURL(NSString *serverURL, NSString *path, NSArray<NSURLQueryItem *> *queryItems) {
    NSString *baseURL = AuthNormalizedServerURL(serverURL);
    if (baseURL.length == 0 || path.length == 0) {
        return nil;
    }
    NSURL *endpoint = [NSURL URLWithString:[baseURL stringByAppendingString:path]];
    if (!endpoint) {
        return nil;
    }
    NSURLComponents *components = [NSURLComponents componentsWithURL:endpoint resolvingAgainstBaseURL:NO];
    if (!components) {
        return nil;
    }
    if (queryItems.count > 0) {
        components.queryItems = queryItems;
    }
    return components.URL;
}

@implementation AuthAPI

+ (instancetype)shared {
    static AuthAPI *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AuthAPI alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _timeout = 15.0;
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = _timeout;
        config.timeoutIntervalForResource = _timeout * 2;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    }
    return self;
}

- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    if ([challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        NSURLCredential *credential = [NSURLCredential credentialForTrust:challenge.protectionSpace.serverTrust];
        completionHandler(NSURLSessionAuthChallengeUseCredential, credential);
    } else {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    }
}

- (void)getAppConfig:(NSString *)serverURL appKey:(NSString *)appKey completion:(AuthConfigCallback)completion {
    NSURL *url = AuthAPIURL(
        serverURL,
        @"/index.php/api/iosauth/getAppConfig",
        @[[NSURLQueryItem queryItemWithName:@"app_key" value:appKey ?: @""]]
    );
    
    NSLog(@"[AuthAPI] 请求配置: %@", url.absoluteString);
    
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"无效的服务器地址"); });
        return;
    }
    
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *urlResp, NSError *error) {
        NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)urlResp;
        NSLog(@"[AuthAPI] HTTP状态码: %ld", (long)httpResp.statusCode);
        
        if (error) {
            NSLog(@"[AuthAPI] 网络错误: %@ (code: %ld)", error.localizedDescription, (long)error.code);
            NSString *errMsg = @"无法连接到服务器";
            if (error.code == -1022) {
                errMsg = @"ATS阻止HTTP请求";
            } else if (error.code == -1009) {
                errMsg = @"无网络连接";
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, errMsg); });
            return;
        }
        
        if (!data || data.length == 0) {
            NSLog(@"[AuthAPI] 无数据返回");
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"服务器无响应"); });
            return;
        }
        
        NSLog(@"[AuthAPI] 数据长度: %lu bytes", (unsigned long)data.length);
        NSString *responseStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!responseStr) {
            responseStr = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
        }
        NSLog(@"[AuthAPI] 响应内容: %@", responseStr ?: @"(无法解码)");
        
        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        
        if (jsonError || ![json isKindOfClass:[NSDictionary class]]) {
            NSLog(@"[AuthAPI] JSON解析失败: %@", jsonError.localizedDescription);
            NSLog(@"[AuthAPI] 原始数据(hex): %@", [data description]);
            NSLog(@"[AuthAPI] 实际请求URL: %@", httpResp.URL.absoluteString);
            NSString *errDetail = [NSString stringWithFormat:@"[%ld] URL:%@", (long)httpResp.statusCode, httpResp.URL.absoluteString ?: @"nil"];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, errDetail); });
            return;
        }
        
        NSInteger code = [json[@"code"] integerValue];
        if (code != 1) {
            NSString *msg = json[@"msg"] ?: @"应用标识无效";
            NSLog(@"[AuthAPI] 服务器返回错误: %@", msg);
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, msg); });
            return;
        }
        
        NSDictionary *dataDict = json[@"data"];
        AuthConfigResponse *resp = [[AuthConfigResponse alloc] init];
        resp.popupTitle = dataDict[@"popup_title"] ?: @"授权验证";
        resp.popupContent = dataDict[@"popup_content"] ?: @"";
        resp.popupPlaceholder = dataDict[@"popup_placeholder"] ?: @"请输入卡密";
        resp.notice = dataDict[@"notice"] ?: @"";
        resp.buyUrl = [dataDict[@"buy_url"] isKindOfClass:[NSString class]]
            ? dataDict[@"buy_url"] : @"";
        resp.showUnbind = [dataDict[@"show_unbind"] boolValue];
        resp.heartbeat = [dataDict[@"heartbeat"] integerValue] ?: 60;
        
        NSLog(@"[AuthAPI] 配置获取成功");
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(resp, nil); });
    }];
    [task resume];
}

- (void)checkAuthStatus:(NSString *)serverURL appKey:(NSString *)appKey deviceID:(NSString *)deviceID completion:(AuthStatusCallback)completion {
    NSURL *url = AuthAPIURL(
        serverURL,
        @"/index.php/api/iosauth/checkAuth",
        @[
        [NSURLQueryItem queryItemWithName:@"app_key" value:appKey],
        [NSURLQueryItem queryItemWithName:@"device_id" value:deviceID]
        ]
    );
    
    NSLog(@"[AuthAPI] 检查授权: %@", url.absoluteString);
    
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"无效的服务器地址"); });
        return;
    }
    
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *urlResp, NSError *error) {
        if (error) {
            NSLog(@"[AuthAPI] 网络错误: %@", error.localizedDescription);
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"网络连接失败"); });
            return;
        }
        
        if (!data) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"服务器无响应"); });
            return;
        }
        
        NSString *responseStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSLog(@"[AuthAPI] 响应内容: %@", responseStr);
        
        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        
        if (jsonError) {
            NSLog(@"[AuthAPI] JSON解析失败: %@", jsonError);
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, @"数据解析错误"); });
            return;
        }
        
        NSDictionary *dataDict = json[@"data"];
        AuthStatusResponse *resp = [[AuthStatusResponse alloc] init];
        resp.authorized = [dataDict[@"authorized"] boolValue];
        resp.frozen = [dataDict[@"frozen"] boolValue];
        resp.banned = [dataDict[@"banned"] boolValue];
        resp.expired = [dataDict[@"expired"] boolValue];
        resp.reason = dataDict[@"reason"] ?: @"";
        resp.expireTime = [dataDict[@"expire_time"] integerValue];
        resp.expireDate = dataDict[@"expire_date"] ?: @"";
        resp.activateDate = dataDict[@"activate_date"] ?: @"";
        resp.totalDays = [dataDict[@"total_days"] integerValue];
        resp.remainDays = [dataDict[@"remain_days"] integerValue];
        
        NSLog(@"[AuthAPI] 授权状态: authorized=%d", resp.authorized);
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(resp, nil); });
    }];
    [task resume];
}

- (void)verifyCard:(NSString *)serverURL appKey:(NSString *)appKey deviceID:(NSString *)deviceID cardKey:(NSString *)cardKey completion:(AuthVerifyCallback)completion {
    NSURL *url = AuthAPIURL(serverURL, @"/index.php/api/iosauth/verify", @[]);
    
    NSLog(@"[AuthAPI] 验证卡密: %@", url.absoluteString);
    
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            AuthVerifyResponse *resp = [[AuthVerifyResponse alloc] init];
            resp.success = NO;
            resp.message = @"无效的服务器地址";
            if (completion) completion(resp, nil);
        });
        return;
    }
    
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = self.timeout;
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    
    NSString *body = [NSString stringWithFormat:@"app_key=%@&card_key=%@&device_id=%@", appKey, cardKey, deviceID];
    request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    
    NSLog(@"[AuthAPI] POST参数: %@", body);
    
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResp, NSError *error) {
        if (error) {
            NSLog(@"[AuthAPI] 网络错误: %@", error.localizedDescription);
            dispatch_async(dispatch_get_main_queue(), ^{
                AuthVerifyResponse *resp = [[AuthVerifyResponse alloc] init];
                resp.success = NO;
                resp.message = @"网络连接失败";
                if (completion) completion(resp, nil);
            });
            return;
        }
        
        if (!data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                AuthVerifyResponse *resp = [[AuthVerifyResponse alloc] init];
                resp.success = NO;
                resp.message = @"服务器无响应";
                if (completion) completion(resp, nil);
            });
            return;
        }
        
        NSString *responseStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSLog(@"[AuthAPI] 响应内容: %@", responseStr);
        
        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        
        if (jsonError) {
            NSLog(@"[AuthAPI] JSON解析失败: %@", jsonError);
            dispatch_async(dispatch_get_main_queue(), ^{
                AuthVerifyResponse *resp = [[AuthVerifyResponse alloc] init];
                resp.success = NO;
                resp.message = @"数据解析错误";
                if (completion) completion(resp, nil);
            });
            return;
        }
        
        NSInteger code = [json[@"code"] integerValue];
        NSString *msg = json[@"msg"] ?: @"未知错误";
        NSDictionary *dataDict = json[@"data"];
        
        AuthVerifyResponse *resp = [[AuthVerifyResponse alloc] init];
        resp.success = (code == 1);
        resp.message = msg;
        resp.expired = [dataDict[@"expired"] boolValue];
        
        if (code == 1 && dataDict) {
            resp.expireTime = [dataDict[@"expire_time"] integerValue];
            resp.expireDate = dataDict[@"expire_date"] ?: @"";
            resp.activateDate = dataDict[@"activate_date"] ?: @"";
            resp.totalDays = [dataDict[@"total_days"] integerValue];
            resp.remainDays = [dataDict[@"remain_days"] integerValue];
        }
        
        NSLog(@"[AuthAPI] 验证结果: success=%d, msg=%@", resp.success, resp.message);
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(resp, nil); });
    }];
    [task resume];
}

- (void)checkMemberStatus:(NSString *)serverURL
                   appKey:(NSString *)appKey
                 deviceID:(NSString *)deviceID
               completion:(AuthMemberStatusCallback)completion {
    NSURL *url = AuthAPIURL(
        serverURL,
        @"/index.php/api/iosauth/memberStatus",
        @[
            [NSURLQueryItem queryItemWithName:@"app_key" value:appKey],
            [NSURLQueryItem queryItemWithName:@"device_id" value:deviceID]
        ]
    );
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, 0, @"无效的服务器地址"); });
        return;
    }

    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *urlResp, NSError *error) {
        if (error || !data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, 0, error ? @"网络连接失败" : @"服务器无响应");
            });
            return;
        }
        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (jsonError || ![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, 0, @"数据解析错误");
            });
            return;
        }
        NSDictionary *dataDict = json[@"data"];
        BOOL memberExpired = [dataDict[@"member_expired"] boolValue];
        NSInteger expireTime = [dataDict[@"expire_time"] integerValue];
        NSLog(@"[AuthAPI] 会员状态: member_expired=%d", memberExpired);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(memberExpired, expireTime, nil);
        });
    }];
    [task resume];
}

- (void)unbindCard:(NSString *)serverURL
              appKey:(NSString *)appKey
            deviceID:(NSString *)deviceID
             cardKey:(NSString *)cardKey
          completion:(AuthUnbindCallback)completion {
    NSURL *url = AuthAPIURL(serverURL, @"/index.php/api/iosauth/unbind", @[]);
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, @"无效的服务器地址"); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = self.timeout;
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];

    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSString *encodedAppKey = [appKey stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    NSString *encodedDeviceId = [deviceID stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    NSString *encodedCardKey = [cardKey stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    NSString *body = [NSString stringWithFormat:@"app_key=%@&device_id=%@&card_key=%@",
                       encodedAppKey, encodedDeviceId, encodedCardKey];
    request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];

    NSLog(@"[AuthAPI] 解绑卡密: %@", url.absoluteString);

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResp, NSError *error) {
        if (error || !data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, error ? @"网络连接失败" : @"服务器无响应");
            });
            return;
        }
        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (jsonError || ![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(NO, @"数据解析错误");
            });
            return;
        }
        NSInteger code = [json[@"code"] integerValue];
        NSString *message = [json[@"msg"] isKindOfClass:[NSString class]] ? json[@"msg"] : @"";
        NSLog(@"[AuthAPI] 解绑结果: code=%ld msg=%@", (long)code, message);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(code == 1, message);
        });
    }];
    [task resume];
}

@end
