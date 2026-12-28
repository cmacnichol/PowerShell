#Requires -RunAsAdministrator
#Requires -Modules Dism

<#
.SYNOPSIS
  Extract a specific Windows edition (default: Windows 11 Enterprise) from a multi-edition ISO
  by exporting the desired index to a single-index install.wim, then rebuild a bootable ISO
  (UEFI+BIOS) using oscdimg.exe.

.PARAMETER IsoPath
  Full path to the source multi-edition Windows ISO file.

.PARAMETER OutputIsoPath
  Full path for the rebuilt single-edition ISO. The parent directory must already exist.

.PARAMETER WorkingRoot
  Root folder for temporary extraction work. Defaults to C:\ISO_Work.

.PARAMETER EditionName
  The Windows edition to extract. Matches exactly first, then falls back to a
  wildcard (*contains*) match. Defaults to "Windows 11 Enterprise".

.PARAMETER VolumeLabel
  UDF volume label written to the output ISO. Defaults to "W11_ENT".

.PARAMETER OscdimgPath
  Full path to oscdimg.exe. Defaults to the standard ADK amd64 location.

.PARAMETER Force
  Overwrite the output ISO file if it already exists.

.PARAMETER CleanupOnSuccess
  When specified, removes the working folders after a successful ISO build.

.PARAMETER RemoveWorkingRootIfEmpty
  When specified along with -CleanupOnSuccess, also removes the WorkingRoot
  directory if it ends up empty after cleanup.

.EXAMPLE
  .\New-Win11EnterpriseIso.ps1 -IsoPath "D:\ISOs\Win11_Multi.iso" -OutputIsoPath "D:\ISOs\Win11_Enterprise.iso"

  Extracts the Windows 11 Enterprise edition from the multi-edition ISO and
  creates a new bootable single-edition ISO.

.EXAMPLE
  .\New-Win11EnterpriseIso.ps1 -IsoPath "D:\ISOs\Win11_Multi.iso" -OutputIsoPath "D:\ISOs\Win11_Pro.iso" -EditionName "Windows 11 Pro" -VolumeLabel "W11_PRO" -CleanupOnSuccess

  Extracts Windows 11 Pro, sets a custom volume label, and cleans up the
  working directory after a successful build.

.NOTES
  Author: Christopher Macnichol
  - Uses PowerShell DISM module cmdlets:
      Get-WindowsImage, Export-WindowsImage
  - oscdimg.exe is included with Windows ADK Deployment Tools and has a common default path.

  Requirements:
    - Windows ADK Deployment Tools installed
    - PowerShell DISM module

  Changelog:
    2026-02-23 - Christopher Macnichol: Initial version. Extract single edition from multi-edition ISO
                and rebuild as bootable UEFI+BIOS ISO using oscdimg.
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path $_ })]
    [string]$IsoPath,

    [Parameter(Mandatory = $true)]
    [ValidateScript({ Test-Path (Split-Path $_ -Parent) })]
    [string]$OutputIsoPath,

    [string]$WorkingRoot = "C:\ISO_Work",

    [string]$EditionName = "Windows 11 Enterprise",

    [string]$VolumeLabel = "W11_ENT",

    # Hard-coded default path (amd64). User can override if needed.
    [string]$OscdimgPath = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe',

    # Overwrite the output ISO if it already exists
    [switch]$Force,

    # Cleanup working folders if the ISO was created successfully
    [switch]$CleanupOnSuccess,

    # Optionally remove the entire WorkingRoot if it ends up empty after cleanup
    [switch]$RemoveWorkingRootIfEmpty
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info($m) { Write-Host "[INFO] $m" -ForegroundColor Cyan }
function Write-Ok($m) { Write-Host "[ OK ] $m" -ForegroundColor Green }

# Admin check handled by #Requires -RunAsAdministrator

function Assert-Oscdimg([string]$Path) {
    # Pre-check requested: verify oscdimg.exe exists before doing anything else.
    if (-not (Test-Path -LiteralPath $Path)) {
        throw @"
oscdimg.exe not found at:
  $Path

Install Windows ADK (Deployment Tools) or set -OscdimgPath to the correct location.
Typical ADK location pattern:
  C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\<arch>\Oscdimg\oscdimg.exe
"@
    }
}

function Get-InstallImageFileFromMountedIso([char]$DriveLetter) {
    $sources = Join-Path "$DriveLetter`:" "sources"
    $wim = Join-Path $sources "install.wim"
    $esd = Join-Path $sources "install.esd"

    if (Test-Path -LiteralPath $wim) { return $wim }
    if (Test-Path -LiteralPath $esd) { return $esd }

    throw "Neither install.wim nor install.esd found under $sources"
}

# ---- MAIN ----

# Resolve IsoPath to absolute so Mount-DiskImage doesn't fail on relative paths
$IsoPath = (Resolve-Path -LiteralPath $IsoPath).Path

Assert-Oscdimg -Path $OscdimgPath

# Guard against overwriting existing output
if ((Test-Path -LiteralPath $OutputIsoPath) -and -not $Force) {
    throw "Output file already exists: $OutputIsoPath. Use -Force to overwrite."
}

# Track success so cleanup only happens when ISO creation truly succeeded
$success = $false

# Start elapsed-time tracking
$stopwatch = [Diagnostics.Stopwatch]::StartNew()

# Start transcript log in WorkingRoot for later troubleshooting
$transcriptPath = $null
try {
    New-Item -ItemType Directory -Force -Path $WorkingRoot | Out-Null
    $transcriptPath = Join-Path $WorkingRoot "New-Win11EnterpriseIso_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    Start-Transcript -Path $transcriptPath -Append | Out-Null
    Write-Info "Transcript logging to: $transcriptPath"
}
catch {
    Write-Warning "Could not start transcript: $_"
    $transcriptPath = $null
}

$mount = $null
try {
    # ---- Step 1/6: Mount ISO ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Mounting source ISO..." -PercentComplete 0
    Write-Info "Mounting ISO: $IsoPath"
    $mount = Mount-DiskImage -ImagePath $IsoPath -PassThru
    $vol = $mount | Get-Volume
    $drive = $vol.DriveLetter
    if (-not $drive) { throw "Failed to determine mounted drive letter." }
    Write-Ok "ISO mounted at drive $drive`:"

    $imageFile = Get-InstallImageFileFromMountedIso -DriveLetter $drive
    Write-Info "Found image file: $imageFile"

    # ---- Step 2/6: Identify edition ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Identifying edition..." -PercentComplete 10
    Write-Info "Listing editions via Get-WindowsImage..."
    # Get-WindowsImage returns objects with ImageName and ImageIndex (Index).
    $images = Get-WindowsImage -ImagePath $imageFile

    # Exact match first, then fallback to contains
    $match = $images | Where-Object { $_.ImageName -eq $EditionName } | Select-Object -First 1
    if (-not $match) {
        $match = $images | Where-Object { $_.ImageName -like "*$EditionName*" } | Select-Object -First 1
    }

    if (-not $match) {
        Write-Host ""
        Write-Host "Available editions:" -ForegroundColor Yellow
        $images | Select-Object ImageIndex, ImageName | Format-Table -AutoSize | Out-String | Write-Host
        throw "Edition '$EditionName' not found in the image. Set -EditionName to exactly match one of the ImageName values above."
    }

    $index = [int]$match.ImageIndex
    Write-Ok "Selected '$($match.ImageName)' at Index $index"

    # Working folders
    $workIso = Join-Path $WorkingRoot "ISO_Source"
    $workWimDir = Join-Path $WorkingRoot "WIM"
    New-Item -ItemType Directory -Force -Path $workIso, $workWimDir | Out-Null

    # ---- Step 3/6: Copy ISO contents ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Copying ISO contents to working directory..." -PercentComplete 20
    Write-Info "Copying ISO contents to: $workIso"

    if ($PSCmdlet.ShouldProcess($workIso, "Robocopy ISO contents")) {
        robocopy "$drive`:\" $workIso /E /NFL /NDL /NJH /NJS | Out-Null
        if ($LASTEXITCODE -ge 8) {
            throw "Robocopy failed with exit code $LASTEXITCODE"
        }
        Write-Ok "ISO contents copied"
    }

    # ---- Step 4/6: Export WIM ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Exporting edition to single-index WIM..." -PercentComplete 40
    $destWim = Join-Path $workWimDir "install.wim"
    Write-Info "Exporting Index $index to single-index WIM: $destWim"

    if ($PSCmdlet.ShouldProcess($destWim, "Export-WindowsImage Index $index")) {
        Export-WindowsImage `
            -SourceImagePath $imageFile `
            -SourceIndex $index `
            -DestinationImagePath $destWim `
            -CompressionType Max `
            -CheckIntegrity | Out-Null

        Write-Ok "Export complete"

        # Replace install.wim in ISO source tree
        $targetWimPath = Join-Path $workIso "sources\install.wim"
        Copy-Item -Force $destWim $targetWimPath
        Write-Ok "Replaced sources\install.wim in working ISO tree"

        # Optional cleanup if original had install.esd
        $maybeEsd = Join-Path $workIso "sources\install.esd"
        if (Test-Path -LiteralPath $maybeEsd) {
            Remove-Item -Force -LiteralPath $maybeEsd
            Write-Info "Removed sources\install.esd (optional cleanup)"
        }
    }

    # ---- Step 5/6: Build ISO ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Building bootable ISO with oscdimg..." -PercentComplete 70

    # Boot sector files used to make ISO bootable (BIOS + UEFI)
    $EtfsBoot = Join-Path $workIso "boot\etfsboot.com"
    $EfiBoot = Join-Path $workIso "efi\microsoft\boot\efisys.bin"

    # Validate boot files
    if (-not (Test-Path $EtfsBoot)) { throw "Missing BIOS boot file: $EtfsBoot" }
    if (-not (Test-Path $EfiBoot)) { throw "Missing UEFI boot file: $EfiBoot" }

    Write-Info "Creating bootable ISO with oscdimg..."

    # Format arguments
    $oscdimgArgs = @(
        "-m"
        "-o"
        "-u2"
        "-udfver102"
        "-l$VolumeLabel"
        "-bootdata:2#p0,e,b$EtfsBoot#pEF,e,b$EfiBoot"
        "`"$workIso`""
        "`"$OutputIsoPath`""
    ) -join ' '

    if ($PSCmdlet.ShouldProcess($OutputIsoPath, "Create bootable ISO with oscdimg")) {
        $process = Start-Process -FilePath $OscdimgPath -ArgumentList $oscdimgArgs -Wait -PassThru -NoNewWindow

        if ($process.ExitCode -ne 0) {
            throw "oscdimg failed with exit code $($process.ExitCode)"
        }

        $success = $true
    }

    # ---- Step 6/6: Validate ----
    Write-Progress -Activity "New-Win11EnterpriseIso" -Status "Validating output..." -PercentComplete 95
    Write-Ok "DONE. New ISO created: $OutputIsoPath"

    Write-Info "Validation: listing images in the resulting install.wim..."
    $targetWimPath = Join-Path $workIso "sources\install.wim"
    Get-WindowsImage -ImagePath $targetWimPath | Select-Object ImageIndex, ImageName | Format-Table -AutoSize

    Write-Progress -Activity "New-Win11EnterpriseIso" -Completed
}
finally {
    if ($mount) {
        Write-Info "Dismounting ISO..."
        Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue
        Write-Ok "ISO dismounted"
    }

    # Cleanup only if enabled AND ISO creation succeeded
    if ($CleanupOnSuccess -and $success) {
        Write-Info "CleanupOnSuccess enabled and ISO creation succeeded. Cleaning working folders..."

        $workIso = Join-Path $WorkingRoot "ISO_Source"
        $workWimDir = Join-Path $WorkingRoot "WIM"

        foreach ($p in @($workIso, $workWimDir)) {
            if (Test-Path -LiteralPath $p) {
                Write-Info "Removing: $p"
                Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        if ($RemoveWorkingRootIfEmpty -and (Test-Path -LiteralPath $WorkingRoot)) {
            $remaining = Get-ChildItem -LiteralPath $WorkingRoot -Force -ErrorAction SilentlyContinue
            if (-not $remaining) {
                Write-Info "WorkingRoot is empty. Removing: $WorkingRoot"
                Remove-Item -LiteralPath $WorkingRoot -Force -ErrorAction SilentlyContinue
            }
        }

        Write-Ok "Cleanup complete"
    }

    # Stop transcript and report elapsed time
    $stopwatch.Stop()
    Write-Info "Elapsed time: $($stopwatch.Elapsed.ToString('hh\:mm\:ss'))"

    if ($transcriptPath) {
        try { Stop-Transcript | Out-Null } catch { }
        Write-Info "Transcript saved to: $transcriptPath"
    }
}