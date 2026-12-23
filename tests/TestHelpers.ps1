# Shared by the test files. Everything is made in one temporary folder, removed without following a junction.
$script:repository = Split-Path -Parent $PSScriptRoot
$script:testRoot = Join-Path ([IO.Path]::GetTempPath()) ('retro-engine-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
# Spaces, brackets, an ampersand, a quote and two non-ASCII letters (built with [char] so this file stays ASCII).
$script:oddName = "Zo" + [char]0x00EB + " [1] O'Neil & Co " + [char]0x0416

function Remove-TestFolder([string]$Path) {
    if (-not [IO.Directory]::Exists($Path)) { return }
    foreach ($item in ([IO.DirectoryInfo]$Path).GetFileSystemInfos()) {
        if ($item -is [IO.FileInfo]) { $item.Attributes = 'Normal'; $item.Delete() }
        elseif ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($item.FullName, $false) }
        else { Remove-TestFolder $item.FullName }
    }
    [IO.File]::SetAttributes($Path, 'Directory')
    [IO.Directory]::Delete($Path, $false)
}

function New-TestFolder([string]$Name = [Guid]::NewGuid().ToString('N').Substring(0, 8)) {
    $path = "$script:testRoot\$Name"
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function New-TestFile([string]$Path, [string]$Text) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

function New-TestJunction([string]$Path, [string]$Target) {
    [void][IO.Directory]::CreateDirectory($Target)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    $null = New-Item -ItemType Junction -Path $Path -Value ([WildcardPattern]::Escape($Target)) -ErrorAction Stop
}

function Get-Text([string]$Path) { return [IO.File]::ReadAllText($Path) }

# The target of a junction, or $null for anything else.
function Get-TestTarget([string]$Path) {
    $info = [IO.DirectoryInfo]$Path
    if ($info.LinkType -ne 'Junction') { return $null }
    return @($info.Target)[0]
}

# "relative path=text" for every file, sorted and joined. Follows no junction below the root.
function Get-Files([string]$Root, [string]$Relative = '') {
    if (-not [IO.Directory]::Exists("$Root$Relative")) { return '' }
    $found = @(foreach ($item in ([IO.DirectoryInfo]"$Root$Relative").GetFileSystemInfos()) {
            if ($item -is [IO.FileInfo]) { "$Relative\$($item.Name)=" + (Get-Text $item.FullName) }
            elseif (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { Get-Files $Root "$Relative\$($item.Name)" }
        })
    return (@($found | Where-Object { $_ } | Sort-Object) -join '|')
}

# All values of a key, in file order. Written apart from the engine's own ini code on purpose.
function Get-IniText([string]$File, [string]$Section, [string]$Key) {
    $current = ''
    $values = @(foreach ($line in [IO.File]::ReadAllLines($File)) {
            if ($line -match '^\[(.*)\]') { $current = $Matches[1] }
            elseif ($current -eq $Section -and $line -match '^([^=]+?)\s*=\s*(.*)$' -and $Matches[1] -eq $Key) { $Matches[2] }
        })
    return ($values -join '|')
}

function New-SetupRequest([string]$Dir) {
    New-TestFile "$Dir\Emulators\pcsx2.new\pcsx2-qt.exe" 'program'
    return [pscustomobject]@{
        version          = 1
        action           = 'setup'
        emulator         = 'pcsx2'
        packageDirectory = "$Dir\Emulators\pcsx2.new"
        currentDirectory = $null
        engineRoot       = $Dir
        gamesRoot        = 'Q:\Emulation'
        resolution       = '1080P'
        progressPath     = "$Dir\progress.json"
        resultPath       = "$Dir\result.json"
    }
}

# A request with a current install whose PCSX2.ini holds the given text.
function New-UpdateRequest([string]$Dir, [string]$Ini) {
    $request = New-SetupRequest $Dir
    $request.currentDirectory = "$Dir\Emulators\pcsx2"
    New-TestFile "$Dir\Emulators\pcsx2\pcsx2-qt.exe" 'old program'
    New-TestFile "$Dir\Emulators\pcsx2\inis\PCSX2.ini" $Ini
    return $request
}
