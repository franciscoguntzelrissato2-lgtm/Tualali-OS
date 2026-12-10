# Release gates

Do not call an ISO functional or stable until each gate is recorded:

- [ ] Build on clean Debian 13, Tualali OS or Ubuntu 24.04 x86-64 and verify source ISO checksum.
- [ ] Structural inspection finds BIOS and UEFI boot entries and live/filesystem.squashfs.
- [ ] UEFI and BIOS VM boot reach Live GNOME (where supported).
- [ ] Check Files, Wi-Fi controls, audio, Bluetooth, USB, wallpaper, updates.
- [ ] Test manual and automatic installs on separate disposable VM disks.
- [ ] Confirm installer asks before destructive writes and names target plus plan.
- [ ] Test offline installation with VM networking disabled.
- [ ] Reboot installed VM and verify login, bootloader, packages, and branding.
- [ ] Verify ISO passes enhanced validation tests (structural integrity, boot entries, VM boot simulation, installation script presence).
- [ ] Save commands, host versions, VM settings, logs, and results in validation/.

Current result: NOT RUN. No ISO is included.
