.PHONY: build test app run clean

build:
	swift build -c release

test:
	swift test

app:
	./scripts/make-app.sh

run: app
	open build/Sightglass.app

clean:
	rm -rf .build build
