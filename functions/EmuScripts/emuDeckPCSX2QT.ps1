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
function PCSX2QT_setEmulationFolder([string]$File, [string]$Bios, [string]$Games, [bool]$Shipped) {
	Set-IniValue $File 'Folders' 'Bios' $Bios

	$folders = @(Get-IniValues $File 'GameList' 'RecursivePaths')
	$present = @($folders | Where-Object { $_.Replace('/', '\').TrimEnd('\') -eq $Games }).Count -gt 0
	if (-not $present) { Add-IniValue $File 'GameList' 'RecursivePaths' $Games }
	# EmuDeck's own folder is in the shipped file only. In the user's list it is the user's choice.
	$default = 'C:\Emulation\roms\ps2'
	if ($Shipped -and $Games -ne $default) { Remove-IniValue $File 'GameList' 'RecursivePaths' $default }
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
		if (@(Get-IniValues $File 'Hotkeys' $name) -notcontains $hotkeys[$name]) { Add-IniValue $File 'Hotkeys' $name $hotkeys[$name] }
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

# Where the current install keeps its other data, as paths below it: the default folder of each kind,
# and the folder the ini names when that is inside the install too.
function PCSX2QT_getDataFolders($Request, [string[]]$Keys) {
	if (-not $Request.currentDirectory) { return }
	$defaults = @{
		GameSettings = 'gamesettings'; InputProfiles = 'inputprofiles'; Cheats = 'cheats'; Patches = 'patches'
		Textures = 'textures'; Covers = 'covers'; Snapshots = 'snaps'; Videos = 'videos'
	}
	$current = Get-FullPath $Request.currentDirectory
	foreach ($key in $Keys) {
		"\$($defaults[$key])"
		if (-not [IO.File]::Exists("$current\inis\PCSX2.ini")) { continue }
		$used = PCSX2QT_getFolder "$current\inis\PCSX2.ini" $key $defaults[$key] $current
		if ($used -eq $current) { throw "$key is the PCSX2 folder itself" }
		if ((Test-PathInside $used $current) -and $used -ne "$current\$($defaults[$key])") { $used.Substring($current.Length) }
	}
}

# The values the launcher needs, whatever file they go into.
function PCSX2QT_setNeededValues([string]$File, $Request, [bool]$Shipped) {
	PCSX2QT_setEmulationFolder $File "$(Get-FullPath $Request.engineRoot)\bios" "$(Get-FullPath $Request.gamesRoot)\roms\ps2" $Shipped
	# Another version number makes PCSX2 ask to reset everything.
	Set-IniValue $File 'UI' 'SettingsVersion' '1'
	Set-IniValue $File 'UI' 'SetupWizardIncomplete' 'false'
	Set-IniValue $File 'UI' 'StartFullscreen' 'true'
	Set-IniValue $File 'UI' 'ConfirmShutdown' 'false'
	Set-IniValue $File 'EmuCore' 'SaveStateOnShutdown' 'false'
	PCSX2QT_renameButtons $File
	PCSX2QT_setHotkeys $File
}

function PCSX2QT_setSettings($Request) {
	$package = Get-FullPath $Request.packageDirectory
	$file = "$package\inis\PCSX2.ini"
	if (-not [IO.File]::Exists("$package\pcsx2-qt.exe")) { throw 'pcsx2-qt.exe is missing' }
	if (-not [IO.File]::Exists("$package\portable.ini")) { [IO.File]::WriteAllText("$package\portable.ini", '') }

	if ($Request.currentDirectory) {
		$folders = @(PCSX2QT_getDataFolders $Request 'GameSettings', 'InputProfiles', 'Cheats', 'Patches', 'Textures', 'Covers', 'Snapshots', 'Videos')
		Copy-UserFolders (Get-FullPath $Request.currentDirectory) $package $folders $Request.progressPath 30 55
	}

	$shipped = -not $Request.currentDirectory -or -not [IO.File]::Exists("$($Request.currentDirectory)\inis\PCSX2.ini")
	if (-not $shipped) {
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

	PCSX2QT_setNeededValues $file $Request $shipped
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

# Adds the folders with conflicting saves to the list of their ini key, also when a later step fails.
function PCSX2QT_setupSaves($Request, $Conflicts) {
	$package = Get-FullPath $Request.packageDirectory
	$jobs = @(foreach ($folder in PCSX2QT_getSaveFolders) {
			[pscustomobject]@{
				Key    = $folder.Key
				Link   = "$package\$($folder.Name)"
				Shared = "$(Get-FullPath $Request.engineRoot)\saves\pcsx2\$($folder.Shared)"
				From   = @(PCSX2QT_getCurrentSaves $Request $folder)
			}
		})
	foreach ($job in $jobs) { Assert-Junction $job.Link $job.Shared }
	# The current install stays complete, because the caller may still go back to it.
	foreach ($job in $jobs) {
		foreach ($source in $job.From) {
			$incoming = (Copy-SaveFolder $source $job.Shared).Incoming
			if ($incoming) { $Conflicts[$job.Key].Add($incoming) }
		}
	}
	Write-EngineProgress $Request.progressPath 'saves' 80
	foreach ($job in $jobs) {
		$incoming = Join-SaveFolder $job.Link $job.Shared
		if ($incoming) { $Conflicts[$job.Key].Add($incoming) }
	}
}

function PCSX2QT_firstConflict($Conflicts) {
	return @($Conflicts.MemoryCards) + @($Conflicts.Savestates) | Select-Object -First 1
}

# Sets up the PCSX2 in packageDirectory. Returns the result object and nothing else.
function Invoke-Pcsx2Setup($Request) {
	$ErrorActionPreference = 'Stop'
	$backup = $null
	$conflicts = @{ MemoryCards = New-Object 'Collections.Generic.List[string]'; Savestates = New-Object 'Collections.Generic.List[string]' }
	$failure = 'BackupFailed'
	try {
		Write-EngineProgress $Request.progressPath 'backup' 10
		if ($Request.currentDirectory) {
			$folders = @('\inis') + @(PCSX2QT_getDataFolders $Request 'GameSettings', 'InputProfiles')
			$backup = Backup-Settings (Get-FullPath $Request.currentDirectory) "$(Get-FullPath $Request.engineRoot)\Backups" $folders
		}

		$failure = 'SettingsFailed'
		Write-EngineProgress $Request.progressPath 'settings' 30
		$null = PCSX2QT_setSettings $Request

		$failure = 'SavesFailed'
		Write-EngineProgress $Request.progressPath 'saves' 60
		$null = PCSX2QT_setupSaves $Request $conflicts

		Write-EngineProgress $Request.progressPath 'done' 100
		return New-EngineResult -Ok $true -Executable 'pcsx2-qt.exe' -Backup $backup -Incoming (PCSX2QT_firstConflict $conflicts)
	}
	catch {
		[Console]::Error.WriteLine("${failure}: $($_.Exception.Message)")
		return New-EngineResult -Backup $backup -Incoming (PCSX2QT_firstConflict $conflicts) -ErrorCode $failure
	}
}

# What a reset must not lose, or saves and games would seem to vanish: where the folders are, which card is in
# which slot, the chosen BIOS and the user's game folders. The bios folder is the engine's.
function PCSX2QT_keepUserPlaces([string]$Old, [string]$File) {
	Copy-IniSection $Old $File 'Folders' 'Bios'
	Copy-IniSection $Old $File 'MemoryCards'
	Copy-IniSection $Old $File 'Filenames'
	foreach ($key in 'RecursivePaths', 'Paths') {
		foreach ($folder in @(Get-IniValues $Old 'GameList' $key)) {
			$path = $folder.Replace('/', '\').TrimEnd('\')
			if (-not $path -or $path -match '[\x00-\x1F\uFFFD]') { continue }
			$present = @(Get-IniValues $File 'GameList' $key | Where-Object { $_.Replace('/', '\').TrimEnd('\') -eq $path }).Count -gt 0
			if (-not $present) { Add-IniValue $File 'GameList' $key $folder }
		}
	}
}

# Builds the new PCSX2.ini beside the old one and swaps it in when it is finished.
function PCSX2QT_resetSettings($Request, [string]$File) {
	$folder = [IO.Path]::GetDirectoryName($File)
	$new = "$folder\$script:unfinishedIni"
	[void][IO.Directory]::CreateDirectory($folder)
	try {
		# A killed run can leave one behind. Deleted and not overwritten, because it could be a link.
		if ([IO.File]::Exists($new)) {
			[IO.File]::SetAttributes($new, 'Normal')
			[IO.File]::Delete($new)
		}
		[IO.File]::Copy("$script:PCSX2QT_settings\PCSX2.ini", $new, $false)
		[IO.File]::SetAttributes($new, 'Normal')
		PCSX2QT_setResolution $new $Request.resolution
		PCSX2QT_setNeededValues $new $Request $true
		if ([IO.File]::Exists($File)) { PCSX2QT_keepUserPlaces $File $new }
		Move-OverFile $new $File
	}
	finally { [IO.File]::Delete($new) }
}

# Throws when the ini is reached through a link below the engine folder: it could be the user's own PCSX2.
function PCSX2QT_assertNoLink([string]$Root, [string]$File) {
	$link = Find-Link $Root ([IO.Path]::GetDirectoryName($File).Substring($Root.Length))
	if ($link) { throw "$Root$link is a link" }
	if (Test-FileLink $File) { throw "$File is a link" }
}

# The folders setup backs up. A damaged ini can name an impossible folder, which must not stop a reset.
function PCSX2QT_getResetBackupFolders($Request) {
	try { $folders = @(PCSX2QT_getDataFolders $Request 'GameSettings', 'InputProfiles') }
	catch {
		[Console]::Error.WriteLine("Only the default folders are backed up: $($_.Exception.Message)")
		$folders = @('\gamesettings', '\inputprofiles')
	}
	return @('\inis') + $folders
}

# Gives the PCSX2 in currentDirectory the shipped settings, in place. Writes only the backup and PCSX2.ini.
# Returns the result object and nothing else.
function Invoke-Pcsx2Reset($Request) {
	$ErrorActionPreference = 'Stop'
	$backup = $null
	$failure = 'SettingsFailed'
	try {
		$current = Get-FullPath $Request.currentDirectory
		$root = Get-FullPath $Request.engineRoot
		$file = "$current\inis\PCSX2.ini"
		Write-EngineProgress $Request.progressPath 'backup' 10
		PCSX2QT_assertNoLink $root $file
		# Checked first, so that every try with a locked file does not add a backup.
		Assert-Replaceable $file

		$failure = 'BackupFailed'
		$backup = Backup-Settings $current "$root\Backups" (PCSX2QT_getResetBackupFolders $Request)

		$failure = 'SettingsFailed'
		Write-EngineProgress $Request.progressPath 'settings' 50
		$null = PCSX2QT_resetSettings $Request $file

		Write-EngineProgress $Request.progressPath 'done' 100
		return New-EngineResult -Ok $true -Executable 'pcsx2-qt.exe' -Backup $backup
	}
	catch {
		[Console]::Error.WriteLine("${failure}: $($_.Exception.Message)")
		return New-EngineResult -Backup $backup -ErrorCode $failure
	}
}
