# LocToggle — Theos 多 target（tweak + root daemon）
TARGET := iphone:clang:latest:14.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := SpringBoard

include $(THEOS)/makefiles/common.mk

# ---- tweak：注入 SpringBoard，长按菜单 ----
TWEAK_NAME = LocToggle
LocToggle_FILES = Tweak.x
LocToggle_CFLAGS = -fobjc-arc
# Tweak.x 全用运行时反射（objc_getClass/NSClassFromString），不链接 SpringBoard 私有框架，
# 只链 UIKit + Foundation，避免私有框架 .tbd 符号不全导致链接失败。
LocToggle_FRAMEWORKS = UIKit Foundation

# ---- root daemon：改定位授权 ----
# 注意：target 名不能叫 locd —— 源文件在 locd/ 目录下，Theos 会把 obj/<arch>/locd/ 当对象目录，
# 链接输出 obj/<arch>/locd 时就会撞上同名目录报 errno=21。改叫 loctoggled 避开。
TOOL_NAME = loctoggled
loctoggled_FILES = locd/main.m
loctoggled_FRAMEWORKS = Foundation CoreLocation
loctoggled_CFLAGS = -fobjc-arc
loctoggled_CODESIGN_FLAGS = -Sent.plist
loctoggled_INSTALL_PATH = /usr/local/bin

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/tool.mk

# 装完后把 daemon 的 LaunchDaemon plist 一并打进 deb
after-install::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/LaunchDaemons"$(ECHO_END)
	$(ECHO_NOTHING)cp layout/Library/LaunchDaemons/com.shenghao.loctoggled.plist "$(THEOS_STAGING_DIR)/Library/LaunchDaemons/"$(ECHO_END)
