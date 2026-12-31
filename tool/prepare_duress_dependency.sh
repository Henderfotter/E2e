#!/usr/bin/env bash
set -euo pipefail

# Pin the upstream implementation. The release is explicitly alpha and not
# independently professionally audited; keep destructive features disabled.
TAG="v0.1.0-alpha.11"
REPO="dsidxavekko/duress-vault"
VERSION="${TAG#v}"
ASSET="duress-dart-${VERSION}.zip"
DEST="third_party/duress-dart-${VERSION}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

command -v gh >/dev/null || { echo "GitHub CLI (gh) is required" >&2; exit 1; }
command -v unzip >/dev/null || { echo "unzip is required" >&2; exit 1; }

gh release download "$TAG" --repo "$REPO" \
  --pattern "$ASSET" --pattern "SHA256SUMS" --dir "$TMP"

(
  cd "$TMP"
  sha256sum --ignore-missing -c SHA256SUMS
)

# Verify the release asset's GitHub build provenance against the pinned tag
# and upstream release workflow before using its prebuilt native libraries.
gh attestation verify "$TMP/$ASSET" --repo "$REPO" \
  --source-ref "refs/tags/$TAG" \
  --signer-workflow "$REPO/.github/workflows/release.yml"

rm -rf "$DEST"
mkdir -p third_party
unzip -q "$TMP/$ASSET" -d third_party
test -f "$DEST/pubspec.yaml" || {
  echo "Unexpected upstream package layout: $DEST/pubspec.yaml missing" >&2
  exit 1
}
grep -q '^name: duress$' "$DEST/pubspec.yaml"
echo "Prepared verified upstream duress Dart package at $DEST"
