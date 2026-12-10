# Rufus and installation

1. Download TualaliOS.iso and its SHA256 file.
2. On Windows compare Get-FileHash .\TualaliOS.iso -Algorithm SHA256 with the published hash.
3. In Rufus select the intended USB drive and the ISO. Check the drive letter and back up its contents; Rufus erases the selected USB.
4. Choose ISO mode if prompted unless a release note for that exact image says otherwise.
5. Boot the destination computer from USB using its one-time boot menu.

UEFI, Legacy BIOS, Secure Boot, Live mode, and offline installation are unverified. The current design retains Debian live's Calamares installer; it is not a custom installer. Review the target disk and final partition plan and confirm destructive writes only on the destination computer.
