#!/usr/bin/env bash
set -Eeuo pipefail
ISO="${1:-}"
[[ -n "$ISO" && -f "$ISO" ]] || { echo 'Usage: validate-iso.sh image.iso' >&2; exit 2; }
command -v xorriso >/dev/null || { echo 'Missing xorriso.' >&2; exit 1; }
report="$(xorriso -indev "$ISO" -report_el_torito plain 2>&1)" || { printf '%s\n' "$report" >&2; exit 1; }
printf '%s\n' "$report"
grep -Eqi 'BIOS|Platform ID.*0x00' <<<"$report" || { echo 'BIOS boot entry missing.' >&2; exit 1; }
grep -Eqi 'UEFI|EFI|0xef' <<<"$report" || { echo 'UEFI boot entry missing.' >&2; exit 1; }
listing="$(xorriso -indev "$ISO" -ls /casper 2>&1)" || { printf '%s\n' "$listing" >&2; exit 1; }
grep -q filesystem.squashfs <<<"$listing" || { echo 'Casper filesystem missing.' >&2; exit 1; }
[[ "$(stat -c %s "$ISO")" -gt 1000000000 ]] || { echo 'ISO too small.' >&2; exit 1; }
sha256sum "$ISO"
echo 'Structural inspection passed; VM boot and installer are not tested.'
