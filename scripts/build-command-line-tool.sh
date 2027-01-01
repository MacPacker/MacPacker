#!/bin/bash
# ── macpacker command-line tool: the release build ───────────────────────────
# For CI, and for trying an install locally: nobody who uses MacPacker runs
# this. They get the tool from Settings ▸ CLI, which downloads the two files
# this writes, macpacker-command-line-tool.zip and its .sha256, from the GitHub
# release. Builds `macpacker` universal (arm64 + x86_64) in Release.
#
#   scripts/build-command-line-tool.sh [output folder]
#                                      default: build/command-line-tool
#
# MACPACKER_VERSION is what `macpacker --version` says: CI passes the tag
# (v1.5.0 says 1.5.0), as it sets the app's; the repository holds none.
# Default: 0.0.0-dev.
#
# Signed with Developer ID and the hardened runtime when DEVELOPER_ID_P12_BASE64,
# DEVELOPER_ID_PASSWORD and KEYCHAIN_PASSWORD are set; the zip is notarized
# when ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64 are set too (CI's release
# environment). Without them the tool is unsigned, for trying an install
# locally. Nothing here depends on GitHub Actions: the workflows only call it.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$ROOT/build/command-line-tool}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
# its own signing identifier, so nothing mistakes the tool for the app
IDENTIFIER="$(plutil -extract bundle-id raw "$ROOT/Config/products/macpacker.json").command-line-tool"
WORK=$(mktemp -d)
# this run's own, never one of the user's by name
KEYCHAIN="$WORK/signing.keychain-db"

cleanup() {
  if [ -s "$WORK/keychains" ]; then
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    xargs security list-keychains -d user -s < "$WORK/keychains"
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

if [ -n "${ASC_KEY_ID:-}" ] && [ -z "${DEVELOPER_ID_P12_BASE64:-}" ]; then
  echo "error: notarizing needs the Developer ID signature (DEVELOPER_ID_P12_BASE64)" >&2
  exit 1
fi

# ── Signing identity ─────────────────────────────────────────────────────────
IDENTITY=""
if [ -n "${DEVELOPER_ID_P12_BASE64:-}" ]; then
  : "${DEVELOPER_ID_PASSWORD:?}" "${KEYCHAIN_PASSWORD:?}"
  # an ephemeral keychain, as the app's own build makes one; cleanup restores
  # the search list it was added to
  security list-keychains -d user > "$WORK/keychains"
  echo "$DEVELOPER_ID_P12_BASE64" | base64 --decode > "$WORK/certificate.p12"
  security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"   # no idle lock while it builds
  security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
  security import "$WORK/certificate.p12" -k "$KEYCHAIN" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null
  security list-keychains -d user -s "$KEYCHAIN" login.keychain
  IDENTITY=$(security find-identity -v -p codesigning "$KEYCHAIN" | awk '/Developer ID Application/ { print $2; exit }')
fi
sign() {
  [ -n "$IDENTITY" ] || return 0
  codesign --force --options runtime --timestamp --identifier "$1" --sign "$IDENTITY" "$2"
  codesign --verify --strict --verbose=2 "$2"
}

# ── Build ────────────────────────────────────────────────────────────────────
VERSION="${MACPACKER_VERSION:-0.0.0-dev}"
# __mp_version is CommandLineTool.versionSection: Settings knows the tool by it
printf '%s' "${VERSION#v}" > "$WORK/version"
# lrzip has no library and ends the process it runs in on any error, so it
# runs as a program of its own: lrzip 0.7.3, which reads, and 0.660, which
# writes. The tool, one file, carries both inside it (__mp_lrzip and
# __mp_lrzip06, LrzipCodec's) and writes them out to run them. Signed first:
# written out, each runs with its own signature.
HELPERS=(swift build --package-path "$ROOT/Modules" -c release --arch arm64 --arch x86_64)
for helper in lrzip lrzip06; do
  "${HELPERS[@]}" --product "$helper"
  cp "$("${HELPERS[@]}" --show-bin-path)/$helper" "$WORK/$helper"
  sign "$IDENTIFIER.$helper" "$WORK/$helper"
done
BUILD=(swift build --package-path "$ROOT/Modules" -c release --product macpacker --arch arm64 --arch x86_64
       -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __mp_version -Xlinker "$WORK/version"
       -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __mp_lrzip -Xlinker "$WORK/lrzip"
       -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __mp_lrzip06 -Xlinker "$WORK/lrzip06")
"${BUILD[@]}"
BIN="$("${BUILD[@]}" --show-bin-path)/macpacker"
ARCHS=" $(lipo -archs "$BIN") "
for arch in arm64 x86_64; do
  [[ "$ARCHS" == *" $arch "* ]] || { echo "error: $BIN has no $arch slice" >&2; exit 1; }
done
rm -f "$OUT/macpacker" "$OUT/macpacker-command-line-tool.zip" "$OUT/macpacker-command-line-tool.zip.sha256"
cp "$BIN" "$OUT/macpacker"
sign "$IDENTIFIER" "$OUT/macpacker"

# ── Check ────────────────────────────────────────────────────────────────────
# The tool alone in a folder, as the zip holds it, writes a tar.lrz and reads
# it back: with nothing beside it, its lrzip programs come out of itself.
mkdir -p "$WORK/alone" "$WORK/check"
cp "$OUT/macpacker" "$WORK/alone/macpacker"
printf 'lrzip\n' > "$WORK/check/a.txt"
"$WORK/alone/macpacker" create "$WORK/check/a.tar.lrz" "$WORK/check/a.txt"
"$WORK/alone/macpacker" list "$WORK/check/a.tar.lrz" | grep -q " a.txt$" \
  || { echo "error: the tool alone can't read the tar.lrz it wrote" >&2; exit 1; }

# the tool alone at the zip's top, without this Mac's extended attributes: the
# app unpacks it and takes `macpacker`
ditto -c -k --norsrc --noextattr --noacl "$OUT/macpacker" "$OUT/macpacker-command-line-tool.zip"

# ── Notarize ─────────────────────────────────────────────────────────────────
# A bare tool cannot be stapled: Gatekeeper looks the ticket up on first run.
if [ -n "${ASC_KEY_ID:-}" ]; then
  : "${ASC_ISSUER_ID:?}" "${ASC_KEY_BASE64:?}"
  KEY="$WORK/AuthKey_$ASC_KEY_ID.p8"
  (umask 077; echo "$ASC_KEY_BASE64" | base64 --decode > "$KEY")
  NOTARY=(--key "$KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
  RESULT=$(xcrun notarytool submit "$OUT/macpacker-command-line-tool.zip" "${NOTARY[@]}" --wait --output-format json) || true
  echo "$RESULT"
  if [ "$(plutil -extract status raw - <<< "$RESULT" 2>/dev/null)" != "Accepted" ]; then
    SUBMISSION=$(plutil -extract id raw - <<< "$RESULT" 2>/dev/null || true)
    [ -z "$SUBMISSION" ] || xcrun notarytool log "$SUBMISSION" "${NOTARY[@]}" || true
    echo "error: notarization was not accepted" >&2
    exit 1
  fi
fi

(cd "$OUT" && shasum -a 256 macpacker-command-line-tool.zip > macpacker-command-line-tool.zip.sha256)
"$OUT/macpacker" --version
echo "$OUT/macpacker-command-line-tool.zip"
