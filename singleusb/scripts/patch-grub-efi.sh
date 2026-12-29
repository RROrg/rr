#!/bin/sh
# Patch GRUB EFI prefixes on a mounted RR1 (p5) partition.
# Usage: sudo sh patch-grub-efi.sh /mnt/rr1
set -eu
ROOT="${1:-/mnt/rr1}"
if [ ! -d "$ROOT/EFI" ]; then
  echo "usage: $0 <mounted-RR1-root>" >&2
  exit 2
fi
find "$ROOT" -type f \( -iname '*.efi' -o -iname 'bootx64.efi' -o -iname 'bootia32.efi' \) -print | while read -r f; do
  echo "patching $f"
  perl -0777 -pi -e 's/\(,msdos1\)/\(,msdos5\)/g; s/\(,gpt1\)/\(,gpt5\)/g' "$f"
done
echo "verify with: grep -aoE '\(,(msdos|gpt)[0-9]\)' $ROOT/EFI -r | sort -u"
