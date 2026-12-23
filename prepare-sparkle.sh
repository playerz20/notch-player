#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version=2.11.0
archive="build/dependencies/Sparkle-$version.tar.xz"
directory="${TMPDIR:-/tmp}/notch-sparkle-$version"
expected=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
mkdir -p build/dependencies
if [[ ! -f "$archive" ]]; then
  partial="$archive.download"
  trap 'rm -f "$partial"' EXIT
  curl --fail --location --output "$partial" "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
  mv "$partial" "$archive"
fi
actual=$(shasum -a 256 "$archive" | awk '{print $1}')
if [[ "$actual" != "$expected" ]]; then
  printf 'Контрольная сумма Sparkle не совпала. Удали %s и повтори.\n' "$archive" >&2
  exit 1
fi
if [[ ! -f "$directory/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/Info.plist" ]]; then
  mkdir -p "$directory"
  tar -xf "$archive" -C "$directory"
fi
