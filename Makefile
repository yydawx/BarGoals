.PHONY: test build app run install clean

# 仅装 Command Line Tools 时 SwiftPM 不会自动加 Testing.framework 的搜索路径
FRAMEWORKS_DIR := $(shell xcode-select -p)/Library/Developer/Frameworks
TESTING_LIB_DIR := $(shell xcode-select -p)/Library/Developer/usr/lib

test:
	swift test -Xswiftc -F -Xswiftc $(FRAMEWORKS_DIR) -Xlinker -rpath -Xlinker $(FRAMEWORKS_DIR) -Xlinker -rpath -Xlinker $(TESTING_LIB_DIR)

build:
	swift build

app:
	./scripts/build-app.sh

run: app
	open dist/BarGoals.app

install: app
	rm -rf /Applications/BarGoals.app
	cp -R dist/BarGoals.app /Applications/BarGoals.app
	@echo "Installed to /Applications/BarGoals.app"

clean:
	swift package clean
	rm -rf dist
