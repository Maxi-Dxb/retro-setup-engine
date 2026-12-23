# Saved games: links, moves, copies and conflicts. Pester 3.4 syntax.
. (Join-Path $PSScriptRoot 'TestHelpers.ps1')
. (Join-Path $script:repository 'prototype\Invoke-Engine.ps1')

Describe 'Join-SaveFolder' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'makes a junction to an empty save folder' {
        $dir = New-TestFolder
        Join-SaveFolder "$dir\app\memcards" "$dir\saves\pcsx2\saves" | Should Be $null
        Get-TestTarget "$dir\app\memcards" | Should Be "$dir\saves\pcsx2\saves"
        Get-Files "$dir\saves" | Should Be ''
    }

    It 'works with brackets, quotes, ampersands and non-ASCII letters' {
        $dir = New-TestFolder $script:oddName
        New-TestFile "$dir\app\memcards\Mcd001.ps2" 'card'
        Join-SaveFolder "$dir\app\memcards" "$dir\saves"
        Get-TestTarget "$dir\app\memcards" | Should Be "$dir\saves"
        Get-Files "$dir\saves" | Should Be '\Mcd001.ps2=card'
    }

    It 'moves a real folder in, byte for byte, with its time and attributes' {
        $dir = New-TestFolder
        $bytes = New-Object byte[] 300000
        (New-Object Random 7).NextBytes($bytes)
        New-TestFile "$dir\memcards\Mcd001.ps2" ''
        [IO.File]::WriteAllBytes("$dir\memcards\Mcd001.ps2", $bytes)
        $time = [DateTime]::new(2020, 1, 2, 3, 4, 6, [DateTimeKind]::Utc)
        [IO.File]::SetLastWriteTimeUtc("$dir\memcards\Mcd001.ps2", $time)
        [IO.File]::SetAttributes("$dir\memcards\Mcd001.ps2", 'ReadOnly')
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        [Convert]::ToBase64String([IO.File]::ReadAllBytes("$dir\saves\Mcd001.ps2")) -ceq [Convert]::ToBase64String($bytes) | Should Be $true
        [IO.File]::GetLastWriteTimeUtc("$dir\saves\Mcd001.ps2") | Should Be $time
        ([IO.FileInfo]"$dir\saves\Mcd001.ps2").IsReadOnly | Should Be $true
        Get-TestTarget "$dir\memcards" | Should Be "$dir\saves"
        @([IO.Directory]::GetFileSystemEntries("$dir\saves")).Count | Should Be 1
    }

    It 'moves folder memory cards, empty folders and hidden files' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2\_pcsx2_superblock" 'super'
        New-TestFile "$dir\memcards\Mcd001.ps2\BASLUS\icon.sys" 'icon'
        [void][IO.Directory]::CreateDirectory("$dir\memcards\Mcd001.ps2\EMPTY")
        [IO.File]::SetAttributes("$dir\memcards\Mcd001.ps2\BASLUS\icon.sys", 'Hidden')
        [IO.File]::SetAttributes("$dir\memcards\Mcd001.ps2\BASLUS", 'ReadOnly')
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files "$dir\saves" | Should Be '\Mcd001.ps2\_pcsx2_superblock=super|\Mcd001.ps2\BASLUS\icon.sys=icon'
        [IO.Directory]::Exists("$dir\saves\Mcd001.ps2\EMPTY") | Should Be $true
    }

    It 'keeps the existing card and puts a different one in an incoming folder' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'new'
        New-TestFile "$dir\memcards\Mcd002.ps2" 'second'
        New-TestFile "$dir\saves\Mcd001.ps2" 'old'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        $incoming = @([IO.Directory]::GetDirectories("$dir\saves"))
        $incoming.Count | Should Be 1
        [IO.Path]::GetFileName($incoming[0]) | Should Match '^incoming-\d{8}-\d{6}$'
        Get-Files $incoming[0] | Should Be '\Mcd001.ps2=new'
        Get-Text "$dir\saves\Mcd001.ps2" | Should Be 'old'
        Get-Text "$dir\saves\Mcd002.ps2" | Should Be 'second'
        Get-TestTarget "$dir\memcards" | Should Be "$dir\saves"
    }

    It 'does nothing more for identical files' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'same'
        New-TestFile "$dir\saves\Mcd001.ps2" 'same'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files "$dir\saves" | Should Be '\Mcd001.ps2=same'
    }

    It 'keeps both sides when a file and a folder have the same name' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\A.ps2" 'file'
        New-TestFile "$dir\memcards\B.ps2\data" 'in folder'
        New-TestFile "$dir\saves\A.ps2\data" 'old folder'
        New-TestFile "$dir\saves\B.ps2" 'old file'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Text "$dir\saves\A.ps2\data" | Should Be 'old folder'
        Get-Text "$dir\saves\B.ps2" | Should Be 'old file'
        $incoming = @([IO.Directory]::GetDirectories("$dir\saves", 'incoming-*'))
        $incoming.Count | Should Be 1
        Get-Files $incoming[0] | Should Be '\A.ps2=file|\B.ps2\data=in folder'
    }

    It 'never mixes the files of two different folder memory cards' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2\_pcsx2_superblock" 'super'
        New-TestFile "$dir\memcards\Mcd001.ps2\GAME\slot1" 'new'
        New-TestFile "$dir\memcards\Mcd001.ps2\GAME\slot2" 'only new'
        New-TestFile "$dir\saves\Mcd001.ps2\_pcsx2_superblock" 'super'
        New-TestFile "$dir\saves\Mcd001.ps2\GAME\slot1" 'old'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files "$dir\saves\Mcd001.ps2" | Should Be '\_pcsx2_superblock=super|\GAME\slot1=old'
        $incoming = @([IO.Directory]::GetDirectories("$dir\saves", 'incoming-*'))
        Get-Files $incoming[0] | Should Be '\Mcd001.ps2\_pcsx2_superblock=super|\Mcd001.ps2\GAME\slot1=new|\Mcd001.ps2\GAME\slot2=only new'
    }

    It 'keeps both when the active folder card is only a part of the incoming one' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2\one" '1'
        New-TestFile "$dir\memcards\Mcd001.ps2\two" '2'
        New-TestFile "$dir\saves\Mcd001.ps2\one" '1'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files "$dir\saves\Mcd001.ps2" | Should Be '\one=1'
        $incoming = @([IO.Directory]::GetDirectories("$dir\saves", 'incoming-*'))
        Get-Files $incoming[0] | Should Be '\Mcd001.ps2\one=1|\Mcd001.ps2\two=2'
    }

    It 'returns the incoming folder' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'new'
        New-TestFile "$dir\saves\Mcd001.ps2" 'old'
        $incoming = Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files $incoming | Should Be '\Mcd001.ps2=new'
    }

    It 'changes nothing when the junction is already right, and gives the same files when run twice' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'new'
        New-TestFile "$dir\saves\Mcd001.ps2" 'old'
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        $before = Get-Files "$dir\saves"
        $made = ([IO.DirectoryInfo]"$dir\memcards").CreationTimeUtc
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-Files "$dir\saves" | Should Be $before
        ([IO.DirectoryInfo]"$dir\memcards").CreationTimeUtc | Should Be $made
    }

    It 'replaces only the link when it points somewhere else' {
        $dir = New-TestFolder
        New-TestFile "$dir\elsewhere\Mcd001.ps2" 'theirs'
        New-TestJunction "$dir\memcards" "$dir\elsewhere"
        Join-SaveFolder "$dir\memcards" "$dir\saves"
        Get-TestTarget "$dir\memcards" | Should Be "$dir\saves"
        Get-Files "$dir\elsewhere" | Should Be '\Mcd001.ps2=theirs'
        Get-Files "$dir\saves" | Should Be ''
    }

    It 'loses nothing when a file is locked' {
        foreach ($share in 'None', 'Read') {
            $dir = New-TestFolder
            New-TestFile "$dir\memcards\Mcd001.ps2" 'one'
            New-TestFile "$dir\memcards\Mcd002.ps2" 'two'
            $lock = [IO.File]::Open("$dir\memcards\Mcd002.ps2", 'Open', 'Read', $share)
            try { { Join-SaveFolder "$dir\memcards" "$dir\saves" } | Should Throw }
            finally { $lock.Dispose() }
            $all = (Get-Files "$dir\memcards") + '|' + (Get-Files "$dir\saves")
            $all | Should Match 'Mcd001\.ps2=one'
            $all | Should Match 'Mcd002\.ps2=two'
            $all | Should Not Match '\.tmp='
            Get-TestTarget "$dir\memcards" | Should Be $null
            Join-SaveFolder "$dir\memcards" "$dir\saves"
            Get-Files "$dir\saves" | Should Be '\Mcd001.ps2=one|\Mcd002.ps2=two'
        }
    }

    It 'never deletes a card that is the same file on both sides' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'only copy'
        New-TestJunction "$dir\saves" "$dir\memcards"
        { Join-SaveFolder "$dir\memcards" "$dir\saves" } | Should Throw
        { Join-SaveFolder "$dir\memcards" "$dir\memcards" } | Should Throw
        { Join-SaveFolder "$dir\memcards" "$dir\memcards\sub" } | Should Throw
        Get-Text "$dir\memcards\Mcd001.ps2" | Should Be 'only copy'
    }

    It 'stops at a link inside the folder and leaves its target alone' {
        $dir = New-TestFolder
        New-TestFile "$dir\elsewhere\card" 'theirs'
        New-TestFile "$dir\memcards\Mcd001.ps2" 'one'
        New-TestJunction "$dir\memcards\linked" "$dir\elsewhere"
        { Join-SaveFolder "$dir\memcards" "$dir\saves" } | Should Throw
        Get-Files "$dir\elsewhere" | Should Be '\card=theirs'
        Get-Files "$dir\memcards" | Should Be '\Mcd001.ps2=one'
        Get-TestTarget "$dir\memcards\linked" | Should Be "$dir\elsewhere"
    }
}

Describe 'Saves during setup' {
    Mock Test-Elevated { $false }
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'links both folders of the new install on a first setup' {
        $dir = New-TestFolder
        $request = New-SetupRequest $dir
        (Invoke-Setup $request).ok | Should Be $true
        Get-TestTarget "$($request.packageDirectory)\memcards" | Should Be "$dir\saves\pcsx2\saves"
        Get-TestTarget "$($request.packageDirectory)\sstates" | Should Be "$dir\saves\pcsx2\states"
    }

    It 'copies real folders of the current install and leaves them as they are' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        $current = $request.currentDirectory
        New-TestFile "$current\memcards\Mcd001.ps2" 'card'
        New-TestFile "$current\memcards\Folder.ps2\GAME\data" 'folder card'
        New-TestFile "$current\sstates\game.p2s" 'state'
        $before = Get-Files $current
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files $current | Should Be $before
        Get-TestTarget "$current\memcards" | Should Be $null
        Get-Files "$dir\saves\pcsx2\saves" | Should Be '\Folder.ps2\GAME\data=folder card|\Mcd001.ps2=card'
        Get-Files "$dir\saves\pcsx2\states" | Should Be '\game.p2s=state'
    }

    It 'prefers the card of the current install over one that ships with the new one' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'mine'
        New-TestFile "$($request.packageDirectory)\memcards\Mcd001.ps2" 'shipped'
        (Invoke-Setup $request).ok | Should Be $true
        Get-Text "$dir\saves\pcsx2\saves\Mcd001.ps2" | Should Be 'mine'
        Get-Files "$dir\saves" | Should Match 'incoming-[\d-]+\\Mcd001\.ps2=shipped'
    }

    It 'does not store the same conflict again when setup is repeated' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'theirs'
        New-TestFile "$dir\saves\pcsx2\saves\Mcd001.ps2" 'kept'
        (Invoke-Setup $request).ok | Should Be $true
        $before = Get-Files "$dir\saves"
        $again = Invoke-Setup $request
        $again.ok | Should Be $true
        Get-Files $again.incoming | Should Be '\Mcd001.ps2=theirs'
        Get-Files "$dir\saves" | Should Be $before
        $before | Should Match 'incoming-[\d-]+\\Mcd001\.ps2=theirs'
    }

    It 'copies nothing from a current folder that is a junction' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$dir\saves\pcsx2\saves\Mcd001.ps2" 'card'
        New-TestJunction "$($request.currentDirectory)\memcards" "$dir\saves\pcsx2\saves"
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files "$dir\saves" | Should Be '\pcsx2\saves\Mcd001.ps2=card'
        Get-TestTarget "$($request.currentDirectory)\memcards" | Should Be "$dir\saves\pcsx2\saves"
    }

    It 'copies the cards when the junction leads back into the current install' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\data\cards\Mcd001.ps2" 'card'
        New-TestJunction "$($request.currentDirectory)\memcards" "$($request.currentDirectory)\data\cards"
        (Invoke-Setup $request).ok | Should Be $true
        Get-Files "$dir\saves\pcsx2\saves" | Should Be '\Mcd001.ps2=card'
    }

    It 'refuses when the save folder is a link into the current install' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'card'
        New-TestJunction "$dir\saves\pcsx2\saves" "$($request.currentDirectory)\memcards"
        (Invoke-Setup $request).error | Should Be 'SavesFailed'
        Get-Files "$($request.currentDirectory)\memcards" | Should Be '\Mcd001.ps2=card'
    }

    It 'brings the cards along when the ini names another folder inside the install' {
        foreach ($form in 'my cards', 'my cards\', '.\my cards', '\my cards', '{current}\my cards') {
            $dir = New-TestFolder
            $request = New-UpdateRequest $dir ("[Folders]`r`nMemoryCards = " + $form.Replace('{current}', "$dir\Emulators\pcsx2"))
            New-TestFile "$($request.currentDirectory)\my cards\Mcd001.ps2" 'card'
            (Invoke-Setup $request).ok | Should Be $true
            Get-IniText "$($request.packageDirectory)\inis\PCSX2.ini" 'Folders' 'MemoryCards' | Should Be 'memcards'
            Get-Files "$dir\saves\pcsx2\saves" | Should Be '\Mcd001.ps2=card'
            Get-Files "$($request.currentDirectory)\my cards" | Should Be '\Mcd001.ps2=card'
        }
    }

    It 'uses the folder PCSX2 really used before the default one' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir "[Folders]`r`nMemoryCards = mine"
        New-TestFile "$($request.currentDirectory)\mine\Mcd001.ps2" 'in use'
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'old'
        (Invoke-Setup $request).ok | Should Be $true
        Get-Text "$dir\saves\pcsx2\saves\Mcd001.ps2" | Should Be 'in use'
        Get-Files "$dir\saves" | Should Match 'incoming-[\d-]+\\Mcd001\.ps2=old'
    }

    It 'refuses when the ini keeps cards in the install folder itself' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir "[Folders]`r`nMemoryCards = ."
        $result = Invoke-Setup $request
        $result.error | Should Be 'SavesFailed'
        Get-Files "$dir\saves" | Should Be ''
    }

    It 'leaves a folder outside the install alone' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir "[Folders]`r`nMemoryCards = $dir\outside`r`nSavestates = ..\pcsx2-states"
        New-TestFile "$dir\outside\Mcd001.ps2" 'card'
        (Invoke-Setup $request).ok | Should Be $true
        $ini = "$($request.packageDirectory)\inis\PCSX2.ini"
        Get-IniText $ini 'Folders' 'MemoryCards' | Should Be "$dir\outside"
        Get-IniText $ini 'Folders' 'Savestates' | Should Be '..\pcsx2-states'
        Get-Files "$dir\outside" | Should Be '\Mcd001.ps2=card'
    }

    It 'gives SavesFailed for a locked card and keeps the current install whole' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir 'x = 1'
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'card'
        $before = Get-Files $request.currentDirectory
        $lock = [IO.File]::Open("$($request.currentDirectory)\memcards\Mcd001.ps2", 'Open', 'ReadWrite', 'ReadWrite')
        try { $result = Invoke-Setup $request } finally { $lock.Dispose() }
        $result.ok | Should Be $false
        $result.error | Should Be 'SavesFailed'
        Get-Files "$($result.backup)\inis" | Should Be '\PCSX2.ini=x = 1'
        Get-Files $request.currentDirectory | Should Be $before
        Get-Files "$dir\saves" | Should Be ''
    }
}

Describe 'Reported conflicts' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'names the memcards folder when both conflict, else the one that does, else null' {
        foreach ($case in 'both', 'states', 'none') {
            $dir = New-TestFolder
            $request = New-UpdateRequest $dir ''
            New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'new card'
            New-TestFile "$($request.currentDirectory)\sstates\a.p2s" 'new state'
            if ($case -eq 'both') { New-TestFile "$dir\saves\pcsx2\saves\Mcd001.ps2" 'old card' }
            if ($case -ne 'none') { New-TestFile "$dir\saves\pcsx2\states\a.p2s" 'old state' }
            $result = Invoke-Setup $request
            $result.ok | Should Be $true
            if ($case -eq 'both') { Get-Files $result.incoming | Should Be '\Mcd001.ps2=new card' }
            elseif ($case -eq 'states') { Get-Files $result.incoming | Should Be '\a.p2s=new state' }
            else { $result.incoming | Should Be $null }
        }
    }
}

Describe 'A run that was killed' {
    AfterAll { Remove-TestFolder $script:testRoot }

    # Runs the real copy in a child process that kills itself halfway through the file with the given ending.
    function Invoke-KilledCopy([string]$Source, [string]$SaveFolder, [string]$Ending) {
        $code = @"
. '$script:repository\prototype\Invoke-Engine.ps1'
`$real = `${function:Copy-VerifiedFile}
function Copy-VerifiedFile([string]`$Source, [string]`$Target) {
    if (-not `$Source.EndsWith('$Ending')) { & `$real `$Source `$Target; return }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName(`$Target))
    [IO.File]::WriteAllText(`$Target, 'trunc')
    [Diagnostics.Process]::GetCurrentProcess().Kill()
}
Copy-SaveFolder '$Source' '$SaveFolder'
"@
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded | Out-Null
        $LASTEXITCODE | Should Not Be 0
    }

    function New-KillCase {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        foreach ($name in 'a', 'b', 'c') { New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2\$name" "full $name" }
        return $request
    }
    $whole = '\Mcd001.ps2\a=full a|\Mcd001.ps2\b=full b|\Mcd001.ps2\c=full c'

    It 'never shows a half copied folder card, and the next run is complete' {
        $request = New-KillCase
        $saves = "$($request.engineRoot)\saves\pcsx2\saves"
        Invoke-KilledCopy "$($request.currentDirectory)\memcards" $saves '\b'
        Get-Files $saves | Should Match '^\\\.retro-engine-copy-[0-9a-f]{8}\\a=full a\|\\\.retro-engine-copy-[0-9a-f]{8}\\b=trunc$'
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        $result.incoming | Should Be $null
        Get-Files $saves | Should Be $whole
        Get-Files "$($request.currentDirectory)\memcards" | Should Be $whole
    }

    It 'does the same for a single file and for a card on its way to incoming' {
        $dir = New-TestFolder
        New-TestFile "$dir\from\Mcd001.ps2" 'new'
        Invoke-KilledCopy "$dir\from" "$dir\saves" 'Mcd001.ps2'
        Get-Files "$dir\saves" | Should Match '^\\\.retro-engine-copy-[0-9a-f]{8}=trunc$'
        $null = Copy-SaveFolder "$dir\from" "$dir\saves"
        Get-Files "$dir\saves" | Should Be '\Mcd001.ps2=new'

        $request = New-KillCase
        $saves = "$($request.engineRoot)\saves\pcsx2\saves"
        New-TestFile "$saves\Mcd001.ps2\a" 'active'
        Invoke-KilledCopy "$($request.currentDirectory)\memcards" $saves '\b'
        @([IO.Directory]::GetDirectories($saves, 'incoming-*')).Count | Should Be 0
        $result = Invoke-Setup $request
        $result.ok | Should Be $true
        Get-Files "$saves\Mcd001.ps2" | Should Be '\a=active'
        Get-Files $result.incoming | Should Be $whole
        @([IO.Directory]::GetFileSystemEntries($saves)).Count | Should Be 2
    }

    It 'is not stopped by a leftover that cannot be removed' {
        $request = New-KillCase
        $saves = "$($request.engineRoot)\saves\pcsx2\saves"
        New-TestFile "$saves\.retro-engine-copy-0123abcd\a" 'part'
        $lock = [IO.File]::Open("$saves\.retro-engine-copy-0123abcd\a", 'Open', 'Read', 'None')
        try { $result = Invoke-Setup $request } finally { $lock.Dispose() }
        $result.ok | Should Be $true
        $result.incoming | Should Be $null
        Get-Files "$saves\Mcd001.ps2" | Should Be $whole.Replace('\Mcd001.ps2', '')
    }

    It 'never deletes through a link that has the name of a leftover' {
        $dir = New-TestFolder
        [void][IO.Directory]::CreateDirectory("$dir\from")
        New-TestFile "$dir\elsewhere\card" 'theirs'
        New-TestJunction "$dir\saves\.retro-engine-copy-0123abcd" "$dir\elsewhere"
        $null = Copy-SaveFolder "$dir\from" "$dir\saves"
        Get-Files "$dir\elsewhere" | Should Be '\card=theirs'
    }

    It 'removes only names that are exactly its own' {
        $dir = New-TestFolder
        [void][IO.Directory]::CreateDirectory("$dir\from")
        $names = '.retro-engine-copy-0123abcg', '.retro-engine-copy-0123abcde', 'x.retro-engine-copy-0123abcd', '.retro-engine-copy-0123abcd.ps2', 'b.0123abcd.tmp'
        foreach ($name in $names) { New-TestFile "$dir\saves\$name" 'theirs' }
        New-TestFile "$dir\saves\.retro-engine-copy-0123abcd" 'ours'
        $null = Copy-SaveFolder "$dir\from" "$dir\saves"
        @([IO.Directory]::GetFiles("$dir\saves")).Count | Should Be $names.Count
        [IO.File]::Exists("$dir\saves\.retro-engine-copy-0123abcd") | Should Be $false
    }
}

# In Pester 3.4 a mock lasts until the end of its Describe, so each of these has its own.
Describe 'A copy that is not identical' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'keeps the source when the copy does not match it' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'one'
        $script:calls = 0
        Mock Get-Sha256 { $script:calls++; "hash $script:calls" }
        { Join-SaveFolder "$dir\memcards" "$dir\saves" } | Should Throw
        Get-Files "$dir\memcards" | Should Be '\Mcd001.ps2=one'
        Get-Files "$dir\saves" | Should Be ''
    }
}

Describe 'No junctions, one folder' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'moves nothing when no junction can be made' {
        $dir = New-TestFolder
        New-TestFile "$dir\memcards\Mcd001.ps2" 'one'
        Mock New-Junction { throw 'not supported here' }
        { Join-SaveFolder "$dir\memcards" "$dir\saves" } | Should Throw
        Get-Files "$dir\memcards" | Should Be '\Mcd001.ps2=one'
        Get-Files "$dir\saves" | Should Be ''
    }
}

Describe 'No junctions, whole setup' {
    AfterAll { Remove-TestFolder $script:testRoot }

    It 'copies nothing when no junction can be made' {
        $dir = New-TestFolder
        $request = New-UpdateRequest $dir ''
        New-TestFile "$($request.currentDirectory)\memcards\Mcd001.ps2" 'card'
        Mock New-Junction { throw 'not supported here' }
        (Invoke-Setup $request).error | Should Be 'SavesFailed'
        Get-Files "$dir\saves" | Should Be ''
        Get-Files "$($request.currentDirectory)\memcards" | Should Be '\Mcd001.ps2=card'
    }
}
