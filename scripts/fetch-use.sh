#!/bin/sh
# scripts/fetch-use.sh -- puts one library that the program holds beside this library in a
# directory, for the build alone: a git repository at a commit, or a symbolic
# link to a directory on this machine. A stamp file beside the directory says
# what is there, so a second build with the same URL and commit does nothing.
#
#   scripts/fetch-use.sh <url-or-path> <commit-or-empty> <dest-dir>
set -eu

url=${1:?usage: fetch-use.sh <url-or-path> <commit-or-empty> <dest-dir>}
commit=${2-}
dest=${3:?usage: fetch-use.sh <url-or-path> <commit-or-empty> <dest-dir>}
stamp="$dest.stamp"
die() { echo "fetch-use: $*" >&2; exit 1; }

want="$url $commit"
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ -e "$dest" ]; then
    exit 0
fi

mkdir -p "$(dirname "$dest")"
rm -rf "$dest"
if [ -d "$url" ]; then
    [ -z "$commit" ] || die "$url is a directory, and it takes no commit"
    ln -s "$(CDPATH= cd -- "$url" && pwd)" "$dest"
else
    command -v git >/dev/null 2>&1 || die "git is not on this machine, and $url needs it"
    git clone -q "$url" "$dest" || die "git clone failed: $url"
    if [ -n "$commit" ]; then
        git -C "$dest" checkout -q --detach "$commit" || die "$url has no commit $commit"
    fi
fi
printf '%s\n' "$want" > "$stamp"
echo "fetch-use: $url -> $dest"
