# TPM Control

**Turn the TPM on or off from inside Windows — for PCs whose BIOS has no TPM switch.**

![TPM Control main screen](docs/screenshot.jpg)

| Confirmation before every change | Compatibility report |
|---|---|
| ![Turn TPM off dialog](docs/dialog.jpg) | ![Compatibility report](docs/compatibility.jpg) |

Many laptops (for example some ASUS TUF models) don't offer a setting to disable the
TPM (Intel PTT / AMD fTPM) in their BIOS. TPM Control does the next best thing: it stops
Windows from loading the TPM driver, so Windows and apps can no longer see or use the
TPM. One keypress turns it back on.

## Features

- **Detects your PC automatically:** brand, model, laptop/desktop, processor, UEFI and
  Secure Boot, BIOS version, Windows version and build, TPM type (Intel PTT, AMD fTPM,
  Pluton, or a discrete chip from Infineon, Nuvoton, STMicro and others) and TPM version.
- **Compatibility checks before any change:** Windows 10/11, admin rights, a TPM is
  present, the TPM driver setting exists, drive encryption, work/school PC, virtual machine.
  If a check fails, the tool won't change anything.
- **Protects you from BitLocker lock-out:** if your drive is encrypted, it shows your
  recovery key and offers to decrypt the drive *before* turning the TPM off.
- **Fully reversible:** "Turn TPM on" puts the driver and device back to the Windows defaults.
- **Keyboard-driven terminal UI:** arrow keys, Enter, number shortcuts, confirmation dialogs.
- **No install and no dependencies:** a single PowerShell script plus a launcher.

## Requirements

- Windows 10 or Windows 11 (any edition, any language)
- Windows PowerShell 5.1 (built into Windows)
- An administrator account

## Download and run

1. Download the latest `TPM-Control-vX.Y.Z.zip` from the
   [Releases](../../releases) page.
2. Right-click the zip → **Properties** → tick **Unblock** → **OK**. This stops Windows
   blocking a script you downloaded.
3. Extract the zip.
4. Double-click **`TPM Control.bat`** and click **Yes** when Windows asks for
   administrator rights.

### Controls

| Key        | Action                                  |
|------------|-----------------------------------------|
| ↑ / ↓      | Move through the menu                   |
| Enter      | Run the selected action                 |
| 1 – 4      | Shortcut for each menu item             |
| ← / →      | Choose a button in a dialog             |
| Esc        | Cancel / go back / quit                 |

## How it works

Windows marks the TPM device as one that can't be disabled, so Device Manager and
`Disable-PnpDevice` return *"Not supported"*. TPM Control changes the start type of the
TPM driver instead:

| Action       | Registry value                                               |
|--------------|--------------------------------------------------------------|
| Turn TPM off | `HKLM\SYSTEM\CurrentControlSet\Services\TPM` → `Start = 4` (disabled) |
| Turn TPM on  | `HKLM\SYSTEM\CurrentControlSet\Services\TPM` → `Start = 3` (Windows default), and the TPM device is re-enabled if it was disabled |

The change takes effect after a restart. The TPM hardware/firmware itself is **not**
changed. Another operating system, or a fresh Windows install, will still see it.

## ⚠️ Before you turn the TPM off

- **Drive encryption (BitLocker / Device Encryption):** if it's on, the PC will ask for a
  recovery key at startup. The tool checks this and offers to decrypt first.
- **Windows Hello:** PIN, face and fingerprint sign-in stop working. Make sure you know your
  account **password**.
- **Games and apps that require a TPM** (for example some anti-cheat systems such as
  Valorant's Vanguard) won't start.
- **Work or school PCs:** your organization may require the TPM. Ask your IT department first.

## Compatibility

TPM Control works on any Windows 10/11 PC with a TPM 1.2 or 2.0 that Windows can see,
whatever the brand. Open **Compatibility** in the menu to see every check for your PC:

- 🟢 passed
- 🟡 works, but read the note
- 🔴 blocks the tool (nothing will be changed)

## Building from source

```powershell
.\build.ps1
```

This checks the script for syntax errors and creates `dist\TPM-Control-v<version>.zip`.

To see a screen without admin rights and without changing anything (`-Screen` can be
`main`, `report` or `dialog`):

```powershell
powershell -ExecutionPolicy Bypass -File src\TpmControl.ps1 -Preview -Hold -Screen main
```

> `src/TpmControl.ps1` must stay saved as **UTF-8 with BOM**, or Windows PowerShell 5.1
> shows the box-drawing characters as garbage. `build.ps1` checks this.

### Releasing

1. Update `$AppVersion` in `src/TpmControl.ps1` and add an entry to `CHANGELOG.md`.
2. Commit, then tag and push: `git tag v3.0.0` and `git push origin v3.0.0`.
3. The **Release** workflow builds the zip and publishes it on the Releases page.

## Project layout

```
TPM Control.bat          launcher (double-click this)
src/TpmControl.ps1       the tool
build.ps1                builds the release zip
docs/                    screenshots for this README
.github/workflows/       CI (lint + build + smoke test) and release
```

## Disclaimer

This tool changes a Windows system setting. It's provided as-is, without warranty (see
[LICENSE](LICENSE)). Use it at your own risk, and make sure you have your BitLocker
recovery key and account password before turning the TPM off.
