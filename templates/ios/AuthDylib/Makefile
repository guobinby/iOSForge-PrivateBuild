THEOS_DEVICE_IP = 
THEOS_DEVICE_PORT = 22
TARGET = iphone:clang:18.1:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = AuthDylib

AuthDylib_FILES = Main.m AuthManager.m AuthAPI.m AuthAlert.m DeviceInfo.m AuthRuntimeConfig.m
AuthDylib_CFLAGS = -fobjc-arc
AuthDylib_FRAMEWORKS = UIKit Foundation Security

include $(THEOS_MAKE_PATH)/library.mk
