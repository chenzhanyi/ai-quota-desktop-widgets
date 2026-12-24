#!/usr/bin/env bash
# Only export the Mac sources from one Git commit. Never include the local
# build directory, Keychain files, settings, or untracked workspace files.
set -euo pipefail
cd "$(dirname "$0")/.."
revision="$(git rev-parse --verify HEAD)"
version="$(git show "$revision:build.sh" | sed -n 's/^APP_VERSION="\([0-9.]*\)"$/\1/p')"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
name="AIQuota-v$version-macOS-source"
out="$PWD/build/source/v$version"
mkdir -p "$out"
git archive --format=zip --prefix="$name/" --output="$out/$name.zip" \
  --add-virtual-file="$name/SOURCE_REVISION:$revision" \
  --add-virtual-file="$name/README.md:$(git show "$revision:docs/macos-signing.md")" \
  "$revision" build.sh test.sh scripts/build-zstd.sh scripts/local-signing.sh scripts/macos-release.sh \
  Sources Resources ThirdParty Tests ':(exclude)Tests/Capsule/run-remote-e2e.mjs'
(cd "$out" && /usr/bin/shasum -a 256 "$name.zip" > "SHA256SUMS-v$version.txt")
echo "$out"
