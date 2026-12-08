export TARGET = iphone:clang:latest:14.0
export ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk
VERSION := $(shell grep '^Version:' ../control | cut -d: -f2- | tr -d ' ')

BUNDLE_NAME = NRManagerPrefs

NRManagerPrefs_FILES = NRMRootListController.m NRMCells.m NRMAlertController.m \
	../Shared/NRMCore.c ../Shared/NRMPaths.m ../Shared/NRMTelephony.m \
	../Shared/NRMServing.m ../Shared/NRMEngine.m
NRManagerPrefs_INSTALL_PATH = /Library/PreferenceBundles
NRManagerPrefs_FRAMEWORKS = Foundation UIKit CoreTelephony QuartzCore
NRManagerPrefs_CFLAGS = -fobjc-arc -DNRM_VERSION=\"$(VERSION)\"

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
# Preferences is resolved at runtime; libroothide supplies jbroot().
NRManagerPrefs_LIBRARIES = roothide
NRManagerPrefs_LDFLAGS += -undefined dynamic_lookup
else
NRManagerPrefs_PRIVATE_FRAMEWORKS = Preferences
NRManagerPrefs_CFLAGS += -DNRM_SCHEME_ROOTLESS=1
endif

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/NRManagerPrefs.plist$(ECHO_END)
