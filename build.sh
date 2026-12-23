#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

BUILD_DIR="${NOTCH_BUILD_DIR:-build}"
DESTINATION="$BUILD_DIR/Notch Player.app"
mkdir -p "$BUILD_DIR"
STAGING_DIR=$(mktemp -d "${TMPDIR:-/tmp}/notch-build.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT

APP="$STAGING_DIR/Notch Player.app"
PLIST="$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$PLIST"
cp Resources/SoundCloud.js "$APP/Contents/Resources/"

FRAMEWORK_ARGS=(-framework AppKit -framework SwiftUI)
SIGN_ARGS=(--force --sign -)

bash prepare-sparkle.sh
NOTCH_SPARKLE_DIR="${NOTCH_SPARKLE_DIR:-${TMPDIR:-/tmp}/notch-sparkle-2.11.0}"
NOTCH_UPDATE_PUBLIC_KEY="${NOTCH_UPDATE_PUBLIC_KEY:-TdANgb+BvyAD3sbQNIb+a728k8FvZZ9BjfXGaC7akY0=}"
if [[ ${NOTCH_DISABLE_UPDATES:-0} == 1 ]]; then
  NOTCH_SPARKLE_DIR=
  NOTCH_UPDATE_PUBLIC_KEY=
fi
if [[ -n ${NOTCH_SPARKLE_DIR:-} || -n ${NOTCH_UPDATE_PUBLIC_KEY:-} ]]; then
  : "${NOTCH_SPARKLE_DIR:?Укажи папку официального архива Sparkle 2.11 или новее}"
  : "${NOTCH_UPDATE_PUBLIC_KEY:?Укажи публичный ключ Sparkle}"
  FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$APP/Contents/Frameworks"
  ditto "$NOTCH_SPARKLE_DIR/Sparkle.framework" "$FRAMEWORK"
  xattr -cr "$FRAMEWORK"
  cp "$NOTCH_SPARKLE_DIR/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
  FRAMEWORK_ARGS+=(-D NOTCH_UPDATES -F "$NOTCH_SPARKLE_DIR" -framework Sparkle
                   -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')

  plutil -insert SUFeedURL -string 'https://github.com/playerz20/notch-player/releases/latest/download/appcast.xml' "$PLIST"
  plutil -insert SUPublicEDKey -string "$NOTCH_UPDATE_PUBLIC_KEY" "$PLIST"
  for option in SUEnableAutomaticChecks SUAutomaticallyUpdate SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
    plutil -insert "$option" -bool YES "$PLIST"
  done
  plutil -insert SUAllowsPackageUpdates -bool NO "$PLIST"
  plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$PLIST"
fi

if [[ -n ${NOTCH_CODESIGN_IDENTITY:-} ]]; then
  SIGN_ARGS=(--force --sign "$NOTCH_CODESIGN_IDENTITY" --options runtime --timestamp)
  if [[ -n ${FRAMEWORK:-} ]]; then
    SPARKLE_VERSION="$FRAMEWORK/Versions/Current"
    codesign "${SIGN_ARGS[@]}" "$SPARKLE_VERSION/XPCServices/Installer.xpc"
    codesign "${SIGN_ARGS[@]}" --preserve-metadata=entitlements "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
    codesign "${SIGN_ARGS[@]}" "$SPARKLE_VERSION/Autoupdate"
    codesign "${SIGN_ARGS[@]}" "$SPARKLE_VERSION/Updater.app"
    codesign "${SIGN_ARGS[@]}" "$FRAMEWORK"
  fi
  SIGN_ARGS+=(--entitlements Resources/Release.entitlements)
fi

swiftc -module-cache-path "${TMPDIR:-/tmp}/notch-player-module-cache" -swift-version 5 -O -target arm64-apple-macosx12.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/NotchPlayer" "${FRAMEWORK_ARGS[@]}"
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"

if [[ -e "$DESTINATION" ]]; then
  mv "$DESTINATION" "$STAGING_DIR/previous.app"
fi
if ! mv "$APP" "$DESTINATION"; then
  if [[ -e "$STAGING_DIR/previous.app" ]] && ! mv "$STAGING_DIR/previous.app" "$DESTINATION"; then
    trap - EXIT
    printf 'Предыдущая сборка сохранена в %s/previous.app\n' "$STAGING_DIR" >&2
  fi
  exit 1
fi
if ! codesign --verify --deep --strict "$DESTINATION"; then
  printf 'Сборка в папке назначения повреждена.\n' >&2
  if [[ -e "$STAGING_DIR/previous.app" ]]; then
    mv "$DESTINATION" "$STAGING_DIR/failed.app"
    mv "$STAGING_DIR/previous.app" "$DESTINATION"
  fi
  exit 1
fi
printf 'Готово: %s\n' "$DESTINATION"
