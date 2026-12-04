#!/usr/bin/env bash
# Puts the WikiTree Browser Extension's webview build in shared/wbe/. The Android and iOS builds
# run this.
#
# shared/wbe.lock names the WBE release (normally "preview"); each build takes the newest
# *-webview.zip on it, so the app always has the latest WBE preview. Nothing happens when
# shared/wbe/ already holds that build. Offline with an earlier build, it keeps that one with a
# warning. GH_TOKEN or GITHUB_TOKEN, if set, is used for the GitHub API call that finds it.
#
# To pin one exact build instead (say, one tested for a store release), add "asset" and "sha256"
# to the lock; scripts/update-wbe.sh does that. The pinned build's SHA-256 is checked.
#
#   WBE_ZIP=/path/to/dist-webview.zip scripts/fetch-wbe.sh   use a local zip instead (for testing;
#                                                             its SHA-256 is not checked)
# See docs/wbe.md.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
lock="$root/shared/wbe.lock"
dest="$root/shared/wbe"

field() { sed -nE "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\1/p" "$lock" | head -n 1; }
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
# True when shared/wbe/ already holds the build with this stamp.
have() { [ -f "$dest/.source" ] && [ "$(cat "$dest/.source")" = "$1" ] && [ -f "$dest/webview.json" ]; }

repo="$(field repo)"; tag="$(field tag)"; asset="$(field asset)"; want="$(field sha256)"
# The tag can contain a slash (test/development), which must be encoded in URLs.
etag="${tag//\//%2F}"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [ -n "${WBE_ZIP:-}" ]; then
  stamp="local:$WBE_ZIP"
  have "$stamp" && exit 0
  cp "$WBE_ZIP" "$tmp/wbe.zip"
elif [ -n "$asset" ]; then
  # Pinned: exactly this build, checked against its SHA-256.
  stamp="$want"
  have "$stamp" && exit 0
  url="https://github.com/$repo/releases/download/$etag/$asset"
  echo "Downloading $url"
  curl -fsSL --retry 3 -o "$tmp/wbe.zip" "$url" || {
    echo "Could not download the pinned $asset; it may have been replaced on the $tag release." >&2
    echo "Remove \"asset\" and \"sha256\" from shared/wbe.lock to take the newest build, or pin another." >&2
    exit 1
  }
  got="$(sha256 "$tmp/wbe.zip")"
  if [ "$got" != "$want" ]; then
    echo "SHA-256 of $asset is $got, but shared/wbe.lock expects $want." >&2
    echo "The release changed: run scripts/update-wbe.sh to take the new build on purpose." >&2
    exit 1
  fi
else
  # Normal: the newest webview build on the release.
  token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
  api="https://api.github.com/repos/$repo/releases/tags/$etag"
  latest="$(curl -fsSL --retry 3 ${token:+-H "Authorization: Bearer $token"} "$api" |
    grep -oE '"name"[[:space:]]*:[[:space:]]*"[^"]*-webview\.zip"' | head -n 1 | sed -E 's/.*"([^"]*)"$/\1/')" || latest=""
  if [ -z "$latest" ]; then
    if [ -f "$dest/webview.json" ]; then
      echo "warning: could not find the newest WBE build on the $tag release; keeping the one in shared/wbe/." >&2
      exit 0
    fi
    echo "Could not find a *-webview.zip on the $tag release of $repo." >&2
    exit 1
  fi
  stamp="latest:$latest"
  have "$stamp" && exit 0
  url="https://github.com/$repo/releases/download/$etag/$latest"
  echo "Downloading $url"
  curl -fsSL --retry 3 -o "$tmp/wbe.zip" "$url" || {
    echo "Could not download $latest." >&2
    exit 1
  }
fi

mkdir -p "$tmp/x"
unzip -q "$tmp/wbe.zip" -d "$tmp/x"
# Accept a zip with the files at the top or inside one folder (dist-webview/).
src="$tmp/x"
[ -f "$src/webview.json" ] || src="$(dirname "$(find "$tmp/x" -name webview.json -maxdepth 2 | head -n 1)")"
[ -f "$src/webview.json" ] || { echo "No webview.json in the WBE zip." >&2; exit 1; }

rm -rf "$dest"
mkdir -p "$dest"
cp -R "$src/." "$dest/"
echo "$stamp" > "$dest/.source"
echo "WBE $(sed -nE 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' "$dest/webview.json" | head -n 1) is in shared/wbe/"
