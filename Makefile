export TARGET = iphone:clang:latest:14.0
export ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

# Control Center module (read-only serving-band tile)
BUNDLE_NAME = NRManager
NRManager_BUNDLE_EXTENSION = bundle
NRManager_FILES = ControlCenter/NRMControlCenterModule.m \
	Shared/NRMPaths.m Shared/NRMTelephony.m Shared/NRMServing.m
NRManager_FRAMEWORKS = CoreFoundation CoreTelephony Foundation UIKit QuartzCore
NRManager_INSTALL_PATH = /Library/ControlCenter/Bundles
NRManager_CFLAGS += -fobjc-arc

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
# ControlCenterUIKit is resolved at runtime inside SpringBoard.
NRManager_LIBRARIES = roothide
NRManager_LDFLAGS += -undefined dynamic_lookup
else
NRManager_PRIVATE_FRAMEWORKS = ControlCenterUIKit
NRManager_CFLAGS += -DNRM_SCHEME_ROOTLESS=1
endif

include $(THEOS_MAKE_PATH)/bundle.mk

SUBPROJECTS += nrmanagerprefs
SUBPROJECTS += maintenance-daemon
include $(THEOS_MAKE_PATH)/aggregate.mk

before-package::
	$(ECHO_NOTHING)python3 "$(THEOS_PROJECT_DIR)/scripts/finalize-package.py" \
		--scheme "$(THEOS_PACKAGE_SCHEME)" --staging-dir "$(THEOS_STAGING_DIR)"$(ECHO_END)

after-install::
	install.exec "killall -9 SpringBoard"
