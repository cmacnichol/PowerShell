function Write-CMTraceLog {
    <#
.SYNOPSIS
    Writes a CMTrace-compatible log entry to a specified log file.

.DESCRIPTION
    This function creates a properly formatted CMTrace log entry including timestamp, component name,
    severity level, and thread ID. It supports automatic log file path resolution and outputs messages
    to both the log file and the console with appropriate severity coloring. Supports -WhatIf for dry-run testing.

.PARAMETER Message
    The log message to be written.

.PARAMETER Component
    The name of the component or script section writing the log entry. Defaults to the script name.

.PARAMETER Severity
    Severity level of the log entry:
        1 = Informational (default)
        2 = Warning (yellow)
        3 = Error (red)

.PARAMETER LogFilePath
    Full path to the log file. If not provided, a default path is constructed based on the script location.

.EXAMPLE
    Write-CMTraceLog -Message "Processing started" -Component "IntuneWinWrapper" -Severity 1

.EXAMPLE
    Write-CMTraceLog -Message "Dry run test" -WhatIf

.NOTES
    Author: NAME
    Date: 2025-11-11
#>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [Parameter()]
        [string]$Component = $(if ($MyInvocation.ScriptName) { $MyInvocation.ScriptName } else { "PowerShellScript" }),

        [Parameter()]
        [ValidateRange(1, 3)]
        [int]$Severity = 1,

        [Parameter()]
        [string]$LogFilePath = $Script:LogFilePath
    )

    # Resolve default log file path if not provided
    if (-not $LogFilePath) {
        if ($MyInvocation.MyCommand.Path -and (Test-Path $MyInvocation.MyCommand.Path)) {
            $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
            $parentDir = Split-Path -Parent $scriptDir
            $scriptName = [System.IO.Path]::GetFileNameWithoutExtension($MyInvocation.MyCommand.Path)
            $LogFilePath = Join-Path -Path $parentDir -ChildPath "$scriptName.log"
        }
        else {
            $LogFilePath = Join-Path -Path (Get-Location) -ChildPath "Log.log"
        }
    }

    Write-Verbose "Log file path resolved to: $LogFilePath"

    # Format timestamp
    $timeFormat = Get-Date -Format "HH:mm:ss.ffffff"
    $dateFormat = Get-Date -Format "MM-dd-yyyy"

    # Get thread ID
    $threadId = [System.Threading.Thread]::CurrentThread.ManagedThreadId

    # Escape message for XML
    $messageEscaped = [System.Security.SecurityElement]::Escape($Message)

    # Build CMTrace log entry
    $logEntry = "<![LOG[$messageEscaped]LOG!]><time=`"$timeFormat`" date=`"$dateFormat`" component=`"$Component`" context=`"`" type=`"$Severity`" thread=`"$threadId`" file=`"`">"

    # Write to log file if not WhatIf
    if ($PSCmdlet.ShouldProcess("Log file: $LogFilePath", "Write CMTrace log entry")) {
        try {
            Add-Content -Path $LogFilePath -Value $logEntry -Encoding UTF8 -ErrorAction Stop
        }
        catch {
            Write-Error -Message "Failed to write to log file: $($_.Exception.Message)"
            return
        }
    }

    # Output to console with severity-based formatting
    $consoleMessage = "[$Component] $Message"
    switch ($Severity) {
        1 { Write-Host $consoleMessage -ForegroundColor White }
        2 { Write-Warning $consoleMessage }
        3 { Write-Error $consoleMessage }
    }

    # Return log entry for chaining or testing
    #return $logEntry
}