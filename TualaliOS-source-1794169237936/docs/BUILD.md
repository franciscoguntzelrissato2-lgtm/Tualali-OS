# Build and validate

## Status

No Tualali OS ISO has been built or VM-tested. This source package is only a build scaffold. Do not distribute an image until every release gate in RELEASE.md passes.

## Host

Use Ubuntu 24.04 x86-64, sudo, network access, and at least 45 GiB free. Install:

    sudo apt update
    sudo apt install -y curl xorriso squashfs-tools libglib2.0-bin shellcheck qemu-system-x86 qemu-utils ovmf

Run the source checks:

    for f in scripts/*.sh; do bash -n "$f"; done
    shellcheck scripts/*.sh

Build from the project root:

    sudo bash scripts/build-iso.sh

The script checks the pinned Ubuntu 24.04.5.1 Desktop amd64 checksum against the official manifest at https://releases.ubuntu.com/24.04/, customizes the Live filesystem, and replays upstream El Torito boot data. Package versions resolve at build time, so the result is not byte-for-byte reproducible.

Outputs: dist/TualaliOS.iso and dist/TualaliOS.iso.sha256. The script refuses an existing .work or output path; inspect leftovers before retrying.

## Structural check

    bash scripts/validate-iso.sh dist/TualaliOS.iso

This does not prove the ISO boots or the installer is safe.

## VM validation

    bash scripts/vm-launch.sh dist/TualaliOS.iso bios
    bash scripts/vm-launch.sh dist/TualaliOS.iso uefi

The helper creates a new 40 GiB qcow2 virtual disk and refuses to overwrite an existing one. Install only inside that disposable VM. Never attach a host disk or physical USB device.
