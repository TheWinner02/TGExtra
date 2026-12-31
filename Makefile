ARCHS = arm64 arm64e
TARGET = iphone:16.5:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TGExtraFE

$(TWEAK_NAME)_FILES = $(shell find Sources \( -name '*.swift' -o -name '*.m' -o -name '*.xm' \))
$(TWEAK_NAME)_SWIFTFLAGS = -ISources/tgapiC/include -ISources/SwiftStubs
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -ISources/tgapiC/include -Wno-deprecated-declarations
$(TWEAK_NAME)_LDFLAGS = -Wl,-undefined,dynamic_lookup
$(TWEAK_NAME)_FRAMEWORKS = CoreServices ImageIO
$(TWEAK_NAME)_LIBRARIES = z
$(TWEAK_NAME)_LOGOS_DEFAULT_GENERATOR = internal
$(TWEAK_NAME)_RESOURCE_FILES = Sources/tgapi/Resources

# Copy TGExtraFE.bundle manually during the packaging step
after-stage::
	@echo ">>> Copying TGExtraFE.bundle into .deb package..."
	@mkdir -p $(THEOS_STAGING_DIR)/Library/Application\ Support/TGExtraFE
	@cp -a TGExtraFE.bundle $(THEOS_STAGING_DIR)/Library/Application\ Support/TGExtraFE

# Store sideload libraries as package resources for the IPA injector.
ifeq ($(TGEXTRAFE_SIDELOAD_PACKAGE),1)
after-stage::
	python3 scripts/stage-sideload-fixes.py "$(THEOS_STAGING_DIR)/Library/Application Support/TGExtraFE/Sideload"
endif

include $(THEOS_MAKE_PATH)/tweak.mk
