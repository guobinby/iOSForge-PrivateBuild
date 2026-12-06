#!/bin/bash
# Theos 一键安装脚本（Linux 服务器）
# 用法: sudo ./install_theos.sh

set -e

echo "=========================================="
echo "  Theos iOS 编译环境安装脚本"
echo "=========================================="

# 检查是否为 root 或有 sudo 权限
if [ "$EUID" -ne 0 ]; then
    echo "请使用 sudo 运行此脚本"
    exit 1
fi

# 获取实际用户
REAL_USER=${SUDO_USER:-$USER}
REAL_HOME=$(eval echo ~$REAL_USER)

echo ""
echo "安装用户: $REAL_USER"
echo "用户目录: $REAL_HOME"
echo ""

# 检测系统类型
if [ -f /etc/debian_version ]; then
    PKG_MANAGER="apt"
    echo "检测到 Debian/Ubuntu 系统"
elif [ -f /etc/redhat-release ]; then
    PKG_MANAGER="yum"
    echo "检测到 CentOS/RHEL 系统"
else
    echo "不支持的系统类型"
    exit 1
fi

echo ""
echo "=== 第1步: 安装基础依赖 ==="
if [ "$PKG_MANAGER" = "apt" ]; then
    apt update
    apt install -y build-essential git curl wget perl fakeroot dpkg \
        libxml2 libssl-dev libbz2-dev zlib1g-dev cmake \
        clang llvm libtool automake pkg-config
else
    yum groupinstall -y "Development Tools"
    yum install -y git curl wget perl fakeroot dpkg \
        libxml2 openssl-devel bzip2-devel zlib-devel cmake \
        clang llvm libtool automake pkgconfig
fi

echo ""
echo "=== 第2步: 安装 ldid ==="
cd /tmp
if [ -d "ldid" ]; then
    rm -rf ldid
fi
git clone https://github.com/xerub/ldid.git
cd ldid
make
cp ldid /usr/local/bin/
echo "ldid 安装完成: $(ldid 2>&1 | head -1)"

echo ""
echo "=== 第3步: 安装 Theos ==="
THEOS_PATH="$REAL_HOME/theos"

# 设置环境变量
if ! grep -q "export THEOS=" "$REAL_HOME/.bashrc"; then
    echo "" >> "$REAL_HOME/.bashrc"
    echo "# Theos 环境变量" >> "$REAL_HOME/.bashrc"
    echo "export THEOS=$THEOS_PATH" >> "$REAL_HOME/.bashrc"
    echo 'export PATH=$THEOS/bin:$PATH' >> "$REAL_HOME/.bashrc"
fi

export THEOS=$THEOS_PATH

# 克隆 Theos
if [ -d "$THEOS_PATH" ]; then
    echo "Theos 目录已存在，跳过克隆"
else
    sudo -u $REAL_USER git clone --recursive https://github.com/theos/theos.git "$THEOS_PATH"
fi

# 更新 submodules
cd "$THEOS_PATH"
sudo -u $REAL_USER git submodule update --init --recursive || true

echo ""
echo "=== 第4步: 下载 iOS 工具链 ==="
cd "$THEOS_PATH"
TOOLCHAIN_FILE="linux-ios-arm64e-clang-toolchain.tar.lzma"
if [ ! -f "toolchain/linux/iphone/bin/clang" ]; then
    echo "下载工具链..."
    wget -q --show-progress "https://github.com/sbingner/llvm-project/releases/latest/download/$TOOLCHAIN_FILE" || {
        echo "下载失败，请手动下载工具链"
        echo "下载地址: https://github.com/sbingner/llvm-project/releases/latest/download/$TOOLCHAIN_FILE"
    }
    if [ -f "$TOOLCHAIN_FILE" ]; then
        tar --lzma -xvf "$TOOLCHAIN_FILE"
        rm -f "$TOOLCHAIN_FILE"
    fi
else
    echo "工具链已存在，跳过下载"
fi

echo ""
echo "=== 第5步: 创建 SDK 目录 ==="
mkdir -p "$THEOS_PATH/sdks"
chown -R $REAL_USER:$REAL_USER "$THEOS_PATH"

echo ""
echo "=========================================="
echo "  安装完成！"
echo "=========================================="
echo ""
echo "【重要】还需要手动完成以下步骤："
echo ""
echo "1. 获取 iOS SDK（在你的 Mac 上执行）:"
echo "   cd /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/"
echo "   tar -czvf ~/iPhoneOS.sdk.tar.gz iPhoneOS*.sdk"
echo ""
echo "2. 上传 SDK 到服务器:"
echo "   scp ~/iPhoneOS.sdk.tar.gz user@server:~/"
echo ""
echo "3. 在服务器上解压 SDK:"
echo "   cd $THEOS_PATH/sdks"
echo "   tar -xzvf ~/iPhoneOS.sdk.tar.gz"
echo ""
echo "4. 重新加载环境变量:"
echo "   source ~/.bashrc"
echo ""
echo "5. 验证安装:"
echo "   \$THEOS/bin/nic.pl"
echo ""
echo "=========================================="
