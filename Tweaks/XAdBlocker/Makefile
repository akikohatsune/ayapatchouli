export THEOS_PACKAGE_SCHEME = rootless
export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0

INSTALL_TARGET_PROCESSES = Twitter

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = XAdBlocker

XAdBlocker_FILES = Tweak.x
XAdBlocker_CFLAGS = -fobjc-arc -Wall -Wno-unused-function
XAdBlocker_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
