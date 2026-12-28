# New-Win11EnterpriseIso

Extract a specific Windows edition (default: **Windows 11 Enterprise**) from a multi-edition ISO, export it to a single-index `install.wim`, and rebuild a bootable UEFI + BIOS ISO using `oscdimg.exe`.

## Prerequisites

| Requirement | Details |
|---|---|
| **OS** | Windows 10 / 11 / Server |
| **PowerShell** | 5.1+ (run as **Administrator**) |
| **DISM module** | Ships with Windows — provides `Get-WindowsImage` and `Export-WindowsImage` |
| **Windows ADK** | [Deployment Tools](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install) must be installed for `oscdimg.exe` |

## Parameters

| Parameter | Required | Default | Description |
|---|---|---|---|
| `-IsoPath` | ✅ | — | Full path to the source multi-edition Windows ISO |
| `-OutputIsoPath` | ✅ | — | Full path for the rebuilt single-edition ISO (parent directory must exist) |
| `-WorkingRoot` | | `C:\ISO_Work` | Temporary extraction directory |
| `-EditionName` | | `Windows 11 Enterprise` | Edition to extract (exact match first, then wildcard fallback) |
| `-VolumeLabel` | | `W11_ENT` | UDF volume label for the output ISO |
| `-OscdimgPath` | | ADK default (amd64) | Path to `oscdimg.exe` |
| `-Force` | | `$false` | Overwrite the output ISO if it already exists |
| `-CleanupOnSuccess` | | `$false` | Remove working folders after a successful build |
| `-RemoveWorkingRootIfEmpty` | | `$false` | Also remove `WorkingRoot` if empty after cleanup |
| `-WhatIf` / `-Confirm` | | — | Standard PowerShell safety switches (ShouldProcess) |

## Usage

### Basic — extract Windows 11 Enterprise

```powershell
.\New-Win11EnterpriseIso.ps1 `
    -IsoPath "D:\ISOs\Win11_24H2_Multi.iso" `
    -OutputIsoPath "D:\ISOs\Win11_Enterprise.iso"
```

### Extract a different edition

```powershell
.\New-Win11EnterpriseIso.ps1 `
    -IsoPath "D:\ISOs\Win11_24H2_Multi.iso" `
    -OutputIsoPath "D:\ISOs\Win11_Pro.iso" `
    -EditionName "Windows 11 Pro" `
    -VolumeLabel "W11_PRO"
```

### Overwrite existing output and clean up after

```powershell
.\New-Win11EnterpriseIso.ps1 `
    -IsoPath "D:\ISOs\Win11_24H2_Multi.iso" `
    -OutputIsoPath "D:\ISOs\Win11_Enterprise.iso" `
    -Force `
    -CleanupOnSuccess `
    -RemoveWorkingRootIfEmpty
```

### Dry run (preview actions without making changes)

```powershell
.\New-Win11EnterpriseIso.ps1 `
    -IsoPath "D:\ISOs\Win11_24H2_Multi.iso" `
    -OutputIsoPath "D:\ISOs\Win11_Enterprise.iso" `
    -WhatIf
```

### Custom working directory and oscdimg path

```powershell
.\New-Win11EnterpriseIso.ps1 `
    -IsoPath "D:\ISOs\Win11_24H2_Multi.iso" `
    -OutputIsoPath "D:\ISOs\Win11_Enterprise.iso" `
    -WorkingRoot "E:\Temp\ISO_Work" `
    -OscdimgPath "C:\Tools\oscdimg.exe"
```

## How It Works

```mermaid
flowchart TD
    A[Mount source ISO] --> B[Locate install.wim or install.esd]
    B --> C[List editions & match by name]
    C --> D[Copy ISO contents to working directory]
    D --> E[Export matched edition to single-index WIM]
    E --> F[Replace install.wim in working tree]
    F --> G[Build bootable ISO with oscdimg]
    G --> H[Validate output WIM]
    H --> I[Dismount source ISO]
    I --> J{CleanupOnSuccess?}
    J -- Yes --> K[Remove working folders]
    J -- No --> L[Done]
    K --> L
```

1. **Mount** the source ISO and detect the drive letter
2. **Identify** the install image (`install.wim` or `install.esd`)
3. **Match** the requested edition by name (exact, then wildcard)
4. **Copy** all ISO contents to a working directory via `robocopy`
5. **Export** the matched edition index to a new single-index `install.wim`
6. **Replace** `sources\install.wim` in the working tree (removes `install.esd` if present)
7. **Build** a bootable UEFI + BIOS ISO with `oscdimg.exe`
8. **Validate** by listing the images in the resulting `install.wim`
9. **Cleanup** working folders if `-CleanupOnSuccess` is specified and the build succeeded

## Logging

A timestamped transcript log is automatically saved to `WorkingRoot` (e.g. `C:\ISO_Work\New-Win11EnterpriseIso_20260223_200500.log`). Elapsed time is printed at the end of every run.

## Author

Christopher Macnichol
