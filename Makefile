PROJECT ?= DeepFolio.xcodeproj
SCHEME ?= DeepFolio
CONFIGURATION ?= Debug
DERIVED_DATA ?= .build/device-deploy
DEVICE_ID ?=
DEVELOPMENT_TEAM ?=
BUNDLE_ID ?= app.deepfolio.reader

SIGNING_ARGS = CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development"
ifneq ($(strip $(DEVELOPMENT_TEAM)),)
SIGNING_ARGS += DEVELOPMENT_TEAM=$(DEVELOPMENT_TEAM)
endif

.PHONY: deploy-device

deploy-device:
	@test -n "$(DEVICE_ID)" || { printf '%s\n' 'Set DEVICE_ID at invocation: make deploy-device DEVICE_ID=YOUR_DEVICE_UDID'; exit 2; }
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -configuration "$(CONFIGURATION)" -destination "platform=iOS,id=$(DEVICE_ID)" -derivedDataPath "$(DERIVED_DATA)" $(SIGNING_ARGS) build
	xcrun devicectl device install app --device "$(DEVICE_ID)" "$(DERIVED_DATA)/Build/Products/$(CONFIGURATION)-iphoneos/DeepFolio.app"
	xcrun devicectl device process launch --device "$(DEVICE_ID)" "$(BUNDLE_ID)"
