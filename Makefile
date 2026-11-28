.PHONY: build test app run clean

build:
	swift build -c release

test:
	swift test

app:
	./scripts/make-app.sh

run: app
	open build/Sightglass.app

render:
	swift build --product SightglassApp
	.build/debug/SightglassApp --render docs/screenshots

clean:
	rm -rf .build build
