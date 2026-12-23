# Backup, saved games and ini edits. The only file of the engine that moves or deletes user data.
# Added for Prototype on 2026-12-24; not part of EmuDeck. License: GPL-3.0 (see LICENSE).
#
# Rules for saved games: a copy is checked before its source is deleted, nothing is overwritten,
# and a link is removed without touching what it points to.
# Every function that changes files sets $ErrorActionPreference, because without it a failed
# .NET call would let the next line run.

# --- Paths -------------------------------------------------------------------

function Get-FullPath([string]$Path) {
    return [IO.Path]::GetFullPath($Path).TrimEnd('\')
}

# True when the path is the folder itself or something in it. Compares text, never a pattern.
function Test-PathInside([string]$Path, [string]$Folder) {
    return ((Get-FullPath $Path) + '\').StartsWith((Get-FullPath $Folder) + '\', [StringComparison]::OrdinalIgnoreCase)
}

# The path itself, or the path with -2, -3... when it is taken.
function Get-FreePath([string]$Path) {
    $free = $Path
    for ($number = 2; [IO.Directory]::Exists($free) -or [IO.File]::Exists($free); $number++) { $free = "$Path-$number" }
    return $free
}

# --- Links -------------------------------------------------------------------

# Only junctions and symbolic links. A OneDrive folder is a reparse point too, but it is a real folder.
function Test-FolderLink([string]$Path) {
    if (-not [IO.Directory]::Exists($Path)) { return $false }
    return @('Junction', 'SymbolicLink') -contains ([IO.DirectoryInfo]$Path).LinkType
}

function Get-LinkTarget([string]$Path) {
    return ([string]@(([IO.DirectoryInfo]$Path).Target)[0]).TrimEnd('\')
}

function Test-LinkTo([string]$Path, [string]$Target) {
    return (Test-FolderLink $Path) -and (Get-LinkTarget $Path) -eq (Get-FullPath $Target)
}

function New-Junction([string]$Path, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    # Windows PowerShell 5.1 reads -Value as a wildcard pattern, so "[1]" in a folder name must be escaped.
    $null = New-Item -ItemType Junction -Path $Path -Value ([WildcardPattern]::Escape($Target))
    if (-not (Test-LinkTo $Path $Target)) { throw "The link $Path does not point to $Target" }
}

# Makes and removes a link next to the real one, so a drive without junctions fails before a save is touched.
function Assert-Junction([string]$LinkPath, [string]$SaveFolder) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory($SaveFolder)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($LinkPath))
    $trial = Get-FreePath "$LinkPath.trial"
    try { New-Junction $trial $SaveFolder }
    finally { if (Test-FolderLink $trial) { [IO.Directory]::Delete($trial, $false) } }
}

# --- Files -------------------------------------------------------------------

# FileShare.Read makes this fail while another program is writing to the file.
function Get-Sha256([string]$Path) {
    $ErrorActionPreference = 'Stop'
    $hasher = New-Object Security.Cryptography.SHA256CryptoServiceProvider
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'Read')
    try { return [BitConverter]::ToString($hasher.ComputeHash($stream)) }
    finally { $stream.Dispose(); $hasher.Dispose() }
}

# Compares two copies. Throws when both paths lead to one file on disk, for example through a link in a
# parent folder: that is a single copy, and the second open below then hits the lock of the first.
function Test-SameFile([string]$First, [string]$Second) {
    $ErrorActionPreference = 'Stop'
    if (([IO.FileInfo]$First).Length -ne ([IO.FileInfo]$Second).Length) { return $false }
    $lock = [IO.File]::Open($Second, 'Open', 'Read', 'None')
    try { [IO.File]::Open($First, 'Open', 'Read', 'Read').Dispose() }
    finally { $lock.Dispose() }
    return (Get-Sha256 $First) -ceq (Get-Sha256 $Second)
}

# Copies one file. The target name appears only when the copy is complete, and is never overwritten.
function Copy-VerifiedFile([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
    $temp = "$Target." + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
    try {
        [IO.File]::Copy($Source, $temp, $false)
        [IO.File]::SetAttributes($temp, 'Normal')
        $stream = [IO.File]::Open($temp, 'Open', 'ReadWrite', 'None')
        try { $stream.Flush($true) } finally { $stream.Dispose() }
        if ((Get-Sha256 $Source) -cne (Get-Sha256 $temp)) { throw "The copy of $Source is not identical" }

        $kept = [IO.File]::GetAttributes($Source) -band [IO.FileAttributes]'ReadOnly, Hidden, System, Archive'
        if ([int]$kept -ne 0) { [IO.File]::SetAttributes($temp, $kept) }
        [IO.File]::Move($temp, $Target)
    }
    finally {
        if ([IO.File]::Exists($temp)) {
            [IO.File]::SetAttributes($temp, 'Normal')
            [IO.File]::Delete($temp)
        }
    }
}

# Deletes the source of a copy, after comparing the two once more.
function Remove-CopiedFile([string]$Source, [string]$Copy) {
    $ErrorActionPreference = 'Stop'
    if (-not (Test-SameFile $Source $Copy)) { throw "$Source changed after it was copied" }
    [IO.File]::SetAttributes($Source, 'Normal')
    [IO.File]::Delete($Source)
}

# Everything below a file or folder, as paths to add to the given one: '' is the item itself.
# A link inside stops it: following one could leave the folder, and skipping one could lose a save.
function Get-FileTree([string]$Path) {
    $ErrorActionPreference = 'Stop'
    $comparer = [StringComparer]::OrdinalIgnoreCase
    $files = New-Object 'Collections.Generic.HashSet[string]' $comparer
    $folders = New-Object 'Collections.Generic.HashSet[string]' $comparer
    if ([IO.File]::Exists($Path)) { [void]$files.Add('') }
    else {
        $waiting = New-Object 'Collections.Generic.Queue[string]'
        $waiting.Enqueue('')
        while ($waiting.Count -gt 0) {
            $folder = $waiting.Dequeue()
            [void]$folders.Add($folder)
            foreach ($item in ([IO.DirectoryInfo]"$Path$folder").GetFileSystemInfos()) {
                $relative = "$folder\$($item.Name)"
                if ($item -is [IO.FileInfo]) { [void]$files.Add($relative) }
                elseif (Test-FolderLink $item.FullName) { throw "There is a link inside the folder: $($item.FullName)" }
                else { $waiting.Enqueue($relative) }
            }
        }
    }
    return [pscustomobject]@{ Files = $files; Folders = $folders }
}

# --- Settings ----------------------------------------------------------------

# Copies inis into a new folder below the backup root and returns that folder, or $null without any settings.
function Backup-Settings([string]$CurrentDirectory, [string]$BackupRoot) {
    $ErrorActionPreference = 'Stop'
    $source = "$CurrentDirectory\inis"
    if (-not $CurrentDirectory -or -not [IO.Directory]::Exists($source)) { return $null }
    $tree = Get-FileTree $source
    if ($tree.Files.Count -eq 0) { return $null }

    $folder = Get-FreePath ("$BackupRoot\pcsx2-" + (Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    # Gets its real name last, so a folder with that name is always a complete backup.
    foreach ($file in $tree.Files) { Copy-VerifiedFile "$source$file" "$folder.partial\inis$file" }
    [IO.Directory]::Move("$folder.partial", $folder)
    return $folder
}

# Copies settings into the new install. Unlike a save, a file there is replaced and made writable.
function Copy-SettingsFolder([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    foreach ($file in (Get-FileTree $Source).Files) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$Target$file"))
        if ([IO.File]::Exists("$Target$file")) { [IO.File]::SetAttributes("$Target$file", 'Normal') }
        [IO.File]::Copy("$Source$file", "$Target$file", $true)
        [IO.File]::SetAttributes("$Target$file", 'Normal')
    }
}

# --- Saved games -------------------------------------------------------------

# True when adding the source to the target only adds files. False when a file differs, when a file meets
# a folder, or when each side has files of its own: mixing two folder memory cards would damage both.
function Test-Mergeable([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    if (-not [IO.File]::Exists($Target) -and -not [IO.Directory]::Exists($Target)) { return $true }
    $from = Get-FileTree $Source
    $to = Get-FileTree $Target
    if ($from.Files.Overlaps($to.Folders) -or $to.Files.Overlaps($from.Folders)) { return $false }
    if (-not $from.Files.IsSubsetOf($to.Files) -and -not $to.Files.IsSubsetOf($from.Files)) { return $false }
    foreach ($file in $from.Files) {
        if ($to.Files.Contains($file) -and -not (Test-SameFile "$Source$file" "$Target$file")) { return $false }
    }
    return $true
}

# True when the target already holds every file of the source, byte for byte.
function Test-Holds([string]$Target, [string]$Source) {
    if (-not [IO.File]::Exists($Target) -and -not [IO.Directory]::Exists($Target)) { return $false }
    return (Get-FileTree $Source).Files.IsSubsetOf((Get-FileTree $Target).Files) -and (Test-Mergeable $Source $Target)
}

# Copies saves into the save folder and leaves the source as it is. Each card (a file or a folder directly in
# the source) goes in as a whole. One that conflicts goes to incoming-<time> in the save folder instead.
# Returns one object per file: the source and the identical copy.
function Copy-SaveFolder([string]$Source, [string]$SaveFolder) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory($SaveFolder)
    $incoming = $null
    foreach ($item in [IO.Directory]::GetFileSystemEntries($Source)) {
        $name = [IO.Path]::GetFileName($item)
        if (Test-FolderLink $item) { throw "There is a link inside the folder: $item" }
        $target = "$SaveFolder\$name"
        if (-not (Test-Mergeable $item $target)) {
            # An earlier run may have stored the same conflict already.
            $target = [IO.Directory]::GetDirectories($SaveFolder, 'incoming-*') | ForEach-Object { "$_\$name" } |
                Where-Object { Test-Holds $_ $item } | Select-Object -First 1
            if (-not $target) {
                if (-not $incoming) {
                    $incoming = Get-FreePath ("$SaveFolder\incoming-" + (Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
                }
                $target = "$incoming\$name"
            }
        }
        $tree = Get-FileTree $item
        foreach ($folder in $tree.Folders) { [void][IO.Directory]::CreateDirectory("$target$folder") }
        foreach ($file in $tree.Files) {
            if (-not [IO.File]::Exists("$target$file")) { Copy-VerifiedFile "$item$file" "$target$file" }
            [pscustomobject]@{ Source = "$item$file"; Copy = "$target$file" }
        }
    }
}

# Makes LinkPath a junction to the save folder. Files in a real folder at LinkPath are moved in first.
function Join-SaveFolder([string]$LinkPath, [string]$SaveFolder) {
    $ErrorActionPreference = 'Stop'
    $link = Get-FullPath $LinkPath
    $save = Get-FullPath $SaveFolder
    if ((Test-PathInside $save $link) -or (Test-PathInside $link $save)) { throw "$link and $save are not separate folders" }
    [void][IO.Directory]::CreateDirectory($save)
    if (Test-LinkTo $link $save) { return }

    Assert-Junction $link $save
    if (Test-FolderLink $link) { [IO.Directory]::Delete($link, $false) }
    elseif ([IO.Directory]::Exists($link)) {
        # Sources are deleted only after everything was copied.
        $copies = @(Copy-SaveFolder $link $save)
        foreach ($pair in $copies) { Remove-CopiedFile $pair.Source $pair.Copy }
        # Longest path first is deepest first. Not recursive: a file that appeared meanwhile makes it fail.
        foreach ($folder in @((Get-FileTree $link).Folders | Sort-Object Length -Descending)) {
            [IO.File]::SetAttributes("$link$folder", 'Directory')
            [IO.Directory]::Delete("$link$folder", $false)
        }
    }
    New-Junction $link $save
}

# --- Ini files ---------------------------------------------------------------
# A key can occur more than once in a section, and PCSX2 uses the first when it wants one value.
# Names ignore case, as in PCSX2. Lines that are not changed keep their exact text and line ending.

function Read-IniLines([string]$File) {
    $ErrorActionPreference = 'Stop'
    $lines = New-Object 'Collections.Generic.List[string]'
    foreach ($match in [regex]::Matches([IO.File]::ReadAllText($File, [Text.Encoding]::UTF8), '[^\n]*\n|[^\n]+')) { $lines.Add($match.Value) }
    return , $lines
}

function Write-IniLines([string]$File, $Lines) {
    $ErrorActionPreference = 'Stop'
    [IO.File]::WriteAllText($File, ($Lines -join ''), (New-Object Text.UTF8Encoding $false))
}

# One object per line that is not blank. Key is $null for a section header, a comment or unknown text.
function ConvertFrom-IniLines($Lines) {
    $section = ''
    for ($index = 0; $index -lt $Lines.Count; $index++) {
        $text = $Lines[$index].Trim()
        if ($text -eq '') { continue }
        $key = $null
        $value = $null
        if ($text -match '^\[(.*?)\]') { $section = $Matches[1].Trim() }
        elseif ($text -match '^([^;#=][^=]*)=(.*)\z') {
            $key = $Matches[1].Trim()
            $value = $Matches[2].Trim()
        }
        [pscustomobject]@{ Index = $index; Section = $section; Key = $key; Value = $value }
    }
}

function Get-LineEnding([string]$Line) {
    if ($Line.EndsWith("`r`n")) { return "`r`n" }
    if ($Line.EndsWith("`n")) { return "`n" }
    return ''
}

# All values of a key, in file order.
function Get-IniValues([string]$File, [string]$Section, [string]$Key) {
    ConvertFrom-IniLines (Read-IniLines $File) | Where-Object { $_.Section -eq $Section -and $_.Key -eq $Key } | ForEach-Object { $_.Value }
}

# Adds a line after the last one with this key, else at the end of the section, else in a new section.
function Add-IniValue([string]$File, [string]$Section, [string]$Key, [string]$Value) {
    $lines = Read-IniLines $File
    $newLine = "`r`n"
    if ($lines.Count -gt 0 -and $lines[0].EndsWith("`n")) { $newLine = Get-LineEnding $lines[0] }
    if ($lines.Count -gt 0 -and -not $lines[$lines.Count - 1].EndsWith("`n")) { $lines[$lines.Count - 1] += $newLine }

    $inSection = @(ConvertFrom-IniLines $lines | Where-Object { $_.Section -eq $Section })
    $sameKey = @($inSection | Where-Object { $_.Key -eq $Key })
    if ($sameKey.Count -gt 0) { $lines.Insert($sameKey[-1].Index + 1, "$Key = $Value$newLine") }
    elseif ($inSection.Count -gt 0) { $lines.Insert($inSection[-1].Index + 1, "$Key = $Value$newLine") }
    else {
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { $lines.Add($newLine) }
        $lines.Add("[$Section]$newLine")
        $lines.Add("$Key = $Value$newLine")
    }
    Write-IniLines $File $lines
}

# Sets the first line with this key and leaves later ones alone. Adds what is missing.
function Set-IniValue([string]$File, [string]$Section, [string]$Key, [string]$Value) {
    $lines = Read-IniLines $File
    $found = @(ConvertFrom-IniLines $lines | Where-Object { $_.Section -eq $Section -and $_.Key -eq $Key })
    if ($found.Count -eq 0) { Add-IniValue $File $Section $Key $Value; return }
    if ($found[0].Value -ceq $Value) { return }
    $lines[$found[0].Index] = "$Key = $Value" + (Get-LineEnding $lines[$found[0].Index])
    Write-IniLines $File $lines
}

# Removes every line with this key, or only those with exactly the given value.
function Remove-IniValue([string]$File, [string]$Section, [string]$Key, [string]$Value) {
    $lines = Read-IniLines $File
    $found = @(ConvertFrom-IniLines $lines | Where-Object { $_.Section -eq $Section -and $_.Key -eq $Key })
    if ($PSBoundParameters.ContainsKey('Value')) { $found = @($found | Where-Object { $_.Value -eq $Value }) }
    if ($found.Count -eq 0) { return }
    for ($number = $found.Count - 1; $number -ge 0; $number--) { $lines.RemoveAt($found[$number].Index) }
    Write-IniLines $File $lines
}
