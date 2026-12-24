# Entry point: reads one JSON request, runs one action, writes the result file.
# powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File Invoke-Engine.ps1 -Request <path>
# Exit code 0 only when the result is ok. Dot-source it to get the functions without running anything.
# Added for Prototype on 2026-12-24; not part of EmuDeck. License: GPL-3.0 (see LICENSE).
param([string]$Request)

. "$PSScriptRoot\SafeFiles.ps1"
. "$PSScriptRoot\..\functions\EmuScripts\emuDeckPCSX2QT.ps1"

function Test-Elevated {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal $identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# A full path on a drive letter: no UNC or device paths, no '..' segments, no streams or wildcards.
function Test-DrivePath($Path) {
    if ($Path -isnot [string] -or $Path -notmatch '^[A-Za-z]:[\\/][^:*?"<>|\x00-\x1F]*\z') { return $false }
    # Windows drops trailing dots and spaces, so '.. ' means '..' too.
    return @($Path -split '[\\/]' | Where-Object { $_ -match '^ *\.[ .]*\.[ .]*\z' }).Count -eq 0
}

# The request as an object, or $null when the text is not a JSON object.
function Read-Request([string]$Path) {
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $data = [IO.File]::ReadAllText($fullPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($data -is [System.Management.Automation.PSCustomObject]) { return $data }
    return $null
}

# The caller deletes the current install after the swap, so neither the new one nor the saves may be in it.
function Test-SeparateFolders($Data) {
    try {
        if (Test-PathInside $Data.engineRoot $Data.packageDirectory) { return $false }
        if ($null -eq $Data.currentDirectory) { return $true }
        return -not ((Test-PathInside $Data.engineRoot $Data.currentDirectory) -or
            (Test-PathInside $Data.packageDirectory $Data.currentDirectory) -or
            (Test-PathInside $Data.currentDirectory $Data.packageDirectory))
    }
    catch { return $false }
}

# A reset works in place, so it is only for the PCSX2 that is in the engine's own folder.
function Test-ResetFolders($Data) {
    if ($null -ne $Data.packageDirectory -or -not (Test-DrivePath $Data.currentDirectory)) { return $false }
    try {
        return (Test-PathInside $Data.currentDirectory $Data.engineRoot) -and
            -not (Test-PathInside $Data.engineRoot $Data.currentDirectory) -and
            [IO.File]::Exists("$(Get-FullPath $Data.currentDirectory)\pcsx2-qt.exe")
    }
    catch { return $false }
}

# resultPath is checked by the caller, because without it there is nowhere to report to.
function Test-Request($Data) {
    $names = 'version', 'action', 'emulator', 'packageDirectory', 'currentDirectory', 'engineRoot', 'gamesRoot', 'resolution', 'progressPath'
    foreach ($name in $names) {
        if ($null -eq $Data.PSObject.Properties[$name]) { return $false }
    }
    if ($Data.version -isnot [int] -or $Data.version -ne 1) { return $false }
    # Comparing a list with -cne filters it, so check the type first.
    foreach ($name in 'action', 'emulator', 'resolution') {
        if ($Data.$name -isnot [string]) { return $false }
    }
    if (@('setup', 'reset') -cnotcontains $Data.action -or $Data.emulator -cne 'pcsx2') { return $false }
    if (@('720P', '1080P', '1440P', '4K') -cnotcontains $Data.resolution) { return $false }
    foreach ($name in 'engineRoot', 'gamesRoot', 'progressPath') {
        if (-not (Test-DrivePath $Data.$name)) { return $false }
    }
    if ($Data.action -ceq 'reset') { return Test-ResetFolders $Data }
    if (-not (Test-DrivePath $Data.packageDirectory)) { return $false }
    if ($null -ne $Data.currentDirectory -and -not (Test-DrivePath $Data.currentDirectory)) { return $false }
    return [IO.Directory]::Exists($Data.packageDirectory) -and (Test-SeparateFolders $Data)
}

# UTF-8 without a BOM, swapped in whole so a reader never sees half a file.
function Write-JsonFile([string]$Path, $Data) {
    $temp = "$Path.tmp"
    $json = ConvertTo-Json -InputObject $Data -Compress
    [IO.File]::WriteAllText($temp, $json, (New-Object Text.UTF8Encoding $false))
    # A reader that has the file open makes the swap fail for a moment.
    for ($attempt = 1; ; $attempt++) {
        try {
            if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
            else { [IO.File]::Move($temp, $Path) }
            return
        }
        catch {
            if ($attempt -ge 5) {
                [IO.File]::Delete($temp)
                throw
            }
            Start-Sleep -Milliseconds 100
        }
    }
}

# Steps: backup, settings, saves, done. Progress is only for display, so it never fails the action.
function Write-EngineProgress([string]$Path, [string]$Step, [int]$Percent) {
    try { Write-JsonFile $Path ([ordered]@{ step = $Step; percent = $Percent }) }
    catch { [Console]::Error.WriteLine("Progress not written: $($_.Exception.Message)") }
}

# Error codes: BadRequest, Elevated, BackupFailed, SettingsFailed, SavesFailed.
function New-EngineResult {
    param([bool]$Ok = $false, $Executable = $null, $Backup = $null, $Incoming = $null, $ErrorCode = $null)
    return [ordered]@{ ok = $Ok; executable = $Executable; backup = $Backup; incoming = $Incoming; error = $ErrorCode }
}

function Invoke-Setup($Data) {
    return Invoke-Pcsx2Setup $Data
}

function Invoke-Reset($Data) {
    return Invoke-Pcsx2Reset $Data
}

# Returns the exit code. Nothing else may be written to the output stream.
function Invoke-Main([string]$Path) {
    $ErrorActionPreference = 'Stop'
    try {
        $data = Read-Request $Path
        if ($null -eq $data -or -not (Test-DrivePath $data.resultPath)) { return 1 }

        if (Test-Elevated) { $result = New-EngineResult -ErrorCode 'Elevated' }
        elseif (-not (Test-Request $data)) { $result = New-EngineResult -ErrorCode 'BadRequest' }
        else {
            try {
                if ($data.action -ceq 'reset') { $result = Invoke-Reset $data }
                else { $result = Invoke-Setup $data }
            }
            catch {
                [Console]::Error.WriteLine($_.Exception.Message)
                $result = New-EngineResult -ErrorCode 'SettingsFailed'
            }
        }

        Write-JsonFile $data.resultPath $result
        if ($result.ok) { return 0 }
        return 1
    }
    catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        return 1
    }
}

if ($MyInvocation.InvocationName -ne '.') { exit (Invoke-Main $Request) }
