# Changelog

All notable changes to this project are listed here.
This project follows [Semantic Versioning](https://semver.org/).

## [3.0.0]

### Added
- Automatic device detection: brand, model, laptop/desktop type, processor, UEFI and
  Secure Boot, BIOS version, Windows version and build.
- TPM type and version detection (Intel PTT, AMD fTPM, Microsoft Pluton, discrete chips).
- Compatibility checks and a **Compatibility** report screen. Changes are blocked when a
  check fails.
- Work/school PC and virtual machine warnings.
- Works on non-English Windows (the TPM is found by its hardware ID).
- Build script, CI and release workflows.
- `-Preview -Hold -Screen main|report|dialog` to view screens without making changes.

### Changed
- Renamed to **TPM Control**. The launcher is now `TPM Control.bat`.
- Dashboard layout: Device and TPM panels side by side, an Actions panel that greys out
  options when the PC isn't compatible, centred dialogs with a drop shadow, and a status
  bar showing the mode and version.

## [2.1.0]

### Changed
- Redesigned the interface: panels, status badges, key-hint bar, dialog buttons.

### Fixed
- Clicking inside the window could freeze the tool (Windows QuickEdit mode).

## [2.0.0]

### Added
- Turn the TPM off by blocking the TPM driver at startup (works when the BIOS has no switch).
- Turn the TPM back on, including re-enabling a disabled TPM device.
- Menu, status display, drive-encryption safety check, restart prompt.

## [1.0.0]

- First version: checked the TPM and drive encryption, then restarted into the BIOS.
