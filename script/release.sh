#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source script/version.sh
tag="v$version"
notes="docs/releases/$tag.md"
fail() { echo "$*" >&2; exit 1; }
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || fail "Expected X.Y.Z"
[[ "$build_number" =~ ^[1-9][0-9]*$ ]] || fail "Invalid build number"
grep -q '[^[:space:]]' "$notes" || fail "Missing release notes: $notes"

case "${1:-}" in
  tag)
    [[ -z "$(git status --porcelain)" ]] || fail "Commit changes before tagging"
    [[ "$(git rev-parse HEAD)" == "$(git ls-remote origin refs/heads/master | cut -f1)" ]] ||
      fail "Push the release commit to origin/master first"
    git tag -a "$tag" -F "$notes"
    git push origin "refs/tags/$tag"
    ;;
  package)
    [[ "${2:-$tag}" == "$tag" ]] || fail "Expected $tag, got $2"
    source script/toolchain.sh
    [[ "$(uname -m)" == arm64 ]] || fail "Use an Apple Silicon Mac"
    xcrun swift test --disable-automatic-resolution
    ./script/build_and_run.sh --build
    git diff --exit-code -- Package.resolved
    ./script/dmg.sh
    ;;
  *) fail "Usage: $0 tag | package [vX.Y.Z]" ;;
esac
