$PCSX2QT_configFile="$emusPath\PCSX2-Qt\inis\PCSX2.ini"

function PCSX2QT_init(){
	setMSG "PCSX2 - Configuration"
	$destination="$emusPath\PCSX2-Qt"
	New-Item "$emusPath\PCSX2-Qt\portable.ini" -ErrorAction SilentlyContinue

	copyFromTo "$PSScriptRoot\..\..\configs\PCSX2" $destination

	PCSX2QT_setEmulationFolder
	PCSX2QT_setupSaves
	PCSX2QT_setResolution $pcsx2Resolution

}
function PCSX2QT_update(){
	Write-Outpute-Output "NYI"
}
function PCSX2QT_setEmulationFolder(){
	sedFile $PCSX2QT_configFile "C:\Emulation" "$emulationPath"
}
function PCSX2QT_setupSaves(){
	#Saves
	setMSG "PCSX2 - Saves Links"
	#memcards
	$simLinkPath = "$emusPath\PCSX2-Qt\memcards"
	$emuSavePath = "$emulationPath\saves\pcsx2\saves"
	createSaveLink $simLinkPath $emuSavePath

	#States
	$simLinkPath = "$emusPath\PCSX2-Qt\sstates"
	$emuSavePath = "$emulationPath\saves\pcsx2\states"
	createSaveLink $simLinkPath $emuSavePath
	#cloud_sync_save_hash "$savesPath\pcsx2"
}
function PCSX2QT_setResolution($resolution){
	switch ( $resolution )
	{
		"720P" { $multiplier = 2 }
		"1080P" { $multiplier = 3    }
		"1440P" { $multiplier = 4   }
		"4K" { $multiplier = 6 }
		default { $multiplier = 2 }
	}

	setConfig "upscale_multiplier" $multiplier "$PCSX2QT_configFile"
}
function PCSX2QT_setupStorage(){
	Write-Output "NYI"
}
function PCSX2QT_wipe(){
	Write-Output "NYI"
}
function PCSX2QT_uninstall(){
	Remove-Item -path "$emusPath\PCSX2-Qt" -recurse -force
	if($?){
		Write-Output "true"
	}
}
function PCSX2QT_migrate(){
	Write-Output "NYI"
}
function PCSX2QT_setABXYstyle(){
	Write-Output "NYI"
}
function PCSX2QT_wideScreenOn(){
	Write-Output "NYI"
}
function PCSX2QT_wideScreenOff(){
	Write-Output "NYI"
}
function PCSX2QT_bezelOn(){
	Write-Output "NYI"
}
function PCSX2QT_bezelOff(){
	Write-Output "NYI"
}
function PCSX2QT_finalize(){
	Write-Output "NYI"
}
function PCSX2QT_IsInstalled(){
	if(Test-Path -Path "$emusPath\PCSX2-Qt\pcsx2-qtx64.exe"){
		Write-Output "true"
	}else{
		Write-Output "false"
	}
}
function PCSX2QT_resetConfig(){
	PCSX2QT_init
	if($?){
		Write-Output "true"
	}
}

function PCSX2QT_retroAchievementsHardCoreOn(){
	setConfig 'ChallengeMode' 'true' "$PCSX2QT_configFile"
}
function PCSX2QT_retroAchievementsHardCoreOff(){
	setConfig 'ChallengeMode' 'false' "$PCSX2QT_configFile"
}
