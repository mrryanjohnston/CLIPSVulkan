#!/bin/sh
# scripts/fetch-clips.sh -- puts a pristine CLIPS tree in a directory: the
# 6.4.2 release tarball, checked against CLIPS_SHA256 when that is set, or a
# Subversion branch at a revision. The tree gets a .clips-source stamp that
# says where it came from.
#
#   scripts/fetch-clips.sh tarball <url> <archive-path> <dest-dir>
#   scripts/fetch-clips.sh svn <url> <revision> <dest-dir>
set -eu

kind=${1:?usage: fetch-clips.sh <tarball|svn> <url> <archive-path|revision> <dest-dir>}
url=${2:?usage: fetch-clips.sh <tarball|svn> <url> <archive-path|revision> <dest-dir>}
third=${3:?usage: fetch-clips.sh <tarball|svn> <url> <archive-path|revision> <dest-dir>}
dest=${4:?usage: fetch-clips.sh <tarball|svn> <url> <archive-path|revision> <dest-dir>}

die() { echo "fetch-clips: $*" >&2; exit 1; }

fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$2" "$1"
    else
        die "neither curl nor wget is installed"
    fi
}

staging="$dest.incoming"
rm -rf "$staging"
mkdir -p "$staging"
trap 'rm -rf "$staging"' EXIT INT TERM

case "$kind" in
tarball)
    archive=$third
    if [ ! -f "$archive" ]; then
        echo "fetch-clips: downloading $url"
        mkdir -p "$(dirname "$archive")"
        fetch "$url" "$archive.incoming" || die "download failed: $url"
        mv "$archive.incoming" "$archive"
    fi
    if [ -n "${CLIPS_SHA256:-}" ]; then
        actual=$(sha256sum "$archive" 2>/dev/null | cut -d' ' -f1 || shasum -a 256 "$archive" | cut -d' ' -f1)
        [ "$actual" = "$CLIPS_SHA256" ] || die "$archive has the digest $actual, not $CLIPS_SHA256"
    fi
    tar --strip-components=2 -xf "$archive" -C "$staging" || die "could not unpack $archive"
    description="tarball $url"
    ;;
svn)
    revision=$third
    command -v svn >/dev/null 2>&1 || die "svn is not installed; CLIPS_VERSION=6.4.2 needs no svn"
    echo "fetch-clips: exporting $url at r$revision"
    svn export -q --force -r "$revision" "$url" "$staging" || die "svn export failed: $url at r$revision"
    description="svn $url at r$revision"
    ;;
*)
    die "unknown source kind '$kind': expected tarball or svn"
    ;;
esac

[ -f "$staging/makefile" ] || die "no makefile in the tree fetched from $url"
printf '%s\n' "$description" > "$staging/.clips-source"
rm -rf "$dest"
mkdir -p "$(dirname "$dest")"
mv "$staging" "$dest"
trap - EXIT INT TERM
echo "fetch-clips: $description -> $dest"
