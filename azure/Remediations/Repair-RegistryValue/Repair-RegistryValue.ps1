<#
.SYNOPSIS
    Intune Remediation Script - Detects and remediates a registry value.

.DESCRIPTION
    A modular, reusable script for Microsoft Intune proactive remediations.
    Supports all registry value types (String, DWord, QWord, Binary, MultiString, ExpandString).
    Creates or updates registry keys and values as needed.

    Detection: Checks if the specified registry value exists and matches the desired state.
    Remediation: Creates the registry path and sets the value to the desired state.

    Exit Codes:
        0 = Compliant / Remediation Successful
        1 = Non-Compliant / Remediation Failed

.NOTES
    Author:  NAME
    Date:    2026-02-25
    Logging: CMTrace-compatible via Write-CMTraceLog to C:\Windows\Logs\Scripts
#>

#Requires -Version 5.1

# ============================================================================
# CONFIGURATION - Edit these values per deployment
# ============================================================================

$ScriptName = "Repair-RegistryValue"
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

function Set-RegistryValue {
    <#
    .SYNOPSIS
        Creates or updates a registry value, including its parent path if needed.

    .PARAMETER Path
        The full registry path.

    .PARAMETER Name
        The name of the registry value.

    .PARAMETER Value
        The value to set.

    .PARAMETER Type
        The RegistryValueKind to use.

    .OUTPUTS
        [bool] $true if the value was set and verified, $false otherwise.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [AllowNull()]
        $Value,

        [Parameter(Mandatory)]
        [Microsoft.Win32.RegistryValueKind]$Type
    )

    # Map RegistryValueKind to the PropertyType string used by *-ItemProperty cmdlets
    $propertyTypeMap = @{
        [Microsoft.Win32.RegistryValueKind]::String       = 'String'
        [Microsoft.Win32.RegistryValueKind]::ExpandString = 'ExpandString'
        [Microsoft.Win32.RegistryValueKind]::DWord        = 'DWord'
        [Microsoft.Win32.RegistryValueKind]::QWord        = 'QWord'
        [Microsoft.Win32.RegistryValueKind]::Binary       = 'Binary'
        [Microsoft.Win32.RegistryValueKind]::MultiString  = 'MultiString'
    }

    $propertyType = $propertyTypeMap[$Type]
    if (-not $propertyType) {
        Write-CMTraceLog -Message "Unsupported registry value type: $Type" -Severity 3
        return $false
    }

    try {
        # Create registry path if it doesn't exist
        if (-not (Test-Path -Path $Path)) {
            Write-CMTraceLog -Message "Creating registry path: $Path" -Severity 1
            New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
        }

        # Determine whether to create or update
        $existingKey = Get-Item -Path $Path -ErrorAction SilentlyContinue
        if ($null -ne $existingKey -and $existingKey.GetValueNames() -contains $Name) {
            Write-CMTraceLog -Message "Updating existing value '$Name' at '$Path'." -Severity 1
            Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $propertyType -ErrorAction Stop
        }
        else {
            Write-CMTraceLog -Message "Creating new value '$Name' at '$Path'." -Severity 1
            New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $propertyType -Force -ErrorAction Stop | Out-Null
        }

        # Verify the write
        $verifyResult = Test-RegistryValue -Path $Path -Name $Name -ExpectedValue $Value -Type $Type
        if ($verifyResult.Compliant) {
            Write-CMTraceLog -Message "Verification passed. Value '$Name' set successfully." -Severity 1
            return $true
        }
        else {
            Write-CMTraceLog -Message "Verification failed after setting value '$Name'. $($verifyResult.Message)" -Severity 3
            return $false
        }
    }
    catch {
        Write-CMTraceLog -Message "Failed to set registry value '$Name': $($_.Exception.Message)" -Severity 3
        return $false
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

# --- Detection Phase ---
Write-CMTraceLog -Message "--- Detection Phase ---" -Severity 1
$detectionResult = Test-RegistryValue -Path $RegistryPath -Name $ValueName -ExpectedValue $DesiredValue -Type $ValueType

if ($detectionResult.Compliant) {
    Write-CMTraceLog -Message "Device is COMPLIANT. No remediation needed." -Severity 1
    Write-CMTraceLog -Message "===== $ScriptName - Complete =====" -Severity 1
    exit 0
}

# --- Remediation Phase ---
Write-CMTraceLog -Message "--- Remediation Phase ---" -Severity 1
Write-CMTraceLog -Message "Device is NON-COMPLIANT. $($detectionResult.Message)" -Severity 2

$remediationSuccess = Set-RegistryValue -Path $RegistryPath -Name $ValueName -Value $DesiredValue -Type $ValueType

if ($remediationSuccess) {
    Write-CMTraceLog -Message "Remediation SUCCEEDED." -Severity 1
    Write-CMTraceLog -Message "===== $ScriptName - Complete =====" -Severity 1
    exit 0
}
else {
    Write-CMTraceLog -Message "Remediation FAILED." -Severity 3
    Write-CMTraceLog -Message "===== $ScriptName - Complete =====" -Severity 1
    exit 1
}
