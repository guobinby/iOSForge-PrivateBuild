# iOS AuthDylib 编译环境
# 基于 Ubuntu 22.04，解决 CentOS 7 glibc 版本问题

FROM ubuntu:22.04

# 避免交互式安装
ENV DEBIAN_FRONTEND=noninteractive

# 使用国内镜像源加速
RUN sed -i 's/archive.ubuntu.com/mirrors.aliyun.com/g' /etc/apt/sources.list && \
    sed -i 's/security.ubuntu.com/mirrors.aliyun.com/g' /etc/apt/sources.list

# 安装基础依赖 - 最小化安装
RUN apt-get update && apt-get install -y --no-install-recommends \
    make \
    libtinfo5 \
    libncurses5 \
    libxml2 \
    && rm -rf /var/lib/apt/lists/* \
    && apt-get clean

# 设置环境变量
ENV THEOS=/theos
ENV PATH="${THEOS}/toolchain/linux/iphone/bin:${PATH}"

# 工作目录
WORKDIR /build

# 默认编译命令
CMD ["make", "-f", "Makefile.linux"]
