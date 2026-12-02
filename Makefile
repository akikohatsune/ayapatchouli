export THEOS_PACKAGE_SCHEME = rootless
export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0

INSTALL_TARGET_PROCESSES = Twitter

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = XMediaMenu

XMediaMenu_FILES = Sources/Tweak.x Sources/XAdBlocker.x Sources/XMediaExtractor.m Sources/XMediaDownloader.m
XMediaMenu_CFLAGS = -fobjc-arc -Wall -Wno-unused-function
XMediaMenu_FRAMEWORKS = UIKit Foundation Photos AVFoundation

include $(THEOS_MAKE_PATH)/tweak.mk
