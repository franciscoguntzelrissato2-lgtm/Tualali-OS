#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=../config/release.env
source "$ROOT/config/release.env"
WORK="$ROOT/.work"; DIST="$ROOT/dist"
# Pacote Tualali que vai dentro da ISO (o mesmo publicado no tualali-pacotes).
# O nome deriva de TUALALI_VERSION; ao subir de versao, atualize tambem
# TUALALI_DEB_SHA256 em config/release.env.
DEB_FILE="tualali-desktop_${TUALALI_VERSION}_all.deb"
DEB_URL="${TUALALI_DEB_BASE_URL}/${DEB_FILE}"
DEB_PATH="$WORK/$DEB_FILE"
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
for c in curl sha256sum xorriso unsquashfs mksquashfs mount mountpoint umount chroot awk sed grep df du find glib-compile-schemas gpg dpkg-query; do need "$c"; done
[[ $EUID -eq 0 ]] || die 'Run with sudo on TuaLali OS.'
[[ "$(uname -m)" == x86_64 ]] || die 'Build host must be x86-64.'
. /etc/os-release
# Tualali OS, ou Ubuntu 24.04 (a base da ISO). Antes so aceitava Tualali,
# o que impedia rodar o build numa maquina Ubuntu limpa.
[[ "${ID:-}" == TuaLali || "${ID:-}" == ubuntu ]] || die 'Build host must be TuaLali OS or Ubuntu 24.04.'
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

# Baixa o .deb do Tualali (fonte: tualali-pacotes, mesma versao da ISO) e
# confere o SHA256 antes de instalar. Sem isso, um .deb trocado/faltando
# so seria percebido no meio do chroot.
if [[ ! -f "$DEB_PATH" ]]; then
 curl --fail --location --retry 3 "$DEB_URL" -o "$DEB_PATH.part"
 printf '%s  %s\n' "$TUALALI_DEB_SHA256" "$DEB_PATH.part" | sha256sum --check --status || die 'tualali-desktop .deb checksum mismatch.'
 mv -- "$DEB_PATH.part" "$DEB_PATH"
fi
printf '%s  %s\n' "$TUALALI_DEB_SHA256" "$DEB_PATH" | sha256sum --check --status || die 'Cached tualali-desktop .deb checksum mismatch.'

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
fi
# --- tualali-desktop 0.1.2 dentro da ISO ---
# Antes o script nao instalava o pacote: a ISO saia so com papel de parede
# + 3 pacotes extras, sem Loja, Atualizacao de Software, diagnostico, etc.
# Ordem: dpkg -i primeiro (ele instala o keyring novo + o repositorio),
# depois apt-get install -f resolve as dependencias dele nos arquivos do Ubuntu.
cp -- "$DEB_PATH" "$ROOTFS/tmp/$DEB_FILE"
chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive dpkg -i "/tmp/$DEB_FILE" || true
chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get install -f -y
chroot "$ROOTFS" apt-get clean
rm -f -- "$ROOTFS/tmp/$DEB_FILE"
rm -rf -- "$ROOTFS/var/lib/apt/lists/"*
# Verificacao: a ISO nao pode sair sem o pacote na versao certa.
installed="$(chroot "$ROOTFS" dpkg-query -W -f='${Version}' tualali-desktop 2>/dev/null || true)"
[[ "$installed" == "$TUALALI_VERSION" ]] || die "tualali-desktop instalado ($installed) difere de TUALALI_VERSION ($TUALALI_VERSION)."
[[ "$(cat "$ROOTFS/usr/share/tualali/VERSION" 2>/dev/null || true)" == "$TUALALI_VERSION" ]] || die 'VERSION dentro do pacote nao bate com TUALALI_VERSION.'
[[ -f "$ROOTFS/usr/share/keyrings/tualali-archive-keyring.asc" ]] || die 'Keyring do Tualali nao encontrado no rootfs.'
[[ -f "$ROOTFS/etc/apt/sources.list.d/tualali.sources" ]] || die 'tualali.sources nao encontrado no rootfs.'
key_fp="$(gpg --show-keys --with-colons "$ROOTFS/usr/share/keyrings/tualali-archive-keyring.asc" 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}')"
[[ "$key_fp" == "$TUALALI_KEY_FINGERPRINT" ]] || die "Keyring dentro do pacote nao e a chave nova ($TUALALI_KEY_FINGERPRINT). Encontrado: ${key_fp:-nenhum}."
echo "tualali-desktop $installed instalado na ISO, com a chave nova."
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
# os-release: o postinst do tualali-desktop (aplicar) ja define o os-release
# dele no chroot. Nao sobrescrever aqui com outro PRETTY_NAME, senao a ISO
# sai com NAME/PRETTY_NAME de um lado e ID/VERSION_CODENAME de outro.
# TODO: resolver a divergencia de base - o aplicar escreve "base Debian 13
# (trixie)" mas a ISO e construida sobre Ubuntu 24.04. Ate la, vale o do pacote.
if ! grep -q '^NAME="Tualali OS"' "$ROOTFS/usr/lib/os-release" 2>/dev/null; then
 sed -i -e 's/^NAME=.*/NAME="Tualali OS"/' -e "s/^PRETTY_NAME=.*/PRETTY_NAME=\"Tualali OS $TUALALI_VERSION (Ubuntu $UBUNTU_RELEASE LTS)\"/" "$ROOTFS/usr/lib/os-release" || true
fi
printf 'Tualali OS %s (Ubuntu %s LTS) x86-64\n' "$TUALALI_VERSION" "$UBUNTU_RELEASE" > "$TREE/.disk/info"
while IFS= read -r -d '' cfg; do
 sed -i -e 's/Try or Install Ubuntu/Try or Install Tualali OS/g' -e 's/Install Ubuntu/Install Tualali OS/g' "$cfg"
done < <(find "$TREE" -type f \( -name grub.cfg -o -name loopback.cfg \) -print0)
mksquashfs "$ROOTFS" "$SQUASH.new" -noappend -comp xz -b 1M
mv -- "$SQUASH.new" "$SQUASH"
du -sx --block-size=1 "$ROOTFS" | awk '{print $1}' > "$TREE/casper/filesystem.size"
(cd "$TREE" && find . -type f ! -name md5sum.txt -print0 | sort -z | xargs -0 md5sum > md5sum.txt)
xorriso -indev "$BASE" -outdev "$PARTIAL" -update_r "$TREE" / -volid "$ISO_LABEL" -boot_image any replay -commit
"$ROOT/scripts/enhanced-validate-iso.sh" "$PARTIAL"
mv -- "$PARTIAL" "$OUTPUT"; sha256sum "$OUTPUT" > "$OUTPUT.sha256"
printf 'Candidate ISO: %s\nNot release-validated until docs/RELEASE.md passes.\n' "$OUTPUT"
