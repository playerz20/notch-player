#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

bash prepare-sparkle.sh
NOTCH_SPARKLE_DIR="${NOTCH_SPARKLE_DIR:-${TMPDIR:-/tmp}/notch-sparkle-2.11.0}"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
TAG="v$VERSION"
DESTINATION="build/releases/$TAG"
if [[ -e "$DESTINATION" ]]; then
  printf 'Релиз уже собран в %s. Проверь номер версии в Info.plist.\n' "$DESTINATION" >&2
  exit 1
fi

UPDATE_ACCOUNT=notch-player
NOTCH_UPDATE_PUBLIC_KEY=$("$NOTCH_SPARKLE_DIR/bin/generate_keys" --account "$UPDATE_ACCOUNT" -p)
if [[ "$NOTCH_UPDATE_PUBLIC_KEY" != 'TdANgb+BvyAD3sbQNIb+a728k8FvZZ9BjfXGaC7akY0=' ]]; then
  printf 'Ключ подписи не соответствует ключу установленного приложения.\n' >&2
  exit 1
fi
export NOTCH_UPDATE_PUBLIC_KEY NOTCH_SPARKLE_DIR

mkdir -p build/releases
STAGING_DIR=$(mktemp -d "${TMPDIR:-/tmp}/notch-release.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT

NOTCH_BUILD_DIR="$STAGING_DIR/app" bash build.sh
APP="$STAGING_DIR/app/Notch Player.app"
ARCHIVE_NAME="NotchPlayer-$VERSION-macOS-arm64.zip"
ASSETS="$STAGING_DIR/assets"
mkdir "$ASSETS"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ASSETS/$ARCHIVE_NAME"
"$NOTCH_SPARKLE_DIR/bin/generate_appcast" --account "$UPDATE_ACCOUNT" \
  --download-url-prefix "https://github.com/playerz20/notch-player/releases/download/$TAG/" "$ASSETS"
test -s "$ASSETS/appcast.xml"

mv "$ASSETS" "$DESTINATION"
printf 'Прикрепи файлы из %s к стабильному GitHub Release %s.\n' "$DESTINATION" "$TAG"
