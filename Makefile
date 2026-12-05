# 本项目在 GitHub Actions 中由 Xcode clang 直接编译为独立 dylib（见 .github/workflows/build.yml）。
# 本 Makefile 仅为在装有 Theos 的 macOS 上本地调试保留：
#   make THEOS=/opt/theos

TARGET := iphone:clang:latest:16.0
ARCHS = arm64
DEBUG = 0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = NotesAlignFont
NotesAlignFont_FILES = Tweak.mm
NotesAlignFont_CFLAGS = -fobjc-arc -Os -Wno-unused-parameter -Wno-unused-variable
NotesAlignFont_LDFLAGS = -framework Foundation -framework UIKit -framework CoreText

include $(THEOS_MAKE_PATH)/library.mk
