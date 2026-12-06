#!/bin/bash
# AuthDylib 服务器端编译脚本
# 用法: ./build_server.sh <server_url> <app_key> <output_file>

set -e

# 参数检查
if [ $# -lt 3 ]; then
    echo "用法: $0 <server_url> <app_key> <output_file>"
    echo "示例: $0 https://shop.scorcsun.com ABC123KEY output.dylib"
    exit 1
fi

SERVER_URL="$1"
APP_KEY="$2"
OUTPUT_FILE="$3"

# 获取脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build_tmp_$$"

echo "=== AuthDylib 编译开始 ==="
echo "服务器: $SERVER_URL"
echo "AppKey: $APP_KEY"
echo "输出: $OUTPUT_FILE"

# 创建临时构建目录
mkdir -p "$BUILD_DIR"
cp "$SCRIPT_DIR"/*.m "$SCRIPT_DIR"/*.h "$BUILD_DIR/" 2>/dev/null || true

# 修改 AuthManager.m 中的配置
sed -i "s|static NSString \* const AUTH_SERVER_URL = @\"[^\"]*\"|static NSString * const AUTH_SERVER_URL = @\"$SERVER_URL\"|g" "$BUILD_DIR/AuthManager.m"
sed -i "s|static NSString \* const AUTH_APP_KEY = @\"[^\"]*\"|static NSString * const AUTH_APP_KEY = @\"$APP_KEY\"|g" "$BUILD_DIR/AuthManager.m"

# 检查 Theos 环境
if [ -z "$THEOS" ]; then
    export THEOS=~/theos
fi

if [ ! -d "$THEOS" ]; then
    echo "错误: Theos 未安装，请先安装 Theos"
    exit 1
fi

# 检查 SDK
SDK_PATH=$(ls -d $THEOS/sdks/iPhoneOS*.sdk 2>/dev/null | head -1)
if [ -z "$SDK_PATH" ]; then
    echo "错误: 未找到 iOS SDK，请将 SDK 放到 $THEOS/sdks/"
    exit 1
fi

SDK_VERSION=$(basename "$SDK_PATH" | sed 's/iPhoneOS\(.*\)\.sdk/\1/')
echo "使用 SDK: iPhoneOS $SDK_VERSION"

# 创建 Makefile
cat > "$BUILD_DIR/Makefile" << EOF
THEOS_DEVICE_IP = 
THEOS_DEVICE_PORT = 22
TARGET = iphone:clang:$SDK_VERSION:14.0
ARCHS = arm64 arm64e

include \$(THEOS)/makefiles/common.mk

LIBRARY_NAME = AuthDylib

AuthDylib_FILES = Main.m AuthManager.m AuthAPI.m AuthAlert.m DeviceInfo.m
AuthDylib_CFLAGS = -fobjc-arc -fmodules
AuthDylib_FRAMEWORKS = UIKit Foundation Security

include \$(THEOS_MAKE_PATH)/library.mk
EOF

# 编译
cd "$BUILD_DIR"
make clean 2>/dev/null || true
make

# 复制输出文件
DYLIB_PATH=$(find "$BUILD_DIR/.theos/obj" -name "AuthDylib.dylib" | head -1)
if [ -z "$DYLIB_PATH" ]; then
    echo "错误: 编译失败，未找到输出文件"
    rm -rf "$BUILD_DIR"
    exit 1
fi

cp "$DYLIB_PATH" "$OUTPUT_FILE"

# 清理
rm -rf "$BUILD_DIR"

echo "=== 编译完成 ==="
echo "输出文件: $OUTPUT_FILE"
ls -la "$OUTPUT_FILE"
