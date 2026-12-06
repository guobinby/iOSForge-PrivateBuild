# AuthDylib - iOS 授权验证插件

## 功能特性

- ✅ 设备唯一标识（UDID）持久化存储
- ✅ 服务端配置（标题、内容、公告、提示）
- ✅ 卡密验证
- ✅ 心跳检测（实时同步授权状态）
- ✅ 冻结/封禁/过期状态处理
- ✅ 原生 UIAlertController 弹窗
- ✅ 配置错误时显示不可关闭弹窗
- ✅ 授权成功显示详细信息（3秒自动消失）

## 文件结构

```
AuthDylib/
├── Config.h        # 配置文件（服务器地址、应用标识）
├── DeviceInfo.h/m  # 设备信息获取
├── AuthAPI.h/m     # 服务端 API 接口
├── AuthAlert.h/m   # 弹窗管理
├── AuthManager.h/m # 授权管理器
├── Main.m          # 入口文件
├── Makefile        # 编译脚本
└── README.md       # 说明文档
```

## 使用方法

### 1. 配置

编辑 `Config.h`：

```objc
// 服务器地址（不要以 / 结尾）
#define AUTH_SERVER_URL @"http://your-server.com"

// 应用唯一标识（从后台获取）
#define AUTH_APP_KEY @"YOUR_APP_KEY_HERE"
```

### 2. 编译

```bash
cd AuthDylib
make        # 单架构 (arm64)
make fat    # 双架构 (arm64 + arm64e)
```

### 3. 注入

使用 `insert_dylib` 工具注入到目标 App：

```bash
insert_dylib @executable_path/AuthDylib.dylib TargetApp --all-yes
```

### 4. 签名

重新签名 App：

```bash
codesign -f -s "iPhone Developer" --entitlements entitlements.plist TargetApp.app
```

## API 接口

插件会调用以下服务端接口：

### 获取配置
```
GET /index.php/api/iosauth/getAppConfig?app_key=xxx
```

### 检查授权
```
GET /index.php/api/iosauth/checkAuth?app_key=xxx&device_id=xxx
```

### 验证卡密
```
POST /index.php/api/iosauth/verify
Body: app_key=xxx&card_key=xxx&device_id=xxx
```

## 注意事项

1. 设备 UDID 存储在 Keychain 中，卸载 App 不会丢失
2. 心跳间隔由服务端配置控制
3. 弹窗优先级最高，未授权时无法关闭
