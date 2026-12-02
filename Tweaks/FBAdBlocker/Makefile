export THEOS_PACKAGE_SCHEME = rootless
export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0

INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBAdBlocker

FBAdBlocker_FILES = Tweak.x
FBAdBlocker_CFLAGS = -fobjc-arc -Wall -Wno-unused-function
FBAdBlocker_FRAMEWORKS = UIKit Foundation QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
