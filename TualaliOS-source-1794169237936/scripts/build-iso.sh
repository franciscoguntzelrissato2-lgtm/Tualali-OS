#!/usr/bin/env bash
# Tualali OS 0.1.2 — build a partir da ISO live do Debian 13 (trixie) GNOME.
# Base: debian-live-13.8.0-amd64-gnome.iso (live/filesystem.squashfs).
# A base anterior era Ubuntu 24.04.5.1, cuja ISO usa casper em camadas
# (minimal.squashfs etc.) e nao tem casper/filesystem.squashfs, entao o
# script antigo nao conseguia construir a ISO. A base Debian 13 tambem
# resolve a divergencia antiga: o pacote tualali-desktop ja escreve o
# os-release como Debian 13 (trixie), e o live-config do Debian e o que
# o pacote usa para o autologin no modo live.
set -Eeuo pipefail
umask 022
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
BASE="$WORK/$DEBIAN_ISO_NAME"; TREE="$WORK/iso-tree"; ROOTFS="$WORK/rootfs"
SQUASH="$TREE/live/filesystem.squashfs"; OUTPUT="$DIST/TualaliOS.iso"; PARTIAL="$OUTPUT.partial"
MOUNTED=(); RESOLV_SAVED=0; HOSTS_SAVED=0
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
need(){ command -v "$1" >/dev/null 2>&1 || die "Missing tool: $1"; }
cleanup(){
 set +e
 for p in "${MOUNTED[@]}"; do mountpoint -q "$p" && umount -R "$p"; done
 if [[ "$RESOLV_SAVED" == 1 && -e "$ROOTFS/etc/resolv.conf.original" ]]; then
  rm -f -- "$ROOTFS/etc/resolv.conf"; mv -- "$ROOTFS/etc/resolv.conf.original" "$ROOTFS/etc/resolv.conf"
 fi
 if [[ "$HOSTS_SAVED" == 1 && -e "$ROOTFS/etc/hosts.original" ]]; then
  rm -f -- "$ROOTFS/etc/hosts"; mv -- "$ROOTFS/etc/hosts.original" "$ROOTFS/etc/hosts"
 fi
 [[ ! -e "$PARTIAL" ]] || rm -f -- "$PARTIAL"
}
for c in curl sha256sum xorriso unsquashfs mksquashfs mount mountpoint umount chroot awk sed grep df du find glib-compile-schemas gpg dpkg-query; do need "$c"; done
[[ $EUID -eq 0 ]] || die 'Run with sudo.'
[[ "$(uname -m)" == x86_64 ]] || die 'Build host must be x86-64.'
. /etc/os-release
# Host de build: Tualali OS, Debian 13 ou Ubuntu 24.04 (a maquina de build
# atual e Ubuntu; o sistema dentro da ISO e Debian 13, nao o host).
[[ "${ID:-}" == TuaLali || "${ID:-}" == tualali || "${ID:-}" == debian || "${ID:-}" == ubuntu ]] || die 'Build host must be Tualali OS, Debian 13 or Ubuntu 24.04.'
# Reaproveita um .work de uma tentativa anterior: mantem a ISO base e o
# .deb ja baixados e verificados (o download e a parte mais lenta) e
# limpa so iso-tree/rootfs, que sao refeitos do zero.
if [[ -e "$WORK" || -L "$WORK" ]]; then
 echo "Aviso: .work ja existe; reaproveitando ISO base e .deb, limpando iso-tree/rootfs."
 rm -rf -- "$WORK/iso-tree" "$WORK/rootfs"
fi
[[ ! -e "$OUTPUT" && ! -e "$PARTIAL" ]] || die "Output exists; move it aside before rebuilding: $OUTPUT"
mkdir -p "$WORK" "$DIST"
free_kib="$(df -Pk "$WORK" | awk 'NR==2{print $4}')"
[[ "$free_kib" =~ ^[0-9]+$ && "$free_kib" -ge 48000000 ]] || die 'Need at least 35 GiB free.'
trap cleanup EXIT

curl --fail --location --retry 3 --retry-all-errors --retry-delay 5 "$DEBIAN_SHA256SUMS_URL" -o "$WORK/SHA256SUMS"
# O SHA256SUMS do Debian usa dois espacos e sem '*' antes do nome
# (estilo Ubuntu: '*nome'). Aceita os dois formatos.
manifest_hash="$(awk -v f="$DEBIAN_ISO_NAME" '$2==f || $2=="*"f{print $1}' "$WORK/SHA256SUMS")"
[[ "$manifest_hash" == "$DEBIAN_ISO_SHA256" ]] || die 'Pinned hash differs from official manifest.'
if [[ ! -f "$BASE" ]]; then
 curl --fail --location --retry 3 --retry-all-errors --retry-delay 5 -C - "$DEBIAN_ISO_URL" -o "$BASE.part"
 printf '%s  %s\n' "$DEBIAN_ISO_SHA256" "$BASE.part" | sha256sum --check --status || die 'Base ISO checksum mismatch.'
 mv -- "$BASE.part" "$BASE"
fi
printf '%s  %s\n' "$DEBIAN_ISO_SHA256" "$BASE" | sha256sum --check --status || die 'Cached ISO checksum mismatch.'

# Baixa o .deb do Tualali (fonte: tualali-pacotes, mesma versao da ISO) e
# confere o SHA256 antes de instalar. Sem isso, um .deb trocado/faltando
# so seria percebido no meio do chroot.
if [[ ! -f "$DEB_PATH" ]]; then
 curl --fail --location --retry 3 --retry-all-errors --retry-delay 5 "$DEB_URL" -o "$DEB_PATH.part"
 printf '%s  %s\n' "$TUALALI_DEB_SHA256" "$DEB_PATH.part" | sha256sum --check --status || die 'tualali-desktop .deb checksum mismatch.'
 mv -- "$DEB_PATH.part" "$DEB_PATH"
fi
printf '%s  %s\n' "$TUALALI_DEB_SHA256" "$DEB_PATH" | sha256sum --check --status || die 'Cached tualali-desktop .deb checksum mismatch.'

mkdir "$TREE" "$ROOTFS"
xorriso -osirrox on -indev "$BASE" -extract / "$TREE" >/dev/null 2>&1
[[ -f "$SQUASH" ]] || die 'Missing live/filesystem.squashfs.'
[[ -f "$TREE/live/vmlinuz" && -f "$TREE/live/initrd.img" ]] || die 'Missing live/vmlinuz or live/initrd.img.'
# Rotulo original do volume (o menu de boot do Debian pode procurar por ele).
ORIG_VOLID="$(xorriso -indev "$BASE" -pvd_info 2>/dev/null | awk -F': ' '/^Volume id/{gsub(/'"'"'/,"",$2); print $2; exit}' || true)"
unsquashfs -d "$ROOTFS" "$SQUASH" >/dev/null
cp -a "$ROOTFS/etc/resolv.conf" "$ROOTFS/etc/resolv.conf.original"; RESOLV_SAVED=1
rm -f -- "$ROOTFS/etc/resolv.conf"; cp --dereference /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
chmod 644 "$ROOTFS/etc/resolv.conf"
# O /etc/hosts do rootfs live vem vazio (0 bytes), mas o apt do chroot
# precisa resolver o proxy de saida do host (hatch-egress-proxy), cujo
# apelido so existe no /etc/hosts do host. Copia junto com o resolv.conf
# e o cleanup restaura o original.
cp -a "$ROOTFS/etc/hosts" "$ROOTFS/etc/hosts.original" 2>/dev/null || true; HOSTS_SAVED=1
rm -f -- "$ROOTFS/etc/hosts"; cp --dereference /etc/hosts "$ROOTFS/etc/hosts"
chmod 644 "$ROOTFS/etc/hosts"
# A ISO live do Debian traz uma fonte apt para o meio live
# (file:/run/live/medium), que nao existe dentro do chroot de build —
# o apt-get update morre nela. Desabilita so no rootfs da ISO.
for f in "$ROOTFS/etc/apt/sources.list" "$ROOTFS"/etc/apt/sources.list.d/*; do
 [[ -f "$f" ]] || continue
 sed -i -e '/file:\/run\/live\/medium/ s/^/# desabilitado no build: /' "$f"
done
for p in dev proc sys run; do
 mkdir -p "$ROOTFS/$p"; mount --rbind "/$p" "$ROOTFS/$p"; mount --make-rslave "$ROOTFS/$p"; MOUNTED+=("$ROOTFS/$p")
done
mapfile -t packages < <(awk 'NF && $1 !~ /^#/' "$ROOT/config/packages.list")
if (("${#packages[@]}" > 0)); then
 chroot "$ROOTFS" apt-get update
 chroot "$ROOTFS" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
fi
# --- tualali-desktop 0.1.2 dentro da ISO ---
# Ordem: dpkg -i primeiro (ele instala o keyring novo + o repositorio),
# depois apt-get install -f resolve as dependencias dele nos arquivos do Debian.
# Se alguma dependencia nao existir no trixie (ex.: gir1.2-webkit2-4.1), o
# apt-get install -f falha aqui e o build para — e o .deb precisa ser ajustado.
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
cleanup; set -e; MOUNTED=(); RESOLV_SAVED=0; HOSTS_SAVED=0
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
# como Debian 13 (trixie) no chroot — agora isso e verdade, nao uma
# divergencia. So corrige se o pacote nao tiver definido.
if ! grep -q '^NAME="Tualali OS"' "$ROOTFS/usr/lib/os-release" 2>/dev/null; then
 sed -i -e 's/^NAME=.*/NAME="Tualali OS"/' -e "s/^PRETTY_NAME=.*/PRETTY_NAME=\"Tualali OS $TUALALI_VERSION (Debian $DEBIAN_RELEASE trixie)\"/" "$ROOTFS/usr/lib/os-release" || true
fi
printf 'Tualali OS %s (Debian %s trixie) x86-64\n' "$TUALALI_VERSION" "$DEBIAN_RELEASE" > "$TREE/.disk/info"
# Menu de boot: troca o nome Debian pelo Tualali e, se o menu procurar o
# volume pelo rotulo original, troca pelo rotulo novo (ISO_LABEL).
while IFS= read -r -d '' cfg; do
 sed -i -e 's/Debian GNU\/Linux Live/Tualali OS Live/g' -e 's/Debian GNU\/Linux/Tualali OS/g' -e 's/Debian Live/Tualali OS Live/g' "$cfg"
 if [[ -n "${ORIG_VOLID:-}" ]]; then
  sed -i "s|$ORIG_VOLID|$ISO_LABEL|g" "$cfg" || true
 fi
done < <(find "$TREE" -type f \( -name grub.cfg -o -name live.cfg -o -name isolinux.cfg -o -name loopback.cfg \) -print0)
mksquashfs "$ROOTFS" "$SQUASH.new" -noappend -comp xz -b 1M
mv -- "$SQUASH.new" "$SQUASH"
du -sx --block-size=1 "$ROOTFS" | awk '{print $1}' > "$TREE/live/filesystem.size"
# Manifesto de pacotes do live: regenera com o que esta instalado de fato
# (base + pacotes extras + tualali-desktop).
if [[ -f "$TREE/live/filesystem.manifest" ]]; then
 dpkg-query --admindir="$ROOTFS/var/lib/dpkg" -W -f='${binary:Package} ${Version}\n' 2>/dev/null | sort > "$TREE/live/filesystem.manifest" || echo 'Aviso: nao consegui regenerar filesystem.manifest.'
fi
if [[ -f "$TREE/md5sum.txt" ]]; then
 (cd "$TREE" && find . -type f ! -name md5sum.txt -print0 | sort -z | xargs -0 md5sum > md5sum.txt)
fi
xorriso -indev "$BASE" -outdev "$PARTIAL" -update_r "$TREE" / -volid "$ISO_LABEL" -boot_image any replay -commit
"$ROOT/scripts/enhanced-validate-iso.sh" "$PARTIAL" || die 'Validacao da ISO falhou; ISO nao gerada.'
mv -- "$PARTIAL" "$OUTPUT"; sha256sum "$OUTPUT" > "$OUTPUT.sha256"
printf 'Candidate ISO: %s\nNot release-validated until docs/RELEASE.md passes.\n' "$OUTPUT"
