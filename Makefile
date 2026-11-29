.PHONY: build test app run render icon release-dry-run clean

# Where `make render` writes the panel PNGs. Outside the tracked tree by default; the
# README's images in docs/screenshots are chosen and optimised by hand.
SCREENSHOTS ?= build/screenshots

build:
	swift build -c release

test:
	./scripts/test.sh

app:
	./scripts/make-app.sh

run: app
	open build/Sightglass.app

render:
	swift build --product SightglassApp
	.build/debug/SightglassApp --render $(SCREENSHOTS)

icon:
	./scripts/render-icon.sh build/icon

release-dry-run:
	./scripts/release.sh --dry-run

clean:
	rm -rf .build build
