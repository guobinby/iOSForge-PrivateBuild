//
//  DeviceInfo.m
//  AuthDylib - 设备信息获取
//

#import "DeviceInfo.h"
#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <sys/utsname.h>
#import <CommonCrypto/CommonDigest.h>

// Keychain 服务标识
static NSString *const kKeychainService = @"com.auth.dylib.device";
static NSString *const kKeychainAccount = @"device_udid";
static NSString *const kDefaultsUDIDKey = @"com.auth.dylib.device_udid";

@implementation DeviceInfo

#pragma mark - 公开方法

+ (NSString *)getUDID {
    // 越狱注入环境下 Keychain 可能因签名或 entitlement 限制写入失败，
    // 因此同时使用 NSUserDefaults 和沙盒持久文件保存副本，并在读取时互相补齐。
    NSString *keychainUDID = [self getKeychainUDID];
    NSString *defaultsUDID = [[NSUserDefaults standardUserDefaults] stringForKey:kDefaultsUDIDKey];
    NSString *fileUDID = [self getFileUDID];
    NSString *savedUDID = keychainUDID.length > 0 ? keychainUDID :
        (defaultsUDID.length > 0 ? defaultsUDID : fileUDID);
    if (savedUDID.length > 0) {
        if (![savedUDID isEqualToString:keychainUDID]) {
            [self saveKeychainUDID:savedUDID];
        }
        if (![savedUDID isEqualToString:defaultsUDID]) {
            [self saveDefaultsUDID:savedUDID];
        }
        if (![savedUDID isEqualToString:fileUDID]) {
            [self saveFileUDID:savedUDID];
        }
        return savedUDID;
    }

    NSString *newUDID = [self generateUDID];
    [self saveDefaultsUDID:newUDID];
    [self saveFileUDID:newUDID];
    [self saveKeychainUDID:newUDID];
    return newUDID;
}

+ (NSString *)getDeviceModel {
    struct utsname systemInfo;
    uname(&systemInfo);
    return [NSString stringWithCString:systemInfo.machine encoding:NSUTF8StringEncoding];
}

+ (NSString *)getSystemVersion {
    return [[UIDevice currentDevice] systemVersion];
}

#pragma mark - 生成 UDID

+ (NSString *)generateUDID {
    NSMutableString *rawData = [NSMutableString string];
    
    // identifierForVendor 在正常安装周期内稳定；不加入随机 UUID，避免存储失败时设备 ID 每次变化。
    NSString *vendorID = [[[UIDevice currentDevice] identifierForVendor] UUIDString];
    if (vendorID) {
        [rawData appendString:vendorID];
    } else {
        [rawData appendString:[[NSBundle mainBundle] bundleIdentifier] ?: [[NSProcessInfo processInfo] processName]];
    }

    [rawData appendString:[self getDeviceModel]];

    CGRect nativeBounds = [[UIScreen mainScreen] nativeBounds];
    [rawData appendFormat:@"%.0fx%.0f", nativeBounds.size.width, nativeBounds.size.height];

    return [self sha256:rawData];
}

#pragma mark - 哈希

+ (NSString *)sha256:(NSString *)input {
    const char *cStr = [input UTF8String];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(cStr, (CC_LONG)strlen(cStr), hash);
    
    NSMutableString *output = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [output appendFormat:@"%02x", hash[i]];
    }
    return [output uppercaseString];
}

#pragma mark - Keychain 操作

+ (NSString *)getKeychainUDID {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: kKeychainAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    
    CFDataRef dataRef = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&dataRef);
    
    if (status == errSecSuccess && dataRef) {
        NSData *data = (__bridge_transfer NSData *)dataRef;
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }
    return nil;
}

+ (void)saveKeychainUDID:(NSString *)udid {
    NSData *valueData = [udid dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: kKeychainAccount
    };
    NSDictionary *changes = @{ (__bridge id)kSecValueData: valueData };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query,
                                    (__bridge CFDictionaryRef)changes);

    // 绝不先删除旧身份；只有确认 Keychain 中不存在时才新增。
    if (status == errSecItemNotFound) {
        NSDictionary *addQuery = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: kKeychainService,
            (__bridge id)kSecAttrAccount: kKeychainAccount,
            (__bridge id)kSecValueData: valueData,
            (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        };
        status = SecItemAdd((__bridge CFDictionaryRef)addQuery, NULL);
    }
    if (status != errSecSuccess) {
        NSLog(@"[DeviceInfo] Keychain 保存失败: %ld", (long)status);
    }
}

+ (NSString *)deviceIDFilePath {
    NSString *basePath = NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES
    ).firstObject;
    if (basePath.length == 0) return nil;

    NSString *directory = [basePath stringByAppendingPathComponent:@"AuthDylib"];
    NSError *directoryError = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:&directoryError];
    if (directoryError) {
        NSLog(@"[DeviceInfo] 创建设备标识目录失败: %@", directoryError.localizedDescription);
        return nil;
    }
    return [directory stringByAppendingPathComponent:@"device.id"];
}

+ (NSString *)getFileUDID {
    NSString *path = [self deviceIDFilePath];
    if (path.length == 0) return nil;

    NSError *readError = nil;
    NSString *value = [NSString stringWithContentsOfFile:path
                                                encoding:NSUTF8StringEncoding
                                                   error:&readError];
    if (readError && readError.code != NSFileReadNoSuchFileError) {
        NSLog(@"[DeviceInfo] 读取设备标识文件失败: %@", readError.localizedDescription);
    }
    return [value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (void)saveFileUDID:(NSString *)udid {
    NSString *path = [self deviceIDFilePath];
    if (path.length == 0) return;

    NSError *writeError = nil;
    if (![udid writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        NSLog(@"[DeviceInfo] 保存设备标识文件失败: %@", writeError.localizedDescription);
    }
}

+ (void)saveDefaultsUDID:(NSString *)udid {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:udid forKey:kDefaultsUDIDKey];
    [defaults synchronize];
}

@end
