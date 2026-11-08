#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=../config/release.env
source "$ROOT/config/release.env"
WORK="$ROOT/.work"; DIST="$ROOT/dist"
BASE="$WORK/$UBUNTU_ISO_NAME"; TREE="$WORK/iso-tree"; ROOTFS="$WORK/rootfs"
SQUASH="$TREE/casper/filesystem.squashfs"; OUTPUT="$DIST/TualaliOS.iso"; PARTIAL="$OUTPUT.partial"
MOUNTED=(); RESOLV_SAVED=0
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
need(){ command -v "$1" >/dev/null 2>&1 || die "Missing tool: $1"; }
cleanup(){
 set +e
 for p in "${MOUNTED[@]}"; do mountpoint -q "$p" && umount -R "$p"; done
 if [[ "$RESOLV_SAVED" == 1 && -e "$ROOTFS/etc/resolv.conf.original" ]]; then
  rm -f -- "$ROOTFS/etc/resolv.conf"; mv -- "$ROOTFS/etc/resolv.conf.original" "$ROOTFS/etc/resolv.conf"
 fi
 [[ ! -e "$PARTIAL" ]] || rm -f -- "$PARTIAL"
}
for c in curl sha256sum xorriso unsquashfs mksquashfs mount mountpoint umount chroot awk sed grep df du find glib-compile-schemas; do need "$c"; done
[[ $EUID -eq 0 ]] || die 'Run with sudo on Ubuntu 24.04.'
[[ "$(uname -m)" == x86_64 ]] || die 'Build host must be x86-64.'
. /etc/os-release
[[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 24.04* ]] || die 'Build host must be Ubuntu 24.04.'
[[ ! -e "$WORK" && ! -L "$WORK" ]] || die "Work directory exists; inspect before retry: $WORK"
[[ ! -e "$OUTPUT" && ! -e "$PARTIAL" ]] || die "Output exists; move it aside before rebuilding: $OUTPUT"
mkdir -p "$WORK" "$DIST"
free_kib="$(df -Pk "$WORK" | awk 'NR==2{print $4}')"
[[ "$free_kib" =~ ^[0-9]+$ && "$free_kib" -ge 48000000 ]] || die 'Need at least 35 GiB free.'
trap cleanup EXIT

curl --fail --location --retry 3 "$UBUNTU_SHA256SUMS_URL" -o "$WORK/SHA256SUMS"
manifest_hash="$(awk -v f="$UBUNTU_ISO_NAME" '$2=="*"f{print $1}' "$WORK/SHA256SUMS")"
[[ "$manifest_hash" == "$UBUNTU_ISO_SHA256" ]] || die 'Pinned hash differs from official manifest.'
if [[ ! -f "$BASE" ]]; then
 curl --fail --location --retry 3 "$UBUNTU_ISO_URL" -o "$BASE.part"
 printf '%s  %s\n' "$UBUNTU_ISO_SHA256" "$BASE.part" | sha256sum --check --status || die 'Base ISO checksum mismatch.'
 mv -- "$BASE.part" "$BASE"
fi
printf '%s  %s\n' "$UBUNTU_ISO_SHA256" "$BASE" | sha256sum --check --status || die 'Cached ISO checksum mismatch.'

mkdir "$TREE" "$ROOTFS"
xorriso -osirrox on -indev "$BASE" -extract / "$TREE" >/dev/null 2>&1
[[ -f "$SQUASH" ]] || die 'Missing casper/filesystem.squashfs.'
unsquashfs -d "$ROOTFS" "$SQUASH" >/dev/null
cp -a "$ROOTFS/etc/resolv.conf" "$ROOTFS/etc/resolv.conf.original"; RESOLV_SAVED=1
rm -f -- "$ROOTFS/etc/resolv.conf"; cp --dereference /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
for p in dev proc sys run; do
 mkdir -p "$ROOTFS/$p"; mount --rbind "/$p" "$ROOTFS/$p"; mount --make-rslave "$ROOTFS/$p"; MOUNTED+=("$ROOTFS/$p")
done
mapfile -t packages < <(awk 'NF && $1 !~ /^#/' "$ROOT/config/packages.list")
if (("${#packages[@]}" > 0)); then
 chroot "$ROOTFS" apt-get update
 chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
 chroot "$ROOTFS" apt-get clean
 rm -rf -- "$ROOTFS/var/lib/apt/lists/"*
fi
cleanup; MOUNTED=(); RESOLV_SAVED=0
install -D -m 0644 "$ROOT/branding/tualali-wallpaper.svg" "$ROOTFS/usr/share/backgrounds/tualali/tualali-wallpaper.svg"
mkdir -p "$ROOTFS/usr/share/glib-2.0/schemas"
cat > "$ROOTFS/usr/share/glib-2.0/schemas/99_tualali.gschema.override" <<'EOF'
[org.gnome.desktop.background]
picture-uri='file:///usr/share/backgrounds/tualali/tualali-wallpaper.svg'
picture-uri-dark='file:///usr/share/backgrounds/tualali/tualali-wallpaper.svg'
color-shading-type='solid'
primary-color='#07162f'
EOF
glib-compile-schemas "$ROOTFS/usr/share/glib-2.0/schemas"
if [[ -f "$ROOTFS/usr/lib/os-release" ]]; then sed -i -e 's/^NAME=.*/NAME="Tualali OS"/' -e 's/^PRETTY_NAME=.*/PRETTY_NAME="Tualali OS 24.04 LTS"/' "$ROOTFS/usr/lib/os-release"; fi
printf 'Tualali OS 0.1.0 (Ubuntu 24.04 LTS) x86-64\n' > "$TREE/.disk/info"
while IFS= read -r -d '' cfg; do
 sed -i -e 's/Try or Install Ubuntu/Try or Install Tualali OS/g' -e 's/Install Ubuntu/Install Tualali OS/g' "$cfg"
done < <(find "$TREE" -type f \( -name grub.cfg -o -name loopback.cfg \) -print0)
mksquashfs "$ROOTFS" "$SQUASH.new" -noappend -comp xz -b 1M
mv -- "$SQUASH.new" "$SQUASH"
du -sx --block-size=1 "$ROOTFS" | awk '{print $1}' > "$TREE/casper/filesystem.size"
(cd "$TREE" && find . -type f ! -name md5sum.txt -print0 | sort -z | xargs -0 md5sum > md5sum.txt)
xorriso -indev "$BASE" -outdev "$PARTIAL" -update_r "$TREE" / -volid "$ISO_LABEL" -boot_image any replay -commit
"$ROOT/scripts/validate-iso.sh" "$PARTIAL"
mv -- "$PARTIAL" "$OUTPUT"; sha256sum "$OUTPUT" > "$OUTPUT.sha256"
printf 'Candidate ISO: %s\nNot release-validated until docs/RELEASE.md passes.\n' "$OUTPUT"
