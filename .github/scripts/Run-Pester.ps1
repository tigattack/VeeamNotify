param ([switch]$Smoke)

Install-Module Pester -RequiredVersion 5.9.0 -Repository PSGallery -Scope CurrentUser -Force
Import-Module Pester -RequiredVersion 5.9.0

if ($Smoke) {
	Invoke-Pester -CI -Path ./tests/InstallerRelease.Smoke.ps1
}
else {
	Invoke-Pester -Configuration (& ./tests/PesterPreference.ps1)
}
