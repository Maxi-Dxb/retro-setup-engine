# EmuDeck's PCSX2 setup, cut down and changed for Prototype on 2026-12-24 (see README.md).
# License: GPL-3.0 (see LICENSE). Needs prototype/SafeFiles.ps1 and prototype/Invoke-Engine.ps1.

$script:PCSX2QT_settings = "$PSScriptRoot\..\..\configs\PCSX2\inis"

# EmuDeck's scale for each output resolution.
function PCSX2QT_setResolution([string]$File, [string]$Resolution) {
	switch ($Resolution) {
		'720P' { $multiplier = 2 }
		'1080P' { $multiplier = 3 }
		'1440P' { $multiplier = 4 }
		'4K' { $multiplier = 6 }
		default { throw "Unknown resolution $Resolution" }
	}
	Set-IniValue $File 'EmuCore/GS' 'upscale_multiplier' $multiplier
}

# Points PCSX2 at the shared bios folder and the games, and keeps the user's other game folders.
function PCSX2QT_setEmulationFolder([string]$File, [string]$Bios, [string]$Games) {
	Set-IniValue $File 'Folders' 'Bios' $Bios

	$default = 'C:\Emulation\roms\ps2'
	$folders = @(Get-IniValues $File 'GameList' 'RecursivePaths')
	$present = @($folders | Where-Object { $_.Replace('/', '\').TrimEnd('\') -eq $Games }).Count -gt 0
	if (-not $present) { Add-IniValue $File 'GameList' 'RecursivePaths' $Games }
	if ($Games -ne $default) { Remove-IniValue $File 'GameList' 'RecursivePaths' $default }
}

# SDL's old names for the face buttons. PCSX2 now goes by position, which is the same on every controller.
function PCSX2QT_renameButtons([string]$File) {
	$names = @{ A = 'FaceSouth'; B = 'FaceEast'; X = 'FaceWest'; Y = 'FaceNorth' }
	$lines = Read-IniLines $File
	foreach ($entry in @(ConvertFrom-IniLines $lines | Where-Object { $_.Key })) {
		$line = $lines[$entry.Index]
		$start = $line.IndexOf('=') + 1
		$value = [regex]::Replace($line.Substring($start), '(?<!\w)(SDL-\d+/)([ABXY])(?!\w)', {
				param($match)
				$match.Groups[1].Value + $names[$match.Groups[2].Value]
			})
		$lines[$entry.Index] = $line.Substring(0, $start) + $value
	}
	Write-IniLines $File $lines
}

function PCSX2QT_setHotkeys([string]$File) {
	$hotkeys = [ordered]@{
		ShutdownVM        = 'SDL-0/Back & SDL-0/Start'
		SaveStateToSlot   = 'SDL-0/Back & SDL-0/RightShoulder'
		LoadStateFromSlot = 'SDL-0/Back & SDL-0/LeftShoulder'
	}
	foreach ($name in $hotkeys.Keys) {
		# A hotkey may have several lines, and all of them work.
		if (@(Get-IniValues $File 'Hotkeys' $name) -notcontains $hotkeys[$name]) { Set-IniValue $File 'Hotkeys' $name $hotkeys[$name] }
	}
	# Back + B restarted the game without asking.
	Remove-IniValue $File 'Hotkeys' 'ResetVM'
}

# The folder a [Folders] value means, worked out as PCSX2 does it.
function PCSX2QT_getFolder([string]$File, [string]$Key, [string]$Default, [string]$Root) {
	$value = [string]@(Get-IniValues $File 'Folders' $Key)[0]
	if (-not $value) { $value = $Default }
	if ($value -notmatch '^([A-Za-z]:[\\/]|[\\/]{2})') { $value = "$Root\$value" }
	return Get-FullPath $value
}

# The two save folders: ini key, name in the PCSX2 folder, name in the shared saves.
function PCSX2QT_getSaveFolders {
	[pscustomobject]@{ Key = 'MemoryCards'; Name = 'memcards'; Shared = 'saves' }
	[pscustomobject]@{ Key = 'Savestates'; Name = 'sstates'; Shared = 'states' }
}

function PCSX2QT_setSettings($Request) {
	$package = Get-FullPath $Request.packageDirectory
	$file = "$package\inis\PCSX2.ini"
	if (-not [IO.File]::Exists("$package\pcsx2-qt.exe")) { throw 'pcsx2-qt.exe is missing' }
	if (-not [IO.File]::Exists("$package\portable.ini")) { [IO.File]::WriteAllText("$package\portable.ini", '') }

	if ($Request.currentDirectory -and [IO.File]::Exists("$($Request.currentDirectory)\inis\PCSX2.ini")) {
		$current = Get-FullPath $Request.currentDirectory
		Copy-SettingsFolder "$current\inis" "$package\inis"
		# The links are at the default names. A folder of the user's outside the install stays in use.
		foreach ($folder in PCSX2QT_getSaveFolders) {
			$used = PCSX2QT_getFolder $file $folder.Key $folder.Name $current
			if ((Test-PathInside $used $current) -or (Test-PathInside $used $package)) { Set-IniValue $file 'Folders' $folder.Key $folder.Name }
		}
	}
	else {
		Copy-SettingsFolder $script:PCSX2QT_settings "$package\inis"
		PCSX2QT_setResolution $file $Request.resolution
	}

	PCSX2QT_setEmulationFolder $file "$(Get-FullPath $Request.engineRoot)\bios" "$(Get-FullPath $Request.gamesRoot)\roms\ps2"
	# Another version number makes PCSX2 ask to reset everything.
	Set-IniValue $file 'UI' 'SettingsVersion' '1'
	Set-IniValue $file 'UI' 'SetupWizardIncomplete' 'false'
	Set-IniValue $file 'UI' 'StartFullscreen' 'true'
	Set-IniValue $file 'UI' 'ConfirmShutdown' 'false'
	Set-IniValue $file 'EmuCore' 'SaveStateOnShutdown' 'false'
	PCSX2QT_renameButtons $file
	PCSX2QT_setHotkeys $file
}

# The real folders of the current install that hold saves, the one in use first. The caller deletes that
# install later, so a folder the user picked inside it counts too.
function PCSX2QT_getCurrentSaves($Request, $Folder) {
	if (-not $Request.currentDirectory) { return }
	$current = Get-FullPath $Request.currentDirectory
	$paths = @("$current\$($Folder.Name)")
	if ([IO.File]::Exists("$current\inis\PCSX2.ini")) {
		$used = PCSX2QT_getFolder "$current\inis\PCSX2.ini" $Folder.Key $Folder.Name $current
		if ($used -eq $current) { throw "$($Folder.Key) is the PCSX2 folder itself" }
		if ((Test-PathInside $used $current) -and $used -ne $paths[0]) { $paths = @($used) + $paths }
	}
	foreach ($path in $paths) {
		if (-not [IO.Directory]::Exists($path)) { continue }
		# A link needs no copy, unless it leads back into the install.
		if (Test-FolderLink $path) {
			$path = Get-LinkTarget $path
			if (-not (Test-PathInside $path $current) -or -not [IO.Directory]::Exists($path)) { continue }
		}
		$path
	}
}

function PCSX2QT_setupSaves($Request) {
	$package = Get-FullPath $Request.packageDirectory
	$jobs = @(foreach ($folder in PCSX2QT_getSaveFolders) {
			[pscustomobject]@{
				Link   = "$package\$($folder.Name)"
				Shared = "$(Get-FullPath $Request.engineRoot)\saves\pcsx2\$($folder.Shared)"
				From   = @(PCSX2QT_getCurrentSaves $Request $folder)
			}
		})
	foreach ($job in $jobs) { Assert-Junction $job.Link $job.Shared }
	# The current install stays complete, because the caller may still go back to it.
	foreach ($job in $jobs) { foreach ($source in $job.From) { $null = Copy-SaveFolder $source $job.Shared } }
	Write-EngineProgress $Request.progressPath 'saves' 80
	foreach ($job in $jobs) { Join-SaveFolder $job.Link $job.Shared }
}

# Sets up the PCSX2 in packageDirectory. Returns the result object and nothing else.
function Invoke-Pcsx2Setup($Request) {
	$ErrorActionPreference = 'Stop'
	$backup = $null
	$failure = 'BackupFailed'
	try {
		Write-EngineProgress $Request.progressPath 'backup' 10
		$backup = Backup-Settings $Request.currentDirectory "$(Get-FullPath $Request.engineRoot)\Backups"

		$failure = 'SettingsFailed'
		Write-EngineProgress $Request.progressPath 'settings' 30
		$null = PCSX2QT_setSettings $Request

		$failure = 'SavesFailed'
		Write-EngineProgress $Request.progressPath 'saves' 60
		$null = PCSX2QT_setupSaves $Request

		Write-EngineProgress $Request.progressPath 'done' 100
		return New-EngineResult -Ok $true -Executable 'pcsx2-qt.exe' -Backup $backup
	}
	catch {
		[Console]::Error.WriteLine("${failure}: $($_.Exception.Message)")
		return New-EngineResult -Backup $backup -ErrorCode $failure
	}
}
