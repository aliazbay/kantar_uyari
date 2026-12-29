#!/usr/bin/env bash
# Generates the android/ios folders, adds permissions, downloads packages.
# Usage (in the project folder):  bash tool/setup.sh
set -euo pipefail
cd "$(dirname "$0")/.."

command -v flutter >/dev/null || { echo "Flutter is not installed: https://docs.flutter.dev/get-started/install"; exit 1; }

if [ ! -d android ] || [ ! -d ios ]; then
  TMP="$(mktemp -d)"
  flutter create --project-name kantar_uyari --org com.kantaruyari --platforms=android,ios "$TMP/app"
  [ -d android ] || cp -R "$TMP/app/android" .
  [ -d ios ] || cp -R "$TMP/app/ios" .
  [ -f .metadata ] || cp "$TMP/app/.metadata" .
  [ -f analysis_options.yaml ] || cp "$TMP/app/analysis_options.yaml" .
  rm -rf "$TMP"
fi

python3 tool/patch_platforms.py
flutter pub get
echo "Done. To run: flutter run   |  To test: flutter test"
