<#
.SYNOPSIS
    Intune Detection Script - Detects whether a registry value exists and is compliant.

.DESCRIPTION
    Checks if the specified registry value exists, has the correct type, and matches
    the desired value. Returns exit code 0 (compliant) or 1 (non-compliant) for Intune.

    Exit Codes:
        0 = Compliant
        1 = Non-Compliant

.NOTES
    Author:  NAME
    Date:    2026-02-25
    Logging: CMTrace-compatible via Write-CMTraceLog to C:\Windows\Logs\Scripts
#>

#Requires -Version 5.1

# ============================================================================
# CONFIGURATION - Edit these values per deployment
# ============================================================================

$ScriptName = "Detect-RegistryValue"
$RegistryPath = "HKLM:\SOFTWARE\Contoso\Example"
$ValueName = "ExampleSetting"
$DesiredValue = 1
$ValueType = [Microsoft.Win32.RegistryValueKind]::DWord

# Supported ValueType options:
#   [Microsoft.Win32.RegistryValueKind]::String        - REG_SZ
#   [Microsoft.Win32.RegistryValueKind]::ExpandString   - REG_EXPAND_SZ
#   [Microsoft.Win32.RegistryValueKind]::DWord          - REG_DWORD
#   [Microsoft.Win32.RegistryValueKind]::QWord          - REG_QWORD
#   [Microsoft.Win32.RegistryValueKind]::Binary         - REG_BINARY  (set $DesiredValue to [byte[]]@(0x01,0x02))
#   [Microsoft.Win32.RegistryValueKind]::MultiString    - REG_MULTI_SZ (set $DesiredValue to @("String1","String2"))

# ============================================================================
# LOGGING SETUP
# ============================================================================

$LogDirectory = "C:\Windows\Logs\Scripts"
$Script:LogFilePath = Join-Path -Path $LogDirectory -ChildPath "$ScriptName.log"

# Dot-source Write-CMTraceLog from the same directory as this script
. (Join-Path -Path $PSScriptRoot -ChildPath "Write-CmTraceLog.ps1")

# Ensure log directory exists
if (-not (Test-Path -Path $LogDirectory)) {
    try {
        New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null
    }
    catch {
        Write-Error "Failed to create log directory: $($_.Exception.Message)"
        exit 1
    }
}

# ============================================================================
# FUNCTIONS
# ============================================================================

function Test-RegistryValue {
    <#
    .SYNOPSIS
        Tests whether a registry value exists and matches the desired state.

    .DESCRIPTION
        Returns a PSCustomObject with Compliant (bool), CurrentValue, and Message properties.

    .PARAMETER Path
        The full registry path to test.

    .PARAMETER Name
        The name of the registry value.

    .PARAMETER ExpectedValue
        The expected value to compare against.

    .PARAMETER Type
        The expected RegistryValueKind type.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [AllowNull()]
        $ExpectedValue,

        [Parameter(Mandatory)]
        [Microsoft.Win32.RegistryValueKind]$Type
    )

    # Check if the registry path exists
    if (-not (Test-Path -Path $Path)) {
        Write-CMTraceLog -Message "Registry path does not exist: $Path" -Severity 2
        return [PSCustomObject]@{
            Compliant    = $false
            CurrentValue = $null
            Message      = "Registry path does not exist."
        }
    }

    # Check if the named value exists
    $key = Get-Item -Path $Path -ErrorAction SilentlyContinue
    if ($null -eq $key -or $key.GetValueNames() -notcontains $Name) {
        Write-CMTraceLog -Message "Registry value '$Name' does not exist under '$Path'." -Severity 2
        return [PSCustomObject]@{
            Compliant    = $false
            CurrentValue = $null
            Message      = "Registry value does not exist."
        }
    }

    # Read current value and its type
    $currentValue = $key.GetValue($Name)
    $currentType = $key.GetValueKind($Name)

    # Check type match
    if ($currentType -ne $Type) {
        Write-CMTraceLog -Message "Type mismatch for '$Name'. Expected: $Type, Found: $currentType." -Severity 2
        return [PSCustomObject]@{
            Compliant    = $false
            CurrentValue = $currentValue
            Message      = "Value type mismatch. Expected: $Type, Found: $currentType."
        }
    }

    # Type-aware value comparison
    $valuesMatch = Compare-RegistryValue -CurrentValue $currentValue -ExpectedValue $ExpectedValue -Type $Type

    if ($valuesMatch) {
        Write-CMTraceLog -Message "Registry value '$Name' is compliant. Value: $currentValue" -Severity 1
        return [PSCustomObject]@{
            Compliant    = $true
            CurrentValue = $currentValue
            Message      = "Value is compliant."
        }
    }
    else {
        Write-CMTraceLog -Message "Registry value '$Name' mismatch. Expected: $ExpectedValue, Found: $currentValue." -Severity 2
        return [PSCustomObject]@{
            Compliant    = $false
            CurrentValue = $currentValue
            Message      = "Value mismatch. Expected: $ExpectedValue, Found: $currentValue."
        }
    }
}

function Compare-RegistryValue {
    <#
    .SYNOPSIS
        Performs a type-aware comparison between two registry values.

    .PARAMETER CurrentValue
        The current value read from the registry.

    .PARAMETER ExpectedValue
        The desired/expected value.

    .PARAMETER Type
        The RegistryValueKind used to determine comparison strategy.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowNull()]
        $CurrentValue,

        [AllowNull()]
        $ExpectedValue,

        [Parameter(Mandatory)]
        [Microsoft.Win32.RegistryValueKind]$Type
    )

    # Handle null cases
    if ($null -eq $CurrentValue -and $null -eq $ExpectedValue) { return $true }
    if ($null -eq $CurrentValue -or $null -eq $ExpectedValue) { return $false }

    switch ($Type) {
        'Binary' {
            # Compare byte arrays element-by-element
            $currentBytes = [byte[]]$CurrentValue
            $expectedBytes = [byte[]]$ExpectedValue
            if ($currentBytes.Length -ne $expectedBytes.Length) { return $false }
            for ($i = 0; $i -lt $currentBytes.Length; $i++) {
                if ($currentBytes[$i] -ne $expectedBytes[$i]) { return $false }
            }
            return $true
        }
        'MultiString' {
            # Compare string arrays
            $currentArr = [string[]]$CurrentValue
            $expectedArr = [string[]]$ExpectedValue
            if ($currentArr.Length -ne $expectedArr.Length) { return $false }
            for ($i = 0; $i -lt $currentArr.Length; $i++) {
                if ($currentArr[$i] -ne $expectedArr[$i]) { return $false }
            }
            return $true
        }
        default {
            # Scalar comparison (String, ExpandString, DWord, QWord)
            return $CurrentValue -eq $ExpectedValue
        }
    }
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

Write-CMTraceLog -Message "===== $ScriptName - Starting =====" -Severity 1
Write-CMTraceLog -Message "Registry Path  : $RegistryPath" -Severity 1
Write-CMTraceLog -Message "Value Name     : $ValueName" -Severity 1
Write-CMTraceLog -Message "Desired Value  : $DesiredValue" -Severity 1
Write-CMTraceLog -Message "Value Type     : $ValueType" -Severity 1

$detectionResult = Test-RegistryValue -Path $RegistryPath -Name $ValueName -ExpectedValue $DesiredValue -Type $ValueType

if ($detectionResult.Compliant) {
    Write-CMTraceLog -Message "Device is COMPLIANT. No remediation needed." -Severity 1
    Write-CMTraceLog -Message "===== $ScriptName - Complete =====" -Severity 1
    exit 0
}
else {
    Write-CMTraceLog -Message "Device is NON-COMPLIANT. $($detectionResult.Message)" -Severity 2
    Write-CMTraceLog -Message "===== $ScriptName - Complete =====" -Severity 1
    exit 1
}
