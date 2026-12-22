SWIFT ?= swift
CONFIG ?= release
APP_NAME = PlanAnalysis
DIST = dist/$(APP_NAME).app
BIN = .build/$(CONFIG)/PlanAnalysisApp
CLI = .build/$(CONFIG)/plananalysis
PREFIX ?= $(HOME)/.local
UNIVERSAL_FLAGS ?= --arch arm64 --arch x86_64

.PHONY: test build app run cli install-cli release-cli check-version clean

test:
	$(SWIFT) test --parallel

check-version:
	@plist_ver=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist 2>/dev/null || true); \
	core_ver=$$(sed -n 's/.*static let current = "\([^"]*\)".*/\1/p' Sources/PlanAnalysisCore/Models.swift Sources/PlanAnalysisCore/*.swift 2>/dev/null | head -n 1); \
	if [ -n "$$plist_ver" ] && [ -n "$$core_ver" ] && [ "$$plist_ver" != "$$core_ver" ]; then \
		echo "Version mismatch: Info.plist=$$plist_ver PlanAnalysisVersion.current=$$core_ver" >&2; \
		exit 1; \
	fi; \
	echo "Version OK: $$plist_ver"

build:
	$(SWIFT) build -c $(CONFIG)

app: check-version build
	rm -rf $(DIST)
	mkdir -p $(DIST)/Contents/MacOS
	cp $(BIN) $(DIST)/Contents/MacOS/$(APP_NAME)
	cp Info.plist $(DIST)/Contents/Info.plist
	printf 'APPL????' > $(DIST)/Contents/PkgInfo

run: app
	open $(DIST)

cli:
	$(SWIFT) build -c $(CONFIG) --product plananalysis

install-cli: cli
	install -d "$(PREFIX)/bin"
	install -m 755 "$(CLI)" "$(PREFIX)/bin/plananalysis"

release-cli: check-version
	@set -euo pipefail; \
	ver=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist); \
	$(SWIFT) build -c release $(UNIVERSAL_FLAGS) --product plananalysis; \
	bin=$$($(SWIFT) build -c release $(UNIVERSAL_FLAGS) --show-bin-path)/plananalysis; \
	stage=dist/stage-cli; \
	archive="plananalysis-$$ver-macos-universal.tar.gz"; \
	rm -rf "$$stage" "dist/$$archive" "dist/$$archive.sha256"; \
	mkdir -p "$$stage"; \
	cp "$$bin" "$$stage/plananalysis"; \
	chmod 755 "$$stage/plananalysis"; \
	cp README.md LICENSE "$$stage/"; \
	tar -C "$$stage" -czf "dist/$$archive" plananalysis README.md LICENSE; \
	rm -rf "$$stage"; \
	(cd dist && shasum -a 256 "$$archive" > "$$archive.sha256"); \
	echo "Packaged dist/$$archive"; \
	cat "dist/$$archive.sha256"

clean:
	rm -rf .build dist
