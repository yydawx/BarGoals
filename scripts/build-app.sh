#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="BarGoals"
BIN_DIR=".build/release"
APP_DIR="dist/${APP_NAME}.app"

swift build -c release --product "${APP_NAME}"

rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"
cp "${BIN_DIR}/${APP_NAME}" "${APP_DIR}/Contents/MacOS/${APP_NAME}"
cp "Resources/Info.plist" "${APP_DIR}/Contents/Info.plist"
plutil -lint "${APP_DIR}/Contents/Info.plist" > /dev/null
codesign --force --sign - "${APP_DIR}" > /dev/null 2>&1

echo "Built ${APP_DIR}"
