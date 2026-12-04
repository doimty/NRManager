include $(THEOS)/makefiles/common.mk

export TARGET = iphone:clang:latest:14.0
export ARCHS = arm64 arm64e

TOOL_NAME = nrmanager-maintenance

nrmanager-maintenance_FILES = main.m \
	../Shared/NRMCore.c \
	../Shared/NRMPaths.m \
	../Shared/NRMTelephony.m \
	../Shared/NRMEngine.m
nrmanager-maintenance_FRAMEWORKS = CoreTelephony Foundation
nrmanager-maintenance_CFLAGS = -fobjc-arc -DNRM_DAEMON=1
nrmanager-maintenance_CODESIGN_FLAGS = -Sentitlements.plist
nrmanager-maintenance_INSTALL_PATH = /usr/libexec

# libroothide is deliberately not linked: a launchd daemon gets no bootstrap
# injection, so @loader_path/.jbroot would not resolve and dyld would abort.
# Shared/NRMPaths.m derives the jailbreak root from the executable path instead.
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
nrmanager-maintenance_CFLAGS += -DNRM_ROOTHIDE=1
else
nrmanager-maintenance_CFLAGS += -DNRM_SCHEME_ROOTLESS=1
endif

include $(THEOS_MAKE_PATH)/tool.mk
