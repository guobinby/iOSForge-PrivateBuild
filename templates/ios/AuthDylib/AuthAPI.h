//
//  AuthAPI.h
//  AuthDylib - 服务端 API 接口
//

#import <Foundation/Foundation.h>

// API 响应模型
@interface AuthConfigResponse : NSObject
@property (nonatomic, copy) NSString *popupTitle;       // 弹窗标题
@property (nonatomic, copy) NSString *popupContent;     // 弹窗内容
@property (nonatomic, copy) NSString *popupPlaceholder; // 输入框提示
@property (nonatomic, copy) NSString *notice;           // 公告
@property (nonatomic, copy) NSString *buyUrl;           // 购卡网址（空则不显示购卡按钮）
@property (nonatomic, assign) BOOL showUnbind;         // 是否显示解绑按钮（后台开关）
@property (nonatomic, assign) NSInteger heartbeat;      // 心跳间隔（秒）
@end

@interface AuthStatusResponse : NSObject
@property (nonatomic, assign) BOOL authorized;          // 是否已授权
@property (nonatomic, assign) BOOL frozen;              // 是否冻结
@property (nonatomic, assign) BOOL banned;              // 是否封禁
@property (nonatomic, assign) BOOL expired;             // 是否过期
@property (nonatomic, copy) NSString *reason;           // 冻结/封禁原因
@property (nonatomic, assign) NSInteger expireTime;     // 到期时间戳（0 表示永久）
@property (nonatomic, copy) NSString *expireDate;       // 到期时间
@property (nonatomic, copy) NSString *activateDate;     // 激活时间
@property (nonatomic, assign) NSInteger totalDays;      // 总天数
@property (nonatomic, assign) NSInteger remainDays;     // 剩余天数
@end

@interface AuthVerifyResponse : NSObject
@property (nonatomic, assign) BOOL success;             // 是否成功
@property (nonatomic, assign) BOOL expired;             // 是否已过期
@property (nonatomic, copy) NSString *message;          // 提示消息
@property (nonatomic, assign) NSInteger expireTime;     // 到期时间戳（0 表示永久）
@property (nonatomic, copy) NSString *expireDate;       // 到期时间
@property (nonatomic, copy) NSString *activateDate;     // 激活时间
@property (nonatomic, assign) NSInteger totalDays;      // 总天数
@property (nonatomic, assign) NSInteger remainDays;     // 剩余天数
@end

// API 回调
typedef void(^AuthConfigCallback)(AuthConfigResponse *response, NSString *error);
typedef void(^AuthStatusCallback)(AuthStatusResponse *response, NSString *error);
typedef void(^AuthVerifyCallback)(AuthVerifyResponse *response, NSString *error);
typedef void(^AuthMemberStatusCallback)(BOOL memberExpired, NSInteger expireTime, NSString *error);
typedef void(^AuthUnbindCallback)(BOOL success, NSString *message);

@interface AuthAPI : NSObject

+ (instancetype)shared;

// 请求超时时间（秒）
@property (nonatomic, assign) NSTimeInterval timeout;

// 获取应用配置
- (void)getAppConfig:(NSString *)serverURL
              appKey:(NSString *)appKey
          completion:(AuthConfigCallback)completion;

// 检查授权状态
- (void)checkAuthStatus:(NSString *)serverURL
                 appKey:(NSString *)appKey
               deviceID:(NSString *)deviceID
             completion:(AuthStatusCallback)completion;

// 验证卡密
- (void)verifyCard:(NSString *)serverURL
            appKey:(NSString *)appKey
          deviceID:(NSString *)deviceID
           cardKey:(NSString *)cardKey
        completion:(AuthVerifyCallback)completion;

// 查询当前设备绑定卡密所属会员的套餐是否到期（会员到期需要退出应用）
- (void)checkMemberStatus:(NSString *)serverURL
                   appKey:(NSString *)appKey
                 deviceID:(NSString *)deviceID
               completion:(AuthMemberStatusCallback)completion;

// 卡密解绑（把卡密从当前设备解绑）
- (void)unbindCard:(NSString *)serverURL
              appKey:(NSString *)appKey
            deviceID:(NSString *)deviceID
             cardKey:(NSString *)cardKey
          completion:(AuthUnbindCallback)completion;

@end
