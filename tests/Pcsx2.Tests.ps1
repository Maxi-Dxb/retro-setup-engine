# PCSX2 settings, ini edits and the backup. Pester 3.4 syntax.
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')
. (Join-Path $script:repository 'prototype\Invoke-Engine.ps1')

function Assert-Ini([string]$File, [string]$Section, [string]$Key, [string]$Expected) {
    "[$Section] $Key = $(Get-IniText $File $Section $Key)" | Should Be "[$Section] $Key = $Expected"
}

Describe 'Set-IniValue' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'changes one value and keeps everything else, byte for byte' {
        $file = "$(New-TestFolder)\a.ini"
        New-TestFile $file "; note`r`nloose line`r`n[A]`r`nk = 1`r`nk = 2`r`n`r`n[B]`nk=3`n# end"
        Set-IniValue $file 'B' 'k' 'C:\$1\$&' | Should Be $null
        Get-Text $file | Should Be "; note`r`nloose line`r`n[A]`r`nk = 1`r`nk = 2`r`n`r`n[B]`nk = C:\`$1\`$&`n# end"
        Set-IniValue $file 'a' 'K' 'x'
        Get-Text $file | Should Match "\[A\]`r`nK = x`r`nk = 2`r`n"
    }

    It 'adds a missing key at the end of its section and a missing section at the end' {
        $file = "$(New-TestFolder)\a.ini"
        New-TestFile $file "[A]`r`na = 1`r`n`r`n`r`n[B]`r`nb = 1"
        Set-IniValue $file 'A' 'new' 'x'
        Set-IniValue $file 'B' 'new' 'y'
        Set-IniValue $file 'C' 'new' 'z'
        Get-Text $file | Should Be "[A]`r`na = 1`r`nnew = x`r`n`r`n`r`n[B]`r`nb = 1`r`nnew = y`r`n`r`n[C]`r`nnew = z`r`n"
    }

    It 'treats section and key names as literal text' {
        $file = "$(New-TestFolder $script:oddName)\a.ini"
        New-TestFile $file "[E.u*]`r`nk.y = 1`r`nkxy = 2`r`n[Emu]`r`nk.y = 3`r`n"
        Set-IniValue $file 'E.u*' 'k.y' '9'
        Get-Text $file | Should Be "[E.u*]`r`nk.y = 9`r`nkxy = 2`r`n[Emu]`r`nk.y = 3`r`n"
    }

    It 'reads a BOM and writes UTF-8 without one' {
        $file = "$(New-TestFolder)\a.ini"
        $name = $script:oddName
        [IO.File]::WriteAllText($file, "[A]`r`nk = $name`r`nn = 1`r`n", (New-Object Text.UTF8Encoding $true))
        Set-IniValue $file 'A' 'n' $name
        [IO.File]::ReadAllBytes($file)[0] | Should Be ([byte][char]'[')
        [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) | Should Be "[A]`r`nk = $name`r`nn = $name`r`n"
    }
}

Describe 'Backup-Settings' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'copies inis to a new folder every time' {
        $dir = New-TestFolder $script:oddName
        New-TestFile "$dir\current\inis\PCSX2.ini" 'mine'
        New-TestFile "$dir\current\inis\sub\other.ini" 'other'
        $first = Backup-Settings "$dir\current" "$dir\Backups"
        $second = Backup-Settings "$dir\current" "$dir\Backups"
        $third = Backup-Settings "$dir\current" "$dir\Backups"
        @($first, $second, $third | Sort-Object -Unique).Count | Should Be 3
        foreach ($backup in $first, $second, $third) {
            [IO.Path]::GetFileName($backup) | Should Match '^pcsx2-\d{8}-\d{6}(-\d+)?$'
            Get-Files $backup | Should Be '\inis\PCSX2.ini=mine|\inis\sub\other.ini=other'
        }
        @([IO.Directory]::GetDirectories("$dir\Backups")).Count | Should Be 3
    }

    It 'gives null when there is nothing to back up' {
        $dir = New-TestFolder
        Backup-Settings $null "$dir\Backups" | Should Be $null
        Backup-Settings "$dir\missing" "$dir\Backups" | Should Be $null
        [IO.Directory]::Exists("$dir\Backups") | Should Be $false
    }
}

Describe 'First PCSX2 setup' {
    AfterAll { Remove-TestFolder $script:testRoot }
    $dir = New-TestFolder "$script:oddName\Documents\Prototype\EmuDeck"
    $request = New-SetupRequest $dir
    $output = @(Invoke-Setup $request)
    $ini = "$($request.packageDirectory)\inis\PCSX2.ini"

    It 'returns only the result object' {
        $output.Count | Should Be 1
        $output[0].ok | Should Be $true
        $output[0].executable | Should Be 'pcsx2-qt.exe'
        $output[0].backup | Should Be $null
        $output[0].error | Should Be $null
    }

    It 'writes the values Prototype needs' {
        Assert-Ini $ini 'Folders' 'Bios' "$dir\bios"
        Assert-Ini $ini 'Folders' 'MemoryCards' 'memcards'
        Assert-Ini $ini 'Folders' 'Savestates' 'sstates'
        Assert-Ini $ini 'GameList' 'RecursivePaths' 'Q:\Emulation\roms\ps2'
        Assert-Ini $ini 'EmuCore/GS' 'upscale_multiplier' '3'
        Assert-Ini $ini 'EmuCore/GS' 'AspectRatio' 'Auto 4:3/3:2'
        Assert-Ini $ini 'UI' 'StartFullscreen' 'true'
        Assert-Ini $ini 'UI' 'ConfirmShutdown' 'false'
        Assert-Ini $ini 'UI' 'SettingsVersion' '1'
        Assert-Ini $ini 'UI' 'SetupWizardIncomplete' 'false'
        Assert-Ini $ini 'EmuCore' 'SaveStateOnShutdown' 'false'
    }

    It 'writes the controller bindings with the new button names' {
        Assert-Ini $ini 'Hotkeys' 'ShutdownVM' 'SDL-0/Back & SDL-0/Start'
        Assert-Ini $ini 'Hotkeys' 'LoadStateFromSlot' 'SDL-0/Back & SDL-0/LeftShoulder'
        Assert-Ini $ini 'Hotkeys' 'SaveStateToSlot' 'SDL-0/Back & SDL-0/RightShoulder'
        Assert-Ini $ini 'Hotkeys' 'TogglePause' 'SDL-0/Back & SDL-0/FaceSouth'
        Assert-Ini $ini 'Hotkeys' 'ResetVM' ''
        Assert-Ini $ini 'Hotkeys' 'ToggleSoftwareRendering' 'SDL-0/Start & SDL-0/DPadLeft|Keyboard/F9'
        foreach ($pad in 0, 1) {
            Assert-Ini $ini "Pad$($pad + 1)" 'Cross' "SDL-$pad/FaceSouth"
            Assert-Ini $ini "Pad$($pad + 1)" 'Circle' "SDL-$pad/FaceEast"
            Assert-Ini $ini "Pad$($pad + 1)" 'Square' "SDL-$pad/FaceWest"
            Assert-Ini $ini "Pad$($pad + 1)" 'Triangle' "SDL-$pad/FaceNorth"
        }
        Get-Text $ini | Should Not Match '/[ABXY]\b'
        Get-Text $ini | Should Not Match 'ResetVM'
        # The launcher and Windows use the Guide button, so it must not switch the sticks off.
        Get-Text $ini | Should Not Match 'Guide'
    }

    It 'leaves no EmuDeck path, and adds an empty portable.ini' {
        Get-Text $ini | Should Not Match 'C:\\Emulation'
        ([IO.FileInfo]"$($request.packageDirectory)\portable.ini").Length | Should Be 0
    }

    It 'writes nothing under the games root and does not make the bios folder' {
        [IO.Directory]::Exists("$dir\bios") | Should Be $false
        [IO.Directory]::Exists("$dir\Backups") | Should Be $false
    }

    It 'maps every resolution' {
        foreach ($pair in @('720P', '2'), @('1080P', '3'), @('1440P', '4'), @('4K', '6')) {
            $request = New-SetupRequest (New-TestFolder)
            $request.resolution = $pair[0]
            (Invoke-Setup $request).ok | Should Be $true
            Assert-Ini "$($request.packageDirectory)\inis\PCSX2.ini" 'EmuCore/GS' 'upscale_multiplier' $pair[1]
        }
    }

    It 'joins paths without a double or wrong slash' {
        $request = New-SetupRequest (New-TestFolder)
        $request.gamesRoot = 'Q:/'
        (Invoke-Setup $request).ok | Should Be $true
        Assert-Ini "$($request.packageDirectory)\inis\PCSX2.ini" 'GameList' 'RecursivePaths' 'Q:\roms\ps2'
    }

    It 'gives SettingsFailed without pcsx2-qt.exe' {
        $request = New-SetupRequest (New-TestFolder)
        [IO.File]::Delete("$($request.packageDirectory)\pcsx2-qt.exe")
        $result = Invoke-Setup $request
        $result.ok | Should Be $false
        $result.executable | Should Be $null
        $result.error | Should Be 'SettingsFailed'
        [IO.Directory]::Exists("$($request.engineRoot)\saves") | Should Be $false
    }
}

Describe 'PCSX2 setup over a current install' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'keeps the user file and forces only the needed values' {
        $dir = New-TestFolder
        $text = @(
            '; mine', '[UI]', 'Theme = pink', 'SettingsVersion = 7', 'StartFullscreen = false', 'ConfirmShutdown = true',
            '[Folders]', 'Bios = C:\old\bios', 'Cheats = D:\cheats',
            '[EmuCore]', 'SaveStateOnShutdown = true', 'EnableCheats = true',
            '[EmuCore/GS]', 'upscale_multiplier = 5',
            '[Hotkeys]', 'ResetVM = Keyboard/R', 'ResetVM = SDL-0/Back & SDL-0/B', 'TogglePause = SDL-0/Back & SDL-0/Y',
            'LoadStateFromSlot = Keyboard/F3', 'SaveStateToSlot = Keyboard/F1', 'SaveStateToSlot = SDL-0/Back & SDL-0/RightShoulder',
            '[Pad3]', 'Cross = SDL-12/A', 'Circle = XInput-0/B', 'L3 = SDL-0/LeftStick', 'Up = SDL-0/-LeftY',
            '[Unknown]', 'strange', 'a = 1', 'a = 2', '') -join "`r`n"
        $request = New-UpdateRequest $dir $text
        New-TestFile "$($request.currentDirectory)\inis\extra.ini" 'extra'
        [IO.File]::SetAttributes("$($request.currentDirectory)\inis\PCSX2.ini", 'ReadOnly')
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        Get-Files $result.backup | Should Be "\inis\extra.ini=extra|\inis\PCSX2.ini=$text"
        $result.backup.StartsWith("$dir\Backups\pcsx2-") | Should Be $true
        Get-Text "$($request.currentDirectory)\inis\PCSX2.ini" | Should Be $text
        Get-Text "$($request.packageDirectory)\inis\extra.ini" | Should Be 'extra'

        $expected = @(
            '; mine', '[UI]', 'Theme = pink', 'SettingsVersion = 1', 'StartFullscreen = true', 'ConfirmShutdown = false',
            'SetupWizardIncomplete = false',
            '[Folders]', "Bios = $dir\bios", 'Cheats = D:\cheats',
            'MemoryCards = memcards', 'Savestates = sstates',
            '[EmuCore]', 'SaveStateOnShutdown = false', 'EnableCheats = true',
            '[EmuCore/GS]', 'upscale_multiplier = 5',
            '[Hotkeys]', 'TogglePause = SDL-0/Back & SDL-0/FaceNorth',
            'LoadStateFromSlot = Keyboard/F3', 'LoadStateFromSlot = SDL-0/Back & SDL-0/LeftShoulder', 'SaveStateToSlot = Keyboard/F1', 'SaveStateToSlot = SDL-0/Back & SDL-0/RightShoulder',
            'ShutdownVM = SDL-0/Back & SDL-0/Start',
            '[Pad3]', 'Cross = SDL-12/FaceSouth', 'Circle = XInput-0/B', 'L3 = SDL-0/LeftStick', 'Up = SDL-0/-LeftY',
            '[Unknown]', 'strange', 'a = 1', 'a = 2',
            '', '[GameList]', 'RecursivePaths = Q:\Emulation\roms\ps2', '') -join "`r`n"
        Get-Text "$($request.packageDirectory)\inis\PCSX2.ini" | Should Be $expected
    }

    It 'keeps the extra game folders of the user' {
        $ours = 'Q:\Emulation\roms\ps2'
        $cases = @(
            @("RecursivePaths = D:\mine`r`nRecursivePaths = E:\more", "D:\mine|E:\more|$ours"),
            @("RecursivePaths = D:\mine`r`nRecursivePaths = C:\Emulation\roms\ps2`r`nRecursivePaths = E:\more", "D:\mine|C:\Emulation\roms\ps2|E:\more|$ours"),
            @("RecursivePaths = q:\emulation\roms\ps2\`r`nRecursivePaths = D:\mine", "q:\emulation\roms\ps2\|D:\mine"),
            @("RecursivePaths = C:\Emulation\roms\ps2`r`nRecursivePaths = $ours", "C:\Emulation\roms\ps2|$ours"),
            @("RecursivePaths = C:\Emulation2\ps2", "C:\Emulation2\ps2|$ours"))
        foreach ($case in $cases) {
            $request = New-UpdateRequest (New-TestFolder) "[GameList]`r`n$($case[0])`r`n"
            (Invoke-Setup $request).ok | Should Be $true
            Assert-Ini "$($request.packageDirectory)\inis\PCSX2.ini" 'GameList' 'RecursivePaths' $case[1]
        }
    }

    It 'gives the same ini when its own result is set up again' {
        $dir = New-TestFolder
        $request = New-SetupRequest $dir
        (Invoke-Setup $request).ok | Should Be $true
        $text = Get-Text "$($request.packageDirectory)\inis\PCSX2.ini"
        [IO.Directory]::Move($request.packageDirectory, "$dir\Emulators\pcsx2")
        $request = New-SetupRequest $dir
        $request.currentDirectory = "$dir\Emulators\pcsx2"
        $request.resolution = '4K'
        (Invoke-Setup $request).ok | Should Be $true
        Get-Text "$($request.packageDirectory)\inis\PCSX2.ini" | Should Be $text
    }

    It 'starts from the shipped settings when the current install has none' {
        $request = New-SetupRequest (New-TestFolder)
        $request.currentDirectory = "$($request.engineRoot)\Emulators\pcsx2"
        New-TestFile "$($request.currentDirectory)\pcsx2-qt.exe" 'old'
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        $result.backup | Should Be $null
        Assert-Ini "$($request.packageDirectory)\inis\PCSX2.ini" 'EmuCore/GS' 'upscale_multiplier' '3'
    }

    It 'gives BackupFailed before anything else is changed' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir 'mine'
        New-TestFile "$dir\Backups" 'a file where the folder should be'
        $before = Get-Files $dir
        $result = Invoke-Setup $request
        [IO.File]::Delete("$dir\progress.json")
        $result.ok | Should Be $false
        $result.error | Should Be 'BackupFailed'
        $result.backup | Should Be $null
        Get-Files $dir | Should Be $before
    }
}

Describe 'Other data of the current install' {
    AfterAll { Remove-TestFolder $script:testRoot }
    $names = 'gamesettings', 'inputprofiles', 'cheats', 'patches', 'textures', 'covers', 'snaps', 'videos'

    It 'carries every folder over, the user file winning, and backs up the small ones' {
        $dir = New-TestFolder $script:oddName
        $request = New-UpdateRequest $dir 'mine'
        $current = $request.currentDirectory
        $package = $request.packageDirectory
        foreach ($name in $names) { New-TestFile "$current\$name\sub [1]\file" "user $name" }
        [IO.File]::SetAttributes("$current\cheats\sub [1]\file", 'ReadOnly')
        New-TestFile "$package\patches\sub [1]\file" 'packaged, and longer'
        New-TestFile "$package\patches\new" 'packaged'
        New-TestFile "$package\covers" 'a file in the way'
        New-TestFile "$package\snaps\sub [1]\file\x" 'a folder in the way'
        $before = Get-Files $current
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        foreach ($name in $names) { Get-Text "$package\$name\sub [1]\file" | Should Be "user $name" }
        Get-Text "$package\patches\new" | Should Be 'packaged'
        Get-Files $current | Should Be $before
        Get-Files $result.backup | Should Be '\gamesettings\sub [1]\file=user gamesettings|\inis\PCSX2.ini=mine|\inputprofiles\sub [1]\file=user inputprofiles'
    }

    It 'recreates links and does not copy through them' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$dir\big\file" 'pack'
        New-TestJunction "$($request.currentDirectory)\textures" "$dir\big"
        New-TestJunction "$($request.currentDirectory)\covers\linked" "$dir\big"
        New-TestJunction "$($request.currentDirectory)\gamesettings" "$dir\big"
        New-TestFile "$($request.packageDirectory)\textures\packaged" 'x'
        (Invoke-Setup $request).ok | Should Be $true
        foreach ($name in 'textures', 'covers\linked', 'gamesettings') { Get-TestTarget "$($request.packageDirectory)\$name" | Should Be "$dir\big" }
        Get-Files "$dir\big" | Should Be '\file=pack'
        # Again into the same staging folder, where the user now has a real folder: the old link must not be written through.
        [IO.Directory]::Delete("$($request.currentDirectory)\textures", $false)
        New-TestFile "$($request.currentDirectory)\textures\file" 'own'
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files "$dir\big" | Should Be '\file=pack'
        Get-Files "$($request.packageDirectory)\textures" | Should Be '\file=own'
    }

    It 'also copies what a link inside the install leads to' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\data\pack\file" 'pack'
        New-TestJunction "$($request.currentDirectory)\textures" "$($request.currentDirectory)\data\pack"
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files "$($request.packageDirectory)\data" | Should Be '\pack\file=pack'
        Get-TestTarget "$($request.packageDirectory)\textures" | Should Be "$($request.currentDirectory)\data\pack"
    }

    It 'follows the ini to another folder inside the install and leaves one outside alone' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir "[Folders]`r`nTextures = my\packs`r`nInputProfiles = pads`r`nCheats = $dir\outside"
        New-TestFile "$($request.currentDirectory)\my\packs\file" 'pack'
        New-TestFile "$($request.currentDirectory)\pads\one.ini" 'pad'
        New-TestFile "$dir\outside\cheat" 'theirs'
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        $package = $request.packageDirectory
        Assert-Ini "$package\inis\PCSX2.ini" 'Folders' 'Textures' 'my\packs'
        Assert-Ini "$package\inis\PCSX2.ini" 'Folders' 'Cheats' "$dir\outside"
        Get-Text "$package\my\packs\file" | Should Be 'pack'
        Get-Text "$package\pads\one.ini" | Should Be 'pad'
        Get-Text "$($result.backup)\pads\one.ini" | Should Be 'pad'
        [IO.Directory]::Exists("$package\cheats") | Should Be $false
    }

    It 'never edits a settings folder that is a link' {
        $dir = New-TestFolder
        $request = New-SetupRequest $dir
        $request.currentDirectory = "$dir\Emulators\pcsx2"
        New-TestFile "$dir\cloud\PCSX2.ini" "[Folders]`r`nInputProfiles = inis"
        New-TestJunction "$($request.currentDirectory)\inis" "$dir\cloud"
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files "$dir\cloud" | Should Be "\PCSX2.ini=[Folders]`r`nInputProfiles = inis"
        Assert-Ini "$($request.packageDirectory)\inis\PCSX2.ini" 'UI' 'SettingsVersion' '1'
    }

    It 'gives SettingsFailed when a file cannot be copied' {
        $request = New-UpdateRequest (New-TestFolder) ''
        New-TestFile "$($request.currentDirectory)\videos\file" 'x'
        $lock = [IO.File]::Open("$($request.currentDirectory)\videos\file", 'Open', 'Read', 'None')
        try { $result = Invoke-Setup $request } finally { $lock.Dispose() }
        $result.error | Should Be 'SettingsFailed'
        [IO.Directory]::Exists("$($request.engineRoot)\saves") | Should Be $false
    }
}

Describe 'Engine in a folder with an odd name' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'runs a whole setup from there' {
        $dir = New-TestFolder $script:oddName
        foreach ($file in 'prototype\Invoke-Engine.ps1', 'prototype\SafeFiles.ps1', 'functions\EmuScripts\emuDeckPCSX2QT.ps1', 'configs\PCSX2\inis\PCSX2.ini') {
            New-TestFile "$dir\engine\$file" (Get-Text "$script:repository\$file")
        }
        $request = New-SetupRequest "$dir\data"
        New-TestFile "$dir\request.json" (ConvertTo-Json $request)
        # A child process, so the functions come from that folder and not from this one.
        $quoted = $dir.Replace("'", "''")
        $code = ". '$quoted\engine\prototype\Invoke-Engine.ps1'; function Test-Elevated { `$false }; exit (Invoke-Main '$quoted\request.json')"
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded
        $LASTEXITCODE | Should Be 0
        $result = [IO.File]::ReadAllText("$dir\data\result.json") | ConvertFrom-Json
        $result.ok | Should Be $true
        Assert-Ini "$dir\data\Emulators\pcsx2.new\inis\PCSX2.ini" 'Folders' 'Bios' "$dir\data\bios"
        Get-TestTarget "$dir\data\Emulators\pcsx2.new\memcards" | Should Be "$dir\data\saves\pcsx2\saves"
    }
}

Describe 'Progress of a setup' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'reports the steps in order with rising percent' {
        $script:steps = @()
        Mock Write-EngineProgress { $script:steps += [pscustomobject]@{ Step = $Step; Percent = $Percent } }
        $request = New-UpdateRequest (New-TestFolder) ''
        foreach ($number in 1..10) { New-TestFile "$($request.currentDirectory)\textures\$number" 'data' }
        (Invoke-Setup $request).ok | Should Be $true
        @($script:steps | Where-Object { $_.Step -eq 'settings' }).Count | Should Be 11
        (@($script:steps | ForEach-Object { $_.Step } | Select-Object -Unique) -join ',') | Should Be 'backup,settings,saves,done'
        $percents = @($script:steps | ForEach-Object { $_.Percent })
        ($percents -join ',') | Should Be (@($percents | Sort-Object -Unique) -join ',')
        $percents[-1] | Should Be 100
    }
}
