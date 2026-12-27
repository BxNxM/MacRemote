APP := dist/MacRemote.app

.DEFAULT_GOAL := help
.PHONY: help build

help: ## Show this help
	@awk -F ':.*## ' '/^[a-z]+:.*## / { printf "  make %-8s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

build: ## Build the release app into dist/
	xcodebuild build -quiet -project MacRemote.xcodeproj -scheme MacRemote \
		-configuration Release -destination 'generic/platform=macOS' -derivedDataPath DerivedData
	rm -rf $(APP)
	mkdir -p dist
	ditto DerivedData/Build/Products/Release/MacRemote.app $(APP)
	codesign --verify --strict $(APP)
	@echo "Built $(APP)"
