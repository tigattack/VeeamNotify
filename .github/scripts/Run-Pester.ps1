param ([switch]$Smoke)

$PesterVersion = '5.9.2'
Install-Module Pester -RequiredVersion $PesterVersion -Repository PSGallery -Scope CurrentUser -Force
Import-Module Pester -RequiredVersion $PesterVersion

if ($Smoke) {
	Invoke-Pester -CI -Path ./tests/InstallerRelease.Smoke.ps1
}
else {
	Invoke-Pester -Configuration (& ./tests/PesterPreference.ps1)
}
