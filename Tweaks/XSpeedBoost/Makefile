export THEOS_PACKAGE_SCHEME = rootless
export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0

INSTALL_TARGET_PROCESSES = Twitter

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = XSpeedBoost

XSpeedBoost_FILES = Tweak.x
XSpeedBoost_CFLAGS = -fobjc-arc -Wall -Wno-unused-function
XSpeedBoost_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
