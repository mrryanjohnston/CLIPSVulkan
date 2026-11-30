#!/bin/sh
# scripts/fetch-dep.sh -- gets one version of the external dependency into a
# directory: a release tarball, checked against its digest, or a shallow
# clone of a git branch.
#
#   scripts/fetch-dep.sh tarball <url> <sha256> <dest-dir>
#   scripts/fetch-dep.sh git <url> <dest-dir>
set -eu

kind=${1:?usage: fetch-dep.sh <tarball|git> ...}
die() { echo "fetch-dep: $*" >&2; exit 1; }

case "$kind" in
tarball)
    url=${2:?} sha256=${3:?} dest=${4:?}
    archive="$dest.tar.gz"
    mkdir -p "$(dirname "$dest")"
    if [ ! -f "$archive" ]; then
        echo "fetch-dep: downloading $url"
        curl -fsSL -o "$archive.incoming" "$url" || die "download failed: $url"
        mv "$archive.incoming" "$archive"
    fi
    actual=$(sha256sum "$archive" | cut -d' ' -f1)
    [ "$actual" = "$sha256" ] || die "$archive has the digest $actual, not $sha256"
    rm -rf "$dest"
    mkdir -p "$dest"
    tar --strip-components=1 -xf "$archive" -C "$dest" || die "could not unpack $archive"
    ;;
git)
    url=${2:?} dest=${3:?}
    rm -rf "$dest"
    mkdir -p "$(dirname "$dest")"
    git clone -q --depth 1 "$url" "$dest" || die "git clone failed: $url"
    ;;
*)
    die "unknown source kind '$kind': expected tarball or git"
    ;;
esac
printf '%s\n' "$kind $2" > "$dest/.$(basename "$dest" | sed 's/-.*//')-source"
echo "fetch-dep: $2 -> $dest"
