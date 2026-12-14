APP ?= Retro7800

.PHONY: qa build build-release run package clean

build:
	swift build

build-release:
	swift build -c release

run:
	swift run $(APP) $(ARGS)

package:
	bash scripts/package-app.sh

clean:
	rm -rf .build dist

qa:
	bash scripts/qa.sh
