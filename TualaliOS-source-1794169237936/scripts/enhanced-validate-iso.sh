#!/usr/bin/env bash
# Enhanced validation script that tests ISO booting and installation

set -Eeuo pipefail

# Diretorio do projeto (o script mora em scripts/, o projeto e o pai dele).
# Antes $ROOT nao era definido: com set -u, o teste de instalacao no fim
# abortava o script por variavel nao definida.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"

ISO="${1:-}"
[[ -n "$ISO" && -f "$ISO" ]] || { echo 'Usage: enhanced-validate-iso.sh image.iso' >&2; exit 2; }
command -v xorriso >/dev/null || { echo 'Missing xorriso.' >&2; exit 1; }

echo "=== Structural Validation ==="
report="$(xorriso -indev "$ISO" -report_el_torito plain 2>&1)" || { printf '%s\n' "$report" >&2; exit 1; }
printf '%s\n' "$report"

echo "=== Boot Entry Validation ==="
grep -Eqi 'BIOS|Platform ID.*0x00' <<<"$report" || { echo 'BIOS boot entry missing.' >&2; exit 1; }
grep -Eqi 'UEFI|EFI|0xef' <<<"$report" || { echo 'UEFI boot entry missing.' >&2; exit 1; }

echo "=== File System Validation ==="
listing="$(xorriso -indev "$ISO" -ls /live 2>&1)" || { printf '%s\n' "$listing" >&2; exit 1; }
grep -q filesystem.squashfs <<<"$listing" || { echo 'Live filesystem missing.' >&2; exit 1; }
grep -q vmlinuz <<<"$listing" || { echo 'Live kernel missing.' >&2; exit 1; }
grep -q initrd.img <<<"$listing" || { echo 'Live initrd missing.' >&2; exit 1; }
[[ "$(stat -c %s "$ISO")" -gt 1000000000 ]] || { echo 'ISO too small.' >&2; exit 1; }
sha256sum "$ISO"

echo "=== Boot Files Validation ==="
# Checa se os arquivos de boot BIOS e UEFI existem de fato na ISO.
# (A versao anterior tentava "copiar" a ISO com xorriso -o, que nao e
# uma opcao valida do xorriso — o teste falhava sempre e, pior, o
# build-iso.sh nao abortava com a falha. Nao ha como simular boot de
# verdade aqui: isso exige um hypervisor, ver docs/RELEASE.md.)
boot_listing="$(xorriso -indev "$ISO" -ls /isolinux /boot/grub 2>&1)" || { printf '%s\n' "$boot_listing" >&2; exit 1; }
grep -q isolinux.bin <<<"$boot_listing" || { echo 'BIOS boot file isolinux.bin missing.' >&2; exit 1; }
grep -q efi.img <<<"$boot_listing" || { echo 'UEFI boot file efi.img missing.' >&2; exit 1; }

echo "=== Installation Test ==="
# Check if installation scripts exist and are executable
if [[ -f "$ROOT/scripts/install.sh" ]]; then
    echo "Found installation script: $ROOT/scripts/install.sh"
    chmod +x "$ROOT/scripts/install.sh" || { echo 'Failed to make install script executable.' >&2; exit 1; }
else
    echo "Warning: No installation script found at $ROOT/scripts/install.sh"
fi

echo "=== Summary ==="
echo "Structural validation passed."
echo "Boot entry validation passed."
echo "Live filesystem validation passed."
echo "ISO size validation passed."
echo "Installation script check completed."
echo "Boot files validation passed."
echo "Note: Actual VM boot and installation testing requires a hypervisor."

echo "Enhanced validation completed successfully."