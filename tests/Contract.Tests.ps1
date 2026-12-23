# Contract of prototype/Invoke-Engine.ps1. Pester 3.4 syntax.
$root = Split-Path -Parent $PSScriptRoot
$script:entry = Join-Path $root 'prototype\Invoke-Engine.ps1'
. $script:entry

# Brackets, an ampersand, a quote and two non-ASCII letters (built with [char] so this file stays ASCII).
$script:oddName = "Zo" + [char]0x00EB + " [1] O'Neil & " + [char]0x0416

function New-Sandbox {
    param([string]$Name = [Guid]::NewGuid().ToString('N'))
    $dir = Join-Path $TestDrive $Name
    [void][IO.Directory]::CreateDirectory((Join-Path $dir 'package'))
    return (Get-Item -LiteralPath $dir).FullName
}

function New-RequestData {
    param([string]$Dir)
    return [ordered]@{
        version          = 1
        action           = 'setup'
        emulator         = 'pcsx2'
        packageDirectory = "$Dir\package"
        currentDirectory = $null
        engineRoot       = "$Dir\engine"
        gamesRoot        = "$Dir\games"
        resolution       = '1080P'
        progressPath     = "$Dir\progress.json"
        resultPath       = "$Dir\result.json"
    }
}

function Write-Request {
    param([string]$Dir, $Data, [string]$Text)
    if (-not $Text) { $Text = ConvertTo-Json -InputObject $Data }
    $path = "$Dir\request.json"
    [IO.File]::WriteAllText($path, $Text, (New-Object Text.UTF8Encoding $false))
    return $path
}

function Get-Tree {
    param([string]$Dir)
    $items = Get-ChildItem -LiteralPath $Dir -Recurse -Force
    return (@($items | ForEach-Object { $_.FullName.Substring($Dir.Length) } | Sort-Object) -join '|')
}

function Read-Result {
    param([string]$Dir)
    return [IO.File]::ReadAllText("$Dir\result.json", [Text.Encoding]::UTF8) | ConvertFrom-Json
}

# Runs one request and returns what happened, including whether anything but the result file appeared.
function Invoke-Case {
    param([scriptblock]$Change, [string]$Name)
    if ($Name) { $dir = New-Sandbox $Name } else { $dir = New-Sandbox }
    $data = New-RequestData $dir
    if ($Change) { & $Change $data $dir }
    $path = Write-Request $dir $data
    $before = Get-Tree $dir
    $code = Invoke-Main $path
    $after = Get-Tree $dir
    $result = $null
    if (Test-Path -LiteralPath "$dir\result.json") { $result = Read-Result $dir }
    return @{
        Dir     = $dir
        Code    = $code
        Result  = $result
        Created = ($after.Replace('|\result.json', '') -ne $before)
    }
}

function Assert-BadRequest {
    param($Case)
    $Case.Code | Should Not Be 0
    $Case.Result.ok | Should Be $false
    $Case.Result.error | Should Be 'BadRequest'
    $Case.Created | Should Be $false
}

Describe 'Request validation' {
    Mock Test-Elevated { $false }
    # A valid request reaches setup, which these tests replace.
    Mock Invoke-Setup { New-EngineResult -ErrorCode 'SettingsFailed' }

    It 'accepts a valid setup request' {
        $case = Invoke-Case
        $case.Code | Should Not Be 0
        $case.Result.error | Should Be 'SettingsFailed'
        $case.Result.ok | Should Be $false
        $case.Created | Should Be $false
    }

    It 'reads UTF-8 and accepts paths with brackets, ampersand, quote and non-ASCII letters' {
        $case = Invoke-Case -Name $script:oddName
        $case.Result.error | Should Be 'SettingsFailed'
    }

    It 'accepts a currentDirectory and every resolution' {
        foreach ($resolution in '720P', '1080P', '1440P', '4K') {
            $case = Invoke-Case { param($d, $dir) $d.resolution = $resolution; $d.currentDirectory = "$dir\current" }
            $case.Result.error | Should Be 'SettingsFailed'
        }
    }

    It 'rejects an unknown action' {
        Assert-BadRequest (Invoke-Case { param($d) $d.action = 'wipe' })
    }

    It 'rejects version 2' {
        Assert-BadRequest (Invoke-Case { param($d) $d.version = 2 })
    }

    It 'rejects a version that is not a number' {
        Assert-BadRequest (Invoke-Case { param($d) $d.version = '1' })
    }

    foreach ($field in 'version', 'action', 'emulator', 'packageDirectory', 'currentDirectory', 'engineRoot', 'gamesRoot', 'resolution', 'progressPath') {
        It "rejects a request without $field" {
            Assert-BadRequest (Invoke-Case { param($d) $d.Remove($field) })
        }
    }

    foreach ($field in 'packageDirectory', 'currentDirectory', 'engineRoot', 'gamesRoot', 'progressPath') {
        It "rejects a $field that is not a full local drive path" {
            foreach ($bad in 'relative\folder', '\rooted', 'C:drive-relative', '\\server\share\folder', '\\?\C:\folder', 'C:\a\..\b', 'C:\a\.. \b', 'C:\a:stream', 'C:\a|b', '') {
                Assert-BadRequest (Invoke-Case { param($d) $d[$field] = $bad })
            }
        }
    }

    It 'rejects an emulator other than pcsx2' {
        foreach ($bad in 'PCSX2', 'retroarch', 'pcsx2 ') {
            Assert-BadRequest (Invoke-Case { param($d) $d.emulator = $bad })
        }
    }

    It 'rejects an unknown resolution' {
        foreach ($bad in '8K', '1080p', '') {
            Assert-BadRequest (Invoke-Case { param($d) $d.resolution = $bad })
        }
    }

    It 'rejects a list where a text belongs' {
        foreach ($field in 'action', 'emulator', 'resolution', 'packageDirectory', 'engineRoot') {
            Assert-BadRequest (Invoke-Case { param($d) $d[$field] = @($d[$field]) })
            Assert-BadRequest (Invoke-Case { param($d) $d[$field] = @() })
        }
    }

    It 'rejects folders where the swap would delete the saves or the only install' {
        Assert-BadRequest (Invoke-Case { param($d) $d.currentDirectory = $d.packageDirectory.ToUpper() + '\' })
        Assert-BadRequest (Invoke-Case { param($d, $dir) $d.currentDirectory = $dir })
        Assert-BadRequest (Invoke-Case { param($d) $d.currentDirectory = "$($d.packageDirectory)/old" })
        Assert-BadRequest (Invoke-Case { param($d) $d.engineRoot = $d.packageDirectory })
        Assert-BadRequest (Invoke-Case { param($d, $dir) $d.currentDirectory = "$dir\current"; $d.engineRoot = "$dir\current\data" })
    }

    It 'rejects a packageDirectory that does not exist' {
        Assert-BadRequest (Invoke-Case { param($d, $dir) $d.packageDirectory = "$dir\nothing" })
    }

    It 'writes nothing when there is no usable resultPath' {
        foreach ($bad in 'result.json', '\\server\share\result.json', '', 7, $null) {
            $case = Invoke-Case { param($d) $d.resultPath = $bad }
            $case.Code | Should Not Be 0
            $case.Result | Should Be $null
            $case.Created | Should Be $false
        }
    }

    It 'writes nothing for text that is not a JSON object' {
        foreach ($text in '{ not json', '[1,2]', '"text"', ' ') {
            $dir = New-Sandbox
            $path = Write-Request $dir $null $text
            $before = Get-Tree $dir
            Invoke-Main $path | Should Not Be 0
            Get-Tree $dir | Should Be $before
        }
    }

    It 'fails when the request file is missing or not given' {
        Invoke-Main (Join-Path $TestDrive 'no-such-request.json') | Should Not Be 0
        Invoke-Main '' | Should Not Be 0
    }

    It 'does not create the folder of the result file' {
        $case = Invoke-Case { param($d, $dir) $d.resultPath = "$dir\missing\result.json" }
        $case.Code | Should Not Be 0
        $case.Created | Should Be $false
    }
}

Describe 'Elevation' {
    Mock Test-Elevated { $true }

    It 'gives Elevated and creates nothing else' {
        $case = Invoke-Case
        $case.Code | Should Not Be 0
        $case.Result.ok | Should Be $false
        $case.Result.error | Should Be 'Elevated'
        $case.Created | Should Be $false
    }
}

Describe 'Result and progress files' {
    Mock Test-Elevated { $false }
    Mock Invoke-Setup { New-EngineResult -ErrorCode 'SettingsFailed' }

    It 'writes UTF-8 JSON without a BOM and replaces an old result' {
        $dir = New-Sandbox
        [IO.File]::WriteAllText("$dir\result.json", 'old result, longer than nothing')
        $code = Invoke-Main (Write-Request $dir (New-RequestData $dir))
        $code | Should Not Be 0
        $bytes = [IO.File]::ReadAllBytes("$dir\result.json")
        $bytes[0] | Should Be ([byte][char]'{')
        (Read-Result $dir).error | Should Be 'SettingsFailed'
        @(Get-ChildItem -LiteralPath $dir -File).Count | Should Be 2
    }

    It 'has exactly the five result fields' {
        $case = Invoke-Case
        $names = @($case.Result.PSObject.Properties | ForEach-Object { $_.Name }) -join ','
        $names | Should Be 'ok,executable,backup,incoming,error'
        $case.Result.executable | Should Be $null
        $case.Result.backup | Should Be $null
        $case.Result.incoming | Should Be $null
    }

    It 'exits 0 only for an ok result and keeps non-ASCII text' {
        $backup = 'C:\' + $script:oddName
        Mock Invoke-Setup { New-EngineResult -Ok $true -Executable 'pcsx2-qt.exe' -Backup $backup }
        $case = Invoke-Case
        $case.Code | Should Be 0
        $case.Result.ok | Should Be $true
        $case.Result.executable | Should Be 'pcsx2-qt.exe'
        $case.Result.backup | Should Be $backup
        $case.Result.error | Should Be $null
    }

    It 'reports SettingsFailed when setup throws' {
        Mock Invoke-Setup { throw 'boom' }
        $case = Invoke-Case
        $case.Code | Should Not Be 0
        $case.Result.error | Should Be 'SettingsFailed'
    }

    It 'replaces the progress file' {
        $dir = New-Sandbox $script:oddName
        $path = "$dir\progress.json"
        Write-EngineProgress $path 'backup' 10
        Write-EngineProgress $path 'done' 100
        $bytes = [IO.File]::ReadAllBytes($path)
        $bytes[0] | Should Be ([byte][char]'{')
        $progress = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        $progress.step | Should Be 'done'
        $progress.percent | Should Be 100
        @(Get-ChildItem -LiteralPath $dir -File).Count | Should Be 1
    }

    It 'does not fail setup when the progress file is held open' {
        $dir = New-Sandbox
        $path = "$dir\progress.json"
        Write-EngineProgress $path 'backup' 10
        $lock = [IO.File]::Open($path, 'Open', 'Read', 'None')
        try { Write-EngineProgress $path 'done' 100 } finally { $lock.Dispose() }
        ([IO.File]::ReadAllText($path) | ConvertFrom-Json).step | Should Be 'backup'
        @(Get-ChildItem -LiteralPath $dir -File).Count | Should Be 1
    }
}

Describe 'Command line' {
    It 'runs as the launcher runs it and exits non-zero when not ok' {
        $dir = New-Sandbox ($script:oddName + ' cli')
        $request = Write-Request $dir (New-RequestData $dir)
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:entry -Request $request
        $LASTEXITCODE | Should Be 1
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $admin = (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $expected = 'SettingsFailed'
        if ($admin) { $expected = 'Elevated' }
        (Read-Result $dir).error | Should Be $expected
    }
}

Describe 'Shipped scripts' {
    $scripts = @(Get-ChildItem -LiteralPath $root -Recurse -Filter *.ps1 |
        Where-Object { $_.FullName.Substring($root.Length) -notmatch '^\\(tests|\.superpowers)\\' })

    It 'are found' {
        $scripts.Count | Should Not Be 0
    }

    It 'parse without errors' {
        $bad = @($scripts | Where-Object {
                $tokens = $null
                $errors = $null
                [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
                $errors.Count -gt 0
            } | ForEach-Object { $_.Name })
        ($bad -join ', ') | Should Be ''
    }

    It 'hold no forbidden word' {
        $words = 'Stop-Process|taskkill|winget|Invoke-WebRequest|WebClient|Start-BitsTransfer|git |python|MessageBox|ToastNotification|steam|APPDATA[^\r\n]*EmuDeck'
        $hits = @($scripts | Select-String -Pattern $words | ForEach-Object { "$($_.Filename):$($_.LineNumber)" })
        ($hits -join ', ') | Should Be ''
    }

    It 'are ASCII or start with a UTF-8 BOM' {
        $bad = @($scripts | Where-Object {
                $bytes = [IO.File]::ReadAllBytes($_.FullName)
                $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
                -not $hasBom -and @($bytes | Where-Object { $_ -gt 127 }).Count -gt 0
            } | ForEach-Object { $_.Name })
        ($bad -join ', ') | Should Be ''
    }
}
