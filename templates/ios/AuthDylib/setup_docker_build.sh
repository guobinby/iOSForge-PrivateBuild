#!/bin/bash
# iOS AuthDylib Docker 编译环境部署脚本
# 在服务器上运行此脚本

set -e

echo "=========================================="
echo "iOS AuthDylib Docker 编译环境部署"
echo "=========================================="

# 检查 Docker
if ! command -v docker &> /dev/null; then
    echo "错误: Docker 未安装"
    exit 1
fi

# 检查 Theos
if [ ! -d "/root/theos" ]; then
    echo "错误: Theos 未安装在 /root/theos"
    exit 1
fi

# 检查 SDK
if [ ! -d "/root/theos/sdks/iPhoneOS18.1.sdk" ]; then
    echo "错误: iOS SDK 未安装"
    echo "请将 iPhoneOS18.1.sdk 放到 /root/theos/sdks/"
    exit 1
fi

# 检查工具链
if [ ! -f "/root/theos/toolchain/linux/iphone/bin/clang" ]; then
    echo "错误: iOS 工具链未安装"
    echo "请安装 linux-ios-arm64e-clang-toolchain"
    exit 1
fi

echo "=== 第1步: 构建 Docker 镜像 ==="
# 创建临时 Dockerfile
cat > /tmp/ios-builder.Dockerfile << 'EOF'
FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y \
    build-essential \
    libtinfo5 \
    libncurses5 \
    libxml2 \
    make \
    && rm -rf /var/lib/apt/lists/*
ENV THEOS=/theos
WORKDIR /build
CMD ["make", "-f", "Makefile.linux"]
EOF

docker build -t ios-builder -f /tmp/ios-builder.Dockerfile /tmp/

echo "=== 第2步: 测试编译 ==="
# 创建测试目录
TEST_DIR="/tmp/test_build_$$"
mkdir -p "$TEST_DIR"

# 复制源文件（如果存在模板目录）
TEMPLATE_DIR="/www/wwwroot/shop.scorcsun.com/templates/ios/AuthDylib"
if [ -d "$TEMPLATE_DIR" ]; then
    cp "$TEMPLATE_DIR"/*.m "$TEMPLATE_DIR"/*.h "$TEMPLATE_DIR"/Makefile.linux "$TEST_DIR/" 2>/dev/null || true
fi

echo "=== Docker 镜像构建完成 ==="
echo ""
echo "使用方法:"
echo "docker run --rm \\"
echo "  -v /root/theos:/theos:ro \\"
echo "  -v /path/to/source:/build \\"
echo "  ios-builder"
echo ""
echo "或者指定输出目录:"
echo "docker run --rm \\"
echo "  -v /root/theos:/theos:ro \\"
echo "  -v /path/to/source:/build \\"
echo "  -v /path/to/output:/output \\"
echo "  ios-builder \\"
echo "  sh -c 'make -f Makefile.linux && cp AuthDylib.dylib /output/'"

# 清理
rm -f /tmp/ios-builder.Dockerfile
rm -rf "$TEST_DIR"

echo ""
echo "=========================================="
echo "部署完成!"
echo "=========================================="
