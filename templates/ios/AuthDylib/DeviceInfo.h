//
//  DeviceInfo.h
//  AuthDylib - 设备信息获取
//

#import <Foundation/Foundation.h>

@interface DeviceInfo : NSObject

// 获取设备唯一标识（多种方式组合，确保唯一性）
+ (NSString *)getUDID;

// 获取设备型号
+ (NSString *)getDeviceModel;

// 获取系统版本
+ (NSString *)getSystemVersion;

@end
