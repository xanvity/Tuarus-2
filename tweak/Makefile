TARGET := iphone:clang:latest:16.0
ARCHS := arm64
FINALPACKAGE := 1

SG_VERSION := $(or $(shell cat ../version.txt 2>/dev/null),0.0.0)
PACKAGE_VERSION := $(SG_VERSION)

include $(THEOS)/makefiles/common.mk

# Chroma's section mark is installed beside the tweak so the settings UI can load it.
after-stage::
	@mkdir -p "$(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/Library/MobileSubstrate/DynamicLibraries"
	@cp Resources/chroma.png "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/chroma.png"

TWEAK_NAME := spotifyglass

spotifyglass_FILES := $(shell find Sources -name '*.m' -o -name '*.mm' -o -name '*.x' -o -name '*.swift' | sort)
spotifyglass_CFLAGS := -fobjc-arc -ISources -I../vendor/nova/include -DSG_VERSION='"$(SG_VERSION)"'
spotifyglass_FRAMEWORKS := Foundation UIKit SwiftUI AVKit QuartzCore UniformTypeIdentifiers MediaPlayer CoreImage AudioToolbox AVFoundation CoreVideo ImageIO CoreHaptics Accelerate SceneKit Network CoreML CoreMotion CoreText NaturalLanguage Metal MetalKit MetalPerformanceShaders
spotifyglass_SWIFT_BRIDGING_HEADER := Sources/Shared/AudioEffects/spotifyglass-Bridging-Header.h
spotifyglass_SWIFT_VERSION := 5
# Surface the underlying Clang/bridging-header diagnostic when Swift PCH generation fails.

spotifyglass_LOGOS_DEFAULT_GENERATOR := internal

SG_AUDIO := ../vendor/audio
spotifyglass_OBJ_FILES := $(SG_AUDIO)/build/ios/libsgaudio.a
spotifyglass_OBJ_FILES += ../vendor/nova/libnova.a
spotifyglass_LDFLAGS += -lc++ -lz
Sources/Shared/AudioEffects/SGDSPCrossfeed.m_CFLAGS := -isystem $(SG_AUDIO)/libbs2b
Sources/Shared/AudioEffects/SGDSPLiveprog.m_CFLAGS := -isystem $(SG_AUDIO)/wdl/eel2

include $(THEOS_MAKE_PATH)/tweak.mk

spotifyglass.all.tweak.variables: sg-audio
.PHONY: sg-audio
sg-audio:
	@$(MAKE) --no-print-directory -C $(SG_AUDIO) PLATFORM=ios

before-all::
	@bash ../scripts/check-layers.sh Sources
