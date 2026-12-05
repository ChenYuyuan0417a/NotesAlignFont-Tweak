TARGET := iphone:clang:latest:16.0
ARCHS = arm64
DEBUG = 0
INSTALL_TARGET_PROCESSES = Notes

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = NotesAlignFont

NotesAlignFont_FILES = Tweak.mm
NotesAlignFont_CFLAGS = -fobjc-arc -Os -Wno-unused-parameter -Wno-unused-variable
NotesAlignFont_LDFLAGS = -framework Foundation -framework UIKit -framework CoreText

include $(THEOS_MAKE_PATH)/library.mk
