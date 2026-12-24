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

function Test-Taken([string]$Path) {
    return [IO.Directory]::Exists($Path) -or [IO.File]::Exists($Path)
}

# The path itself, or the path with -2, -3... when it is taken.
function Get-FreePath([string]$Path) {
    $free = $Path
    for ($number = 2; Test-Taken $free; $number++) { $free = "$Path-$number" }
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

# The first link on the way from the root to the path below it, as a path below the root, or $null.
function Find-Link([string]$Root, [string]$Relative) {
    $path = ''
    foreach ($part in $Relative.Trim('\').Split('\')) {
        $path += "\$part"
        if (Test-FolderLink "$Root$path") { return $path }
    }
    return $null
}

# A file that is a symbolic link. A OneDrive placeholder is a reparse point too, but not a link.
function Test-FileLink([string]$Path) {
    if (-not [IO.File]::Exists($Path) -or -not ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    return ([IO.FileInfo]$Path).LinkType -eq 'SymbolicLink'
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

# Copies one file and checks it. A killed copy leaves half a file, so the target must be under a temporary
# name that Move-Complete changes afterwards.
function Copy-VerifiedFile([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
    [IO.File]::Copy($Source, $Target, $false)
    [IO.File]::SetAttributes($Target, 'Normal')
    $stream = [IO.File]::Open($Target, 'Open', 'ReadWrite', 'None')
    try { $stream.Flush($true) } finally { $stream.Dispose() }
    if ((Get-Sha256 $Source) -cne (Get-Sha256 $Target)) { throw "The copy of $Source is not identical" }

    $kept = [IO.File]::GetAttributes($Source) -band [IO.FileAttributes]'ReadOnly, Hidden, System, Archive'
    if ([int]$kept -ne 0) { [IO.File]::SetAttributes($Target, $kept) }
}

# Gives a finished file or folder its real name in one step. Never overwrites.
function Move-Complete([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    for ($attempt = 1; ; $attempt++) {
        if (Test-Taken $Target) { throw "$Target exists already" }
        try {
            if ([IO.File]::Exists($Source)) { [IO.File]::Move($Source, $Target) }
            else { [IO.Directory]::Move($Source, $Target) }
            return
        }
        catch {
            # A virus scanner that still reads the new files blocks the rename for a moment.
            if ($attempt -ge 10) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

# Deletes a file or folder that the engine or the PCSX2 package made. Not for user data.
# A link, or one anywhere in it, stops this before anything is deleted.
function Remove-OwnItem([string]$Path) {
    $ErrorActionPreference = 'Stop'
    if (Test-FolderLink $Path) { throw "$Path is a link" }
    $tree = Get-FileTree $Path
    foreach ($file in $tree.Files) {
        [IO.File]::SetAttributes("$Path$file", 'Normal')
        [IO.File]::Delete("$Path$file")
    }
    foreach ($folder in @($tree.Folders | Sort-Object Length -Descending)) {
        [IO.File]::SetAttributes("$Path$folder", 'Directory')
        [IO.Directory]::Delete("$Path$folder", $false)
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
function Get-FileTree([string]$Path, [switch]$SkipLinks) {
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
                elseif (Test-FolderLink $item.FullName) {
                    if (-not $SkipLinks) { throw "There is a link inside the folder: $($item.FullName)" }
                }
                else { $waiting.Enqueue($relative) }
            }
        }
    }
    return [pscustomobject]@{ Files = $files; Folders = $folders }
}

# --- Settings ----------------------------------------------------------------

# The name of a PCSX2.ini that a reset is still building. A killed run leaves one behind, maybe half-built,
# so it is never used, backed up or taken to a new install.
$script:unfinishedIni = 'PCSX2.ini.retro-engine-new'

function Test-UnfinishedIni([string]$Path) {
    return [IO.Path]::GetFileName($Path) -eq $script:unfinishedIni
}

# Copies the settings folders into a new folder below the backup root and returns that folder, or $null
# when there are none. Folders are paths below the current install. Except for inis itself, a linked folder
# is left out: setup never changes what it points to.
function Backup-Settings([string]$CurrentDirectory, [string]$BackupRoot, [string[]]$Folders = @('\inis', '\gamesettings', '\inputprofiles')) {
    $ErrorActionPreference = 'Stop'
    if (-not $CurrentDirectory) { return $null }
    $files = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($folder in $Folders) {
        if (-not [IO.Directory]::Exists("$CurrentDirectory$folder")) { continue }
        if ($folder -ne '\inis' -and (Find-Link $CurrentDirectory $folder)) { continue }
        foreach ($file in (Get-FileTree "$CurrentDirectory$folder" -SkipLinks).Files) {
            if (-not (Test-UnfinishedIni $file)) { [void]$files.Add("$folder$file") }
        }
    }
    if ($files.Count -eq 0) { return $null }

    $backup = Get-FreePath ("$BackupRoot\pcsx2-" + (Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    # Gets its real name last, so a folder with that name is always a complete backup.
    $partial = Get-FreePath "$backup.partial"
    foreach ($file in $files) { Copy-VerifiedFile "$CurrentDirectory$file" "$partial$file" }
    Move-Complete $partial $backup
    return $backup
}

# Copies settings into the new install. Unlike a save, a file there is replaced and made writable.
function Copy-SettingsFolder([string]$Source, [string]$Target) {
    $ErrorActionPreference = 'Stop'
    # Never write through a link: it could lead to the user's own files.
    if (Test-FolderLink $Target) { [IO.Directory]::Delete($Target, $false) }
    foreach ($file in (Get-FileTree $Source).Files) {
        if (Test-UnfinishedIni $file) { continue }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$Target$file"))
        if ([IO.File]::Exists("$Target$file")) { [IO.File]::SetAttributes("$Target$file", 'Normal') }
        [IO.File]::Copy("$Source$file", "$Target$file", $true)
        [IO.File]::SetAttributes("$Target$file", 'Normal')
    }
}

# --- Other user data ---------------------------------------------------------

# Everything in the given folders below the root: folders before their content, and links as links.
# When a link leads to another folder below the root, that folder is listed too, because it moves along.
function Get-UserItems([string]$Root, [string[]]$Folders) {
    $ErrorActionPreference = 'Stop'
    $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $waiting = New-Object 'Collections.Generic.Queue[string]'
    foreach ($folder in $Folders) { $waiting.Enqueue($folder) }
    while ($waiting.Count -gt 0) {
        $folder = $waiting.Dequeue()
        $link = Find-Link $Root $folder
        if ($link) { $folder = $link }
        if (-not $seen.Add($folder) -or -not [IO.Directory]::Exists("$Root$folder")) { continue }
        if ($link) {
            $target = Get-LinkTarget "$Root$link"
            if (-not [IO.Path]::IsPathRooted($target)) { $target = [IO.Path]::GetDirectoryName("$Root$link") + "\$target" }
            $target = Get-FullPath $target
            [pscustomobject]@{ Kind = 'Link'; Path = $link; Target = $target; Length = 0 }
            if ((Test-PathInside $target $Root) -and $target.Length -gt $Root.Length) { $waiting.Enqueue($target.Substring($Root.Length)) }
            continue
        }
        [pscustomobject]@{ Kind = 'Folder'; Path = $folder; Target = $null; Length = 0 }
        foreach ($item in ([IO.DirectoryInfo]"$Root$folder").GetFileSystemInfos()) {
            if (Test-UnfinishedIni $item.Name) { continue }
            if ($item -is [IO.FileInfo]) { [pscustomobject]@{ Kind = 'File'; Path = "$folder\$($item.Name)"; Target = $null; Length = $item.Length } }
            else { $waiting.Enqueue("$folder\$($item.Name)") }
        }
    }
}

# Copies folders of the current install into the new one, over packaged files of the same name. These can be
# many gigabytes, so only the length is compared. Progress goes from one percentage to the other by size.
function Copy-UserFolders([string]$Current, [string]$Package, [string[]]$Folders, [string]$ProgressPath, [int]$From, [int]$To) {
    $ErrorActionPreference = 'Stop'
    $items = @(Get-UserItems $Current $Folders)
    # One extra per file, so that many small or empty files count as well.
    $total = [long]0
    foreach ($item in $items) { if ($item.Kind -eq 'File') { $total += $item.Length + 1 } }
    $done = [long]0
    $shown = $From
    foreach ($item in $items) {
        $target = "$Package$($item.Path)"
        if ($item.Kind -eq 'File') {
            if ([IO.Directory]::Exists($target)) { Remove-OwnItem $target }
            if ([IO.File]::Exists($target)) { [IO.File]::SetAttributes($target, 'Normal') }
            $source = "$Current$($item.Path)"
            [IO.File]::Copy($source, $target, $true)
            [IO.File]::SetAttributes($target, 'Normal')
            $length = $item.Length
            # The length of a file link is that of the link, not of the file it stands for.
            if ([IO.File]::GetAttributes($source) -band [IO.FileAttributes]::ReparsePoint) {
                $stream = [IO.File]::OpenRead($source)
                try { $length = $stream.Length } finally { $stream.Dispose() }
            }
            if (([IO.FileInfo]$target).Length -ne $length) { throw "The copy of $source is not complete" }
            $done += $item.Length + 1
            $percent = $From + [int][Math]::Floor(($To - $From) * ($done / $total))
            if ($percent -gt $shown) {
                $shown = $percent
                Write-EngineProgress $ProgressPath 'settings' $percent
            }
            continue
        }
        # A link here was made by an earlier run that did not finish. Only the link goes.
        $old = Find-Link $Package $item.Path
        if ($old) { [IO.Directory]::Delete("$Package$old", $false) }
        if ([IO.File]::Exists($target) -or ($item.Kind -eq 'Link' -and [IO.Directory]::Exists($target))) { Remove-OwnItem $target }
        if ($item.Kind -eq 'Folder') { [void][IO.Directory]::CreateDirectory($target) }
        else {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            New-Junction $target $item.Target
        }
    }
}

# --- Saved games -------------------------------------------------------------
# A card is a file or a folder directly in a save folder. It is always handled as a whole, because
# mixing the files of two folder memory cards would damage both.

# True when the target holds every file and folder of the source, byte for byte.
function Test-Holds([string]$Target, [string]$Source) {
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Taken $Target)) { return $false }
    $from = Get-FileTree $Source
    $to = Get-FileTree $Target
    if (-not $from.Files.IsSubsetOf($to.Files) -or -not $from.Folders.IsSubsetOf($to.Folders)) { return $false }
    foreach ($file in $from.Files) {
        if (-not (Test-SameFile "$Source$file" "$Target$file")) { return $false }
    }
    return $true
}

# The temporary name of a card that is being copied. A killed run leaves one behind.
function Test-Leftover([string]$Name) {
    return $Name -cmatch '^\.retro-engine-copy-[0-9a-f]{8}\z'
}

# The source of a leftover is still complete, because it is deleted only after the copy has its real name.
function Remove-Leftovers([string]$Folder) {
    foreach ($item in [IO.Directory]::GetFileSystemEntries($Folder)) {
        if (-not (Test-Leftover ([IO.Path]::GetFileName($item)))) { continue }
        try { Remove-OwnItem $item }
        catch { [Console]::Error.WriteLine("Leftover not removed: $($_.Exception.Message)") }
    }
}

# Copies one card. It gets its real name only when all of it is there and checked.
function Copy-Card([string]$Source, [string]$Target, [string]$SaveFolder) {
    $ErrorActionPreference = 'Stop'
    $temp = "$SaveFolder\.retro-engine-copy-" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    try {
        $tree = Get-FileTree $Source
        foreach ($folder in $tree.Folders) { [void][IO.Directory]::CreateDirectory("$temp$folder") }
        foreach ($file in $tree.Files) { Copy-VerifiedFile "$Source$file" "$temp$file" }
        $copy = Get-FileTree $temp
        if (-not $tree.Files.SetEquals($copy.Files) -or -not $tree.Folders.SetEquals($copy.Folders)) { throw "The copy of $Source is not complete" }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
        Move-Complete $temp $Target
    }
    finally { if (Test-Taken $temp) { Remove-Leftovers $SaveFolder } }
}

# Copies saves into the save folder and leaves the source as it is. A card whose name is taken by a different
# one goes to incoming-<time> in the save folder instead.
# Returns Files, the source and the identical copy of each file, and Incoming, the folder with conflicts or $null.
function Copy-SaveFolder([string]$Source, [string]$SaveFolder) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory($SaveFolder)
    Remove-Leftovers $SaveFolder
    $new = $null
    $known = $null
    $files = @(foreach ($item in [IO.Directory]::GetFileSystemEntries($Source)) {
            $name = [IO.Path]::GetFileName($item)
            if (Test-Leftover $name) { continue }
            if (Test-FolderLink $item) { throw "There is a link inside the folder: $item" }
            $target = "$SaveFolder\$name"
            if (-not (Test-Taken $target)) { Copy-Card $item $target $SaveFolder }
            elseif (-not (Test-Holds $target $item)) {
                # An earlier run may have stored the same conflict already.
                $folder = [IO.Directory]::GetDirectories($SaveFolder, 'incoming-*') |
                    Where-Object { Test-Holds "$_\$name" $item } | Select-Object -First 1
                if ($folder) { if ($folder -ne $new) { $known = $folder } }
                else {
                    if (-not $new) {
                        $new = Get-FreePath ("$SaveFolder\incoming-" + (Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
                    }
                    $folder = $new
                    Copy-Card $item "$folder\$name" $SaveFolder
                }
                $target = "$folder\$name"
            }
            foreach ($file in (Get-FileTree $item).Files) { [pscustomobject]@{ Source = "$item$file"; Copy = "$target$file" } }
        })
    $incoming = $new
    if (-not $incoming) { $incoming = $known }
    return [pscustomobject]@{ Files = $files; Incoming = $incoming }
}

# Makes LinkPath a junction to the save folder. Files in a real folder at LinkPath are moved in first.
# Returns the folder with conflicting saves, or nothing.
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
        Remove-Leftovers $link
        # Sources are deleted only after everything was copied.
        $copied = Copy-SaveFolder $link $save
        foreach ($pair in $copied.Files) { Remove-CopiedFile $pair.Source $pair.Copy }
        $copied.Incoming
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

# Carries a section over from another ini. Keys that are in both get all the lines of the other file, keys that
# are only in this one stay. Lines with damaged text are left out.
function Copy-IniSection([string]$Source, [string]$File, [string]$Section, [string]$ExceptKey) {
    $entries = @(ConvertFrom-IniLines (Read-IniLines $Source) | Where-Object {
            $_.Section -eq $Section -and $_.Key -and $_.Key -ne $ExceptKey -and "$($_.Key)$($_.Value)" -notmatch '[\x00-\x1F\uFFFD]'
        })
    foreach ($group in @($entries | Group-Object Key)) {
        $values = @($group.Group | ForEach-Object { $_.Value })
        if ((@(Get-IniValues $File $Section $group.Name) -join "`n") -ceq ($values -join "`n")) { continue }
        Remove-IniValue $File $Section $group.Name
        foreach ($entry in $group.Group) { Add-IniValue $File $Section $entry.Key $entry.Value }
    }
}

# Throws when the file is read-only or stays in use, so that a replacement could not succeed. Changes nothing.
function Assert-Replaceable([string]$File) {
    $ErrorActionPreference = 'Stop'
    if (-not [IO.File]::Exists($File)) { return }
    for ($attempt = 1; ; $attempt++) {
        try { [IO.File]::Open($File, 'Open', 'ReadWrite', 'Read').Dispose(); return }
        catch [IO.IOException] {
            # A virus scanner can hold it for a moment. A read-only file is another error and fails at once.
            if ($attempt -ge 10) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

# .NET Framework has no rename that replaces a file: File.Replace takes the old one away first, and a kill at
# that moment loses it. Returns the Windows error code, 0 when it worked.
function Rename-OverFile([string]$New, [string]$File) {
    $ErrorActionPreference = 'Stop'
    if (-not ('RetroEngine.NativeFile' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace RetroEngine {
    public static class NativeFile {
        [DllImport("kernel32.dll", EntryPoint = "MoveFileExW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool MoveFileEx(string from, string to, uint flags);

        // 1 = MOVEFILE_REPLACE_EXISTING, 8 = MOVEFILE_WRITE_THROUGH. Without 2 it never becomes a copy.
        public static int Replace(string from, string to) {
            return MoveFileEx(from, to, 1 | 8) ? 0 : Marshal.GetLastWin32Error();
        }
    }
}
'@
    }
    return [RetroEngine.NativeFile]::Replace($New, $File)
}

# Puts a finished file in the place of another one, or in the empty place, with one rename. Both must be in the
# same folder. When it fails, both files are still there.
function Move-OverFile([string]$New, [string]$File) {
    $ErrorActionPreference = 'Stop'
    # On the disk first, so a power cut after the swap cannot leave an empty file.
    $stream = [IO.File]::Open($New, 'Open', 'ReadWrite', 'None')
    try { $stream.Flush($true) } finally { $stream.Dispose() }
    for ($attempt = 1; ; $attempt++) {
        $code = Rename-OverFile $New $File
        if ($code -eq 0) { return }
        # 5, 32 and 33: Windows gives any of them for a file that is in use.
        if ($attempt -ge 10 -or @(5, 32, 33) -notcontains $code) {
            throw "$File was not replaced: $((New-Object ComponentModel.Win32Exception $code).Message)"
        }
        Start-Sleep -Milliseconds 200
    }
}
