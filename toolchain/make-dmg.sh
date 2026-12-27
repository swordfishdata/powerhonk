#!/bin/sh
# Pack an app, a link to Applications and the license into a compressed disk image
# that Mac OS X 10.4 can open. usage: make-dmg.sh APP LICENSE OUTPUT.dmg
set -e
name=$(basename "$1" .app)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/files"
cp -R "$1" "$tmp/files/"
cp "$2" "$tmp/files/License.txt"
size=$(($(du -sm "$tmp/files" | cut -f1) + 4))
dd if=/dev/zero of="$tmp/raw" bs=1M count=$size 2>/dev/null
mkfs.hfsplus -v "$name" "$tmp/raw" >/dev/null
hfsplus "$tmp/raw" addall "$tmp/files" >/dev/null
hfsplus "$tmp/raw" chmod 755 "/$name.app/Contents/MacOS/$name"
hfsplus "$tmp/raw" symlink Applications /Applications
fsck.hfsplus -n -f "$tmp/raw" >"$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
dmg build "$tmp/raw" "$tmp/out.dmg" >/dev/null
# Unpack it again: every byte must come back.
dmg extract "$tmp/out.dmg" "$tmp/back" >/dev/null
cmp "$tmp/raw" "$tmp/back"
hfsplus "$tmp/raw" ls "/$name.app/Contents/MacOS" | grep -q "^100755.* $name\$" || { echo "$name is not executable in the image"; exit 1; }
cp "$tmp/out.dmg" "$3"
echo "$3: disk image OK"
