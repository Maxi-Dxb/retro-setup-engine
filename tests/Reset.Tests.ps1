# The reset action: PCSX2.ini back to the shipped settings, in place. Pester 3.4 syntax.
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')
. (Join-Path $script:repository 'prototype\Invoke-Engine.ps1')

function Assert-Ini([string]$File, [string]$Section, [string]$Key, [string]$Expected) {
    "[$Section] $Key = $(Get-IniText $File $Section $Key)" | Should Be "[$Section] $Key = $Expected"
}

# A request to reset an install that a first setup made. With Ini, that text replaces its PCSX2.ini.
function New-ResetRequest([string]$Dir, [string]$Ini) {
    $request = New-SetupRequest $Dir
    if (-not (Invoke-Setup $request).ok) { throw 'The first setup failed' }
    [IO.Directory]::Move($request.packageDirectory, "$Dir\Emulators\pcsx2")
    $request.action = 'reset'
    $request.packageDirectory = $null
    $request.currentDirectory = "$Dir\Emulators\pcsx2"
    if ($PSBoundParameters.ContainsKey('Ini')) { New-TestFile (Get-IniPath $request) $Ini }
    return $request
}

function Get-IniPath($Request) { return "$($Request.currentDirectory)\inis\PCSX2.ini" }

# Every file with its text, without PCSX2.ini, the backups and the progress file. Junctions are listed, not followed.
function Get-Untouched([string]$Dir) {
    $files = @((Get-Files $Dir) -split '\|(?=\\)' | Where-Object { $_ -notmatch '^\\(Backups\\|progress\.json=|Emulators\\pcsx2\\inis\\PCSX2\.ini=)' })
    $links = @('memcards', 'sstates' | ForEach-Object { "$_ -> $(Get-TestTarget "$Dir\Emulators\pcsx2\$_")" })
    return ($files + $links) -join '|'
}

function Get-Backups([string]$Dir) {
    if (-not [IO.Directory]::Exists("$Dir\Backups")) { return 0 }
    return [IO.Directory]::GetFileSystemEntries("$Dir\Backups").Count
}

# Runs a reset that must fail and leave the old settings and every other file as they are.
function Assert-NothingChanged([string]$Dir, $Request, [string]$ErrorCode) {
    $ini = Get-IniPath $Request
    $text = Get-Text $ini
    $before = Get-Untouched $Dir
    $result = Invoke-Reset $Request
    $result.ok | Should Be $false
    $result.executable | Should Be $null
    $result.incoming | Should Be $null
    $result.error | Should Be $ErrorCode
    Get-Text $ini | Should Be $text
    Get-Untouched $Dir | Should Be $before
    return $result
}

Describe 'Reset of PCSX2 settings' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'gives the settings of a first setup, with a backup, and touches nothing else' {
        $dir = New-TestFolder $script:oddName
        $request = New-ResetRequest $dir
        $ini = Get-IniPath $request
        $fresh = Get-Text $ini
        $current = $request.currentDirectory
        Set-IniValue $ini 'EmuCore/GS' 'upscale_multiplier' '8'
        Set-IniValue $ini 'Pad1' 'Cross' 'Keyboard/K'
        Add-IniValue $ini 'Mine' 'extra' '1'
        $changed = Get-Text $ini
        New-TestFile "$dir\saves\pcsx2\saves\Mcd001.ps2" 'card'
        New-TestFile "$dir\saves\pcsx2\states\game.p2s" 'state'
        New-TestFile "$current\inis\extra.ini" 'extra'
        foreach ($name in 'gamesettings', 'inputprofiles', 'cheats', 'textures') { New-TestFile "$current\$name\file" "user $name" }
        $before = Get-Untouched $dir

        $output = @(Invoke-Reset $request)
        $output.Count | Should Be 1
        $result = $output[0]
        (@($result.Keys) -join ',') | Should Be 'ok,executable,backup,incoming,error'
        $result.ok | Should Be $true
        $result.executable | Should Be 'pcsx2-qt.exe'
        $result.incoming | Should Be $null
        $result.error | Should Be $null
        $result.backup.StartsWith("$dir\Backups\pcsx2-") | Should Be $true
        Get-Files $result.backup | Should Be "\gamesettings\file=user gamesettings|\inis\extra.ini=extra|\inis\PCSX2.ini=$changed|\inputprofiles\file=user inputprofiles"
        Get-Text $ini | Should Be $fresh
        Get-Untouched $dir | Should Be $before
    }

    It 'uses the resolution and the games folder of the request' {
        $request = New-ResetRequest (New-TestFolder)
        $request.resolution = '4K'
        $request.gamesRoot = 'R:\Games'
        (Invoke-Reset $request).ok | Should Be $true
        Assert-Ini (Get-IniPath $request) 'EmuCore/GS' 'upscale_multiplier' '6'
        Assert-Ini (Get-IniPath $request) 'GameList' 'RecursivePaths' 'R:\Games\roms\ps2|Q:\Emulation\roms\ps2'
    }

    It 'gives the same ini a second time, with its own backup' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir "[MemoryCards]`r`nSlot1_Filename = Mine.ps2`r`n[GameList]`r`nRecursivePaths = D:\a`r`nRecursivePaths = D:\b"
        $first = Invoke-Reset $request
        $text = Get-Text (Get-IniPath $request)
        $second = Invoke-Reset $request
        $second.ok | Should Be $true
        Get-Text (Get-IniPath $request) | Should Be $text
        $second.backup | Should Not Be $first.backup
        Get-Text "$($second.backup)\inis\PCSX2.ini" | Should Be $text
        Get-Backups $dir | Should Be 2
    }

    It 'reports the steps in order' {
        $script:steps = @()
        Mock Write-EngineProgress { $script:steps += "$Step $Percent" }
        $request = New-ResetRequest (New-TestFolder)
        $script:steps = @()
        (Invoke-Reset $request).ok | Should Be $true
        ($script:steps -join ',') | Should Be 'backup 10,settings 50,done 100'
    }
}

Describe 'What a reset carries over' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'keeps folders, cards, the chosen BIOS and game folders, and nothing else' {
        $dir = New-TestFolder
        $text = @(
            '[GameList]', 'RecursivePaths = D:\mine', 'RecursivePaths = q:/emulation/roms/ps2/', 'Paths = E:\single = one', 'RecursivePaths = E:\more',
            'SortColumn = 3',
            '[MemoryCards]', 'Slot1_Enable = false', 'slot1_filename=My card = 1.ps2', 'Extra = kept',
            '[Folders]', 'Bios = C:\old\bios', 'MemoryCards = D:\Cards [1]\$1', 'Textures = my\packs', 'Textures = second', 'GameSettings = own',
            '[Filenames]', 'BIOS = scph-70012.bin',
            '[EmuCore/GS]', 'upscale_multiplier = 8',
            '[Hotkeys]', 'ResetVM = Keyboard/R', '') -join "`r`n"
        $request = New-ResetRequest $dir $text
        (Invoke-Reset $request).ok | Should Be $true
        $ini = Get-IniPath $request
        Assert-Ini $ini 'Folders' 'Bios' "$dir\bios"
        Assert-Ini $ini 'Folders' 'MemoryCards' 'D:\Cards [1]\$1'
        Assert-Ini $ini 'Folders' 'Textures' 'my\packs|second'
        Assert-Ini $ini 'Folders' 'GameSettings' 'own'
        Assert-Ini $ini 'Folders' 'Savestates' 'sstates'
        Assert-Ini $ini 'MemoryCards' 'Slot1_Enable' 'false'
        Assert-Ini $ini 'MemoryCards' 'Slot1_Filename' 'My card = 1.ps2'
        Assert-Ini $ini 'MemoryCards' 'Slot2_Filename' 'Mcd002.ps2'
        Assert-Ini $ini 'MemoryCards' 'Extra' 'kept'
        Assert-Ini $ini 'Filenames' 'BIOS' 'scph-70012.bin'
        Assert-Ini $ini 'GameList' 'RecursivePaths' 'Q:\Emulation\roms\ps2|D:\mine|E:\more'
        Assert-Ini $ini 'GameList' 'Paths' 'E:\single = one'
        Assert-Ini $ini 'GameList' 'SortColumn' ''
        Assert-Ini $ini 'EmuCore/GS' 'upscale_multiplier' '3'
        Assert-Ini $ini 'Hotkeys' 'ResetVM' ''
        # Shipped order and line endings stay.
        $sections = { param($file) @([IO.File]::ReadAllLines($file) | Where-Object { $_ -match '^\[' }) -join '' }
        & $sections $ini | Should Be (& $sections "$script:repository\configs\PCSX2\inis\PCSX2.ini")
        Get-Text $ini | Should Not Match "[^`r]`n"
    }

    It 'reads a BOM and LF lines, and writes CRLF without a BOM' {
        $request = New-ResetRequest (New-TestFolder)
        $ini = Get-IniPath $request
        $name = $script:oddName
        [IO.File]::WriteAllText($ini, "[MemoryCards]`nSlot1_Filename = $name.ps2`n[GameList]`nRecursivePaths = D:\$name", (New-Object Text.UTF8Encoding $true))
        (Invoke-Reset $request).ok | Should Be $true
        [IO.File]::ReadAllBytes($ini)[0] | Should Be ([byte][char]'[')
        Assert-Ini $ini 'MemoryCards' 'Slot1_Filename' "$name.ps2"
        Assert-Ini $ini 'GameList' 'RecursivePaths' "Q:\Emulation\roms\ps2|D:\$name"
        Get-Text $ini | Should Not Match "[^`r]`n"
    }

    It 'adds a section that the shipped file does not have' {
        $shipped = $script:PCSX2QT_settings
        $request = New-ResetRequest (New-TestFolder) "[MemoryCards]`r`nSlot1_Filename = Mine.ps2`r`n[Filenames]`r`nBIOS = a.bin"
        try {
            $script:PCSX2QT_settings = New-TestFolder
            New-TestFile "$script:PCSX2QT_settings\PCSX2.ini" "[UI]`r`na = 1"
            (Invoke-Reset $request).ok | Should Be $true
        }
        finally { $script:PCSX2QT_settings = $shipped }
        Assert-Ini (Get-IniPath $request) 'MemoryCards' 'Slot1_Filename' 'Mine.ps2'
        Assert-Ini (Get-IniPath $request) 'Filenames' 'BIOS' 'a.bin'
        Assert-Ini (Get-IniPath $request) 'UI' 'a' '1'
    }
}

Describe 'Reset with a damaged or missing ini' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'starts fresh from a file that is not an ini, and backs it up' {
        $request = New-ResetRequest (New-TestFolder)
        $ini = Get-IniPath $request
        $fresh = Get-Text $ini
        $random = New-Object byte[] 5000
        (New-Object Random 7).NextBytes($random)
        foreach ($bytes in (New-Object byte[] 0), (New-Object byte[] 4096), $random) {
            [IO.File]::WriteAllBytes($ini, $bytes)
            $result = Invoke-Reset $request
            $result.ok | Should Be $true
            Get-Text $ini | Should Be $fresh
            [Convert]::ToBase64String([IO.File]::ReadAllBytes("$($result.backup)\inis\PCSX2.ini")) | Should Be ([Convert]::ToBase64String($bytes))
        }
    }

    It 'leaves out damaged lines and keeps the good ones' {
        $request = New-ResetRequest (New-TestFolder)
        $ini = Get-IniPath $request
        $text = "[Folders]`r`nGameSettings = a" + [char]0 + "b`r`nTextures = D:\packs`r`n[MemoryCards]`r`nSlot1_Filename = " + [char]0xE9 + ".ps2`r`nSlot2_Filename = Two.ps2"
        [IO.File]::WriteAllBytes($ini, [Text.Encoding]::GetEncoding(28591).GetBytes($text))
        $result = Invoke-Reset $request
        $result.ok | Should Be $true
        Assert-Ini $ini 'Folders' 'GameSettings' ''
        Assert-Ini $ini 'Folders' 'Textures' 'D:\packs'
        Assert-Ini $ini 'MemoryCards' 'Slot1_Filename' 'Mcd001.ps2'
        Assert-Ini $ini 'MemoryCards' 'Slot2_Filename' 'Two.ps2'
    }

    It 'still resets when the ini names an impossible settings folder' {
        $request = New-ResetRequest (New-TestFolder) "[Folders]`r`nGameSettings = .`r`nInputProfiles = a|b"
        New-TestFile "$($request.currentDirectory)\gamesettings\file" 'mine'
        $result = Invoke-Reset $request
        $result.ok | Should Be $true
        Get-Text "$($result.backup)\gamesettings\file" | Should Be 'mine'
    }

    It 'writes the ini when there is none' {
        $request = New-ResetRequest (New-TestFolder)
        $ini = Get-IniPath $request
        $fresh = Get-Text $ini
        [IO.File]::Delete($ini)
        New-TestFile "$($request.currentDirectory)\gamesettings\file" 'mine'
        $result = Invoke-Reset $request
        $result.ok | Should Be $true
        Get-Files $result.backup | Should Be '\gamesettings\file=mine'
        Get-Text $ini | Should Be $fresh

        [IO.File]::Delete($ini)
        [IO.File]::Delete("$($request.currentDirectory)\gamesettings\file")
        [IO.Directory]::Delete("$($request.currentDirectory)\inis")
        $result = Invoke-Reset $request
        $result.ok | Should Be $true
        $result.backup | Should Be $null
        Get-Text $ini | Should Be $fresh
    }
}

Describe 'Reset that fails' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'gives SettingsFailed for a read-only ini, before a backup is made' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        [IO.File]::SetAttributes((Get-IniPath $request), 'ReadOnly')
        $result = Assert-NothingChanged $dir $request 'SettingsFailed'
        $result.backup | Should Be $null
        [IO.File]::GetAttributes((Get-IniPath $request)).ToString() | Should Be 'ReadOnly'
        Get-Backups $dir | Should Be 0
    }

    It 'gives SettingsFailed for a locked ini' {
        foreach ($share in 'None', 'Read', 'ReadWrite') {
            $dir = New-TestFolder
            $request = New-ResetRequest $dir 'mine'
            $before = Get-Untouched $dir
            $lock = [IO.File]::Open((Get-IniPath $request), 'Open', 'ReadWrite', $share)
            try { $result = Invoke-Reset $request } finally { $lock.Dispose() }
            $result.error | Should Be 'SettingsFailed'
            Get-Text (Get-IniPath $request) | Should Be 'mine'
            Get-Untouched $dir | Should Be $before
        }
    }

    It 'gives BackupFailed when the backup cannot be made' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        New-TestFile "$dir\Backups" 'a file where the folder should be'
        (Assert-NothingChanged $dir $request 'BackupFailed').backup | Should Be $null
    }

    It 'gives BackupFailed when a settings file cannot be read' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        $file = "$($request.currentDirectory)\gamesettings\file"
        New-TestFile $file 'x'
        $lock = [IO.File]::Open($file, 'Open', 'Read', 'None')
        try { $result = Invoke-Reset $request } finally { $lock.Dispose() }
        $result.error | Should Be 'BackupFailed'
        Get-Text (Get-IniPath $request) | Should Be 'mine'
    }

    It 'replaces what a killed run left behind' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir
        $ini = Get-IniPath $request
        $fresh = Get-Text $ini
        New-TestFile "$ini.retro-engine-new" 'half a fi'
        [IO.File]::SetAttributes("$ini.retro-engine-new", 'ReadOnly')
        $result = Invoke-Reset $request
        $result.ok | Should Be $true
        Get-Text $ini | Should Be $fresh
        [IO.File]::Exists("$ini.retro-engine-new") | Should Be $false
        Get-Files $result.backup | Should Be "\inis\PCSX2.ini=$fresh"
    }

    It 'keeps such a leftover out of a later setup' {
        foreach ($text in '', "[Folders]`r`nInputProfiles = inis") {
            $request = New-UpdateRequest (New-TestFolder) $text
            New-TestFile "$($request.currentDirectory)\inis\PCSX2.ini.retro-engine-new" 'half a fi'
            $result = Invoke-Setup $request
            $result.ok | Should Be $true
            Get-Files $result.backup | Should Be "\inis\PCSX2.ini=$text"
            @([IO.Directory]::GetFiles("$($request.packageDirectory)\inis")).Count | Should Be 1
        }
    }

    It 'leaves no half-built file when there was no ini' {
        $request = New-ResetRequest (New-TestFolder)
        [IO.File]::Delete((Get-IniPath $request))
        $request.resolution = 'none'
        (Invoke-Reset $request).error | Should Be 'SettingsFailed'
        Get-Files "$($request.currentDirectory)\inis" | Should Be ''
    }

    # Last, because a mock lasts until the end of the Describe block.
    It 'reports the backup when the new ini cannot be built or put in place' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        Mock PCSX2QT_setHotkeys { throw 'no hotkeys' }
        $result = Assert-NothingChanged $dir $request 'SettingsFailed'
        Get-Files $result.backup | Should Be '\inis\PCSX2.ini=mine'
    }
}

Describe 'Swap of the finished ini' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'replaces a file or fills the empty place' {
        $dir = New-TestFolder $script:oddName
        New-TestFile "$dir\new" 'one'
        Move-OverFile "$dir\new" "$dir\a.ini"
        New-TestFile "$dir\new" 'two'
        Move-OverFile "$dir\new" "$dir\a.ini"
        Get-Files $dir | Should Be '\a.ini=two'
    }

    It 'never leaves the place empty, not even for a moment' {
        $dir = New-TestFolder
        New-TestFile "$dir\a.ini" 'start'
        $shared = [hashtable]::Synchronized(@{ Stop = $false; Missing = 0; Looks = 0 })
        $watcher = [PowerShell]::Create()
        [void]$watcher.AddScript({
                param($Folder, $Shared)
                while (-not $Shared.Stop) {
                    $Shared.Looks++
                    if ([IO.Directory]::GetFiles($Folder, 'a.ini').Count -eq 0) { $Shared.Missing++ }
                }
            }).AddArgument($dir).AddArgument($shared)
        $run = $watcher.BeginInvoke()
        try {
            foreach ($number in 1..300) {
                New-TestFile "$dir\new" "text $number"
                Move-OverFile "$dir\new" "$dir\a.ini"
            }
        }
        finally { $shared.Stop = $true; [void]$watcher.EndInvoke($run); $watcher.Dispose() }
        $shared.Looks | Should BeGreaterThan 100
        $shared.Missing | Should Be 0
        Get-Files $dir | Should Be '\a.ini=text 300'
    }

    It 'leaves the old file when the swap fails' {
        $dir = New-TestFolder
        New-TestFile "$dir\a.ini" 'old'
        New-TestFile "$dir\new" 'new'
        $lock = [IO.File]::Open("$dir\a.ini", 'Open', 'Read', 'ReadWrite')
        try { { Move-OverFile "$dir\new" "$dir\a.ini" } | Should Throw } finally { $lock.Dispose() }
        Get-Files $dir | Should Be '\a.ini=old|\new=new'
    }

    It 'tries again when the file is in use for a moment' {
        $dir = New-TestFolder
        New-TestFile "$dir\a.ini" 'old'
        New-TestFile "$dir\new" 'new'
        Mock Start-Sleep { $script:lock.Dispose() }
        $script:lock = [IO.File]::Open("$dir\a.ini", 'Open', 'Read', 'ReadWrite')
        try { Move-OverFile "$dir\new" "$dir\a.ini" } finally { $script:lock.Dispose() }
        Get-Files $dir | Should Be '\a.ini=new'
        $script:lock = [IO.File]::Open("$dir\a.ini", 'Open', 'Read', 'None')
        try { Assert-Replaceable "$dir\a.ini" } finally { $script:lock.Dispose() }
        Assert-MockCalled Start-Sleep -Times 2 -Exactly
        # Waiting does not help with a read-only file.
        [IO.File]::SetAttributes("$dir\a.ini", 'ReadOnly')
        { Assert-Replaceable "$dir\a.ini" } | Should Throw
        Assert-MockCalled Start-Sleep -Times 2 -Exactly
    }
}

Describe 'Reset and links' {
    AfterAll { Remove-TestFolder $script:testRoot }

    # The user's own PCSX2 in Dir\own must stay as it is.
    function Assert-LinkRefused([string]$Dir, $Request) {
        $before = Get-Files "$Dir\own"
        $result = Invoke-Reset $Request
        $result.error | Should Be 'SettingsFailed'
        $result.backup | Should Be $null
        Get-Files "$Dir\own" | Should Be $before
        Get-Backups $Request.engineRoot | Should Be 0
    }

    It 'refuses a link at inis, at the PCSX2 folder and above it' {
        foreach ($place in 'Emulators\pcsx2\inis', 'Emulators\pcsx2', 'Emulators') {
            $dir = New-TestFolder
            $request = New-ResetRequest "$dir\engine" 'mine'
            [IO.Directory]::Move("$dir\engine\$place", "$dir\own")
            New-TestJunction "$dir\engine\$place" "$dir\own"
            Assert-LinkRefused $dir $request
        }
    }

    It 'refuses a PCSX2.ini that is a link' {
        $dir = New-TestFolder
        $request = New-ResetRequest "$dir\engine" 'mine'
        $ini = Get-IniPath $request
        New-TestFile "$dir\own\PCSX2.ini" 'theirs'
        [IO.File]::Delete($ini)
        $null = New-Item -ItemType SymbolicLink -Path $ini -Value "$dir\own\PCSX2.ini" -ErrorAction Stop
        Assert-LinkRefused $dir $request
        ([IO.FileInfo]$ini).LinkType | Should Be 'SymbolicLink'
    }

    It 'allows a link above the engine folder' {
        $dir = New-TestFolder
        $request = New-ResetRequest "$dir\real\engine" 'mine'
        New-TestJunction "$dir\linked" "$dir\real"
        $request.engineRoot = "$dir\linked\engine"
        $request.currentDirectory = "$dir\linked\engine\Emulators\pcsx2"
        (Invoke-Reset $request).ok | Should Be $true
    }

    It 'does not write through a leftover that is a link' {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        New-TestFile "$dir\own\file" 'theirs'
        $null = New-Item -ItemType SymbolicLink -Path "$(Get-IniPath $request).retro-engine-new" -Value "$dir\own\file" -ErrorAction Stop
        (Invoke-Reset $request).ok | Should Be $true
        Get-Files "$dir\own" | Should Be '\file=theirs'
    }
}

Describe 'Reset request' {
    AfterAll { Remove-TestFolder $script:testRoot }
    Mock Test-Elevated { $false }

    function Invoke-Request([string]$Dir, $Request) {
        New-TestFile "$Dir\request.json" (ConvertTo-Json $Request)
        $code = Invoke-Main "$Dir\request.json"
        $result = [IO.File]::ReadAllText("$Dir\result.json") | ConvertFrom-Json
        return [pscustomobject]@{ Code = $code; Result = $result }
    }

    function Assert-Refused([scriptblock]$Change, [string]$ErrorCode = 'BadRequest') {
        $dir = New-TestFolder
        $request = New-ResetRequest $dir 'mine'
        [IO.File]::Delete("$dir\progress.json")
        & $Change $request $dir
        $case = Invoke-Request $dir $request
        $case.Code | Should Be 1
        $case.Result.error | Should Be $ErrorCode
        $case.Result.backup | Should Be $null
        Get-Text "$dir\Emulators\pcsx2\inis\PCSX2.ini" | Should Be 'mine'
        Get-Backups $dir | Should Be 0
        [IO.File]::Exists("$dir\progress.json") | Should Be $false
    }

    It 'runs from a request file' {
        $dir = New-TestFolder $script:oddName
        $case = Invoke-Request $dir (New-ResetRequest $dir 'mine')
        $case.Code | Should Be 0
        $case.Result.ok | Should Be $true
        (@($case.Result.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') | Should Be 'ok,executable,backup,incoming,error'
        Get-Text "$($case.Result.backup)\inis\PCSX2.ini" | Should Be 'mine'
        ([IO.File]::ReadAllText("$dir\progress.json") | ConvertFrom-Json).step | Should Be 'done'
    }

    It 'refuses a packageDirectory' {
        Assert-Refused { param($r, $dir) $r.packageDirectory = New-TestFolder }
        Assert-Refused { param($r) $r.packageDirectory = '' }
    }

    It 'refuses a request without one of the fields' {
        foreach ($field in 'version', 'packageDirectory', 'currentDirectory', 'engineRoot', 'gamesRoot', 'resolution', 'progressPath') {
            Assert-Refused { param($r) $r.PSObject.Properties.Remove($field) }
        }
    }

    It 'refuses a currentDirectory that is not the PCSX2 of the engine' {
        Assert-Refused { param($r) $r.currentDirectory = $null }
        Assert-Refused { param($r) $r.currentDirectory = 'Emulators\pcsx2' }
        Assert-Refused { param($r) $r.currentDirectory = "$($r.currentDirectory)\missing" }
        Assert-Refused { param($r) [IO.File]::Delete("$($r.currentDirectory)\pcsx2-qt.exe") }
        Assert-Refused { param($r) $r.engineRoot = "$($r.currentDirectory)\data" }
        Assert-Refused { param($r) $r.engineRoot = $r.currentDirectory }
        Assert-Refused { param($r) $r.engineRoot = New-TestFolder }
    }

    It 'refuses another spelling of the action, and setup without a packageDirectory' {
        Assert-Refused { param($r) $r.action = 'Reset' }
        Assert-Refused { param($r) $r.action = 'setup' }
    }

    It 'refuses to run elevated' {
        Mock Test-Elevated { $true }
        Assert-Refused { } 'Elevated'
    }
}
