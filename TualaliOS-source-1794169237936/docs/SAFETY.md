# Storage safety contract

- Live boot and opening the installer must not modify storage.
- The installer must name the target disk, show the planned partition changes, and wait for explicit confirmation before destructive writes.
- Test only with disposable virtual disks; never attach host disks or physical USB devices.
- Build scripts operate on project files and contain no disk-wiping commands.
- The Debian live Calamares installer is retained unchanged. These requirements are not evidence that the installer passed testing.
