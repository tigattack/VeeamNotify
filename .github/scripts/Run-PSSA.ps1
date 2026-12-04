param (
	[array]$Files
)

$ErrorActionPreference = 'Stop'
$failed = $false
$settings = Import-PowerShellDataFile "$PSScriptRoot/pssa-settings.psd1"
$casingSettings = @{
	IncludeRules = @('PSUseCorrectCasing')
	Rules = @{ PSUseCorrectCasing = $settings.Rules.PSUseCorrectCasing }
}
# Invoke-ScriptAnalyzer can crash while checking casing: https://github.com/PowerShell/PSScriptAnalyzer/issues/1708
# Remove this workaround once https://github.com/PowerShell/PSScriptAnalyzer/pull/2206 ships in the pinned version and hosted lint passes with the rule enabled.
$settings.Rules.PSUseCorrectCasing = @{ Enable = $false }

foreach ($file in $Files) {
	$path = Resolve-Path -LiteralPath $file -Relative
	$annotationPath = $path.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A').Replace(':', '%3A').Replace(',', '%2C')
	$source = Get-Content -LiteralPath $file -Raw
	if ($source -and (Invoke-Formatter -ScriptDefinition $source -Settings $casingSettings) -cne $source) {
		Write-Output "::error file=${annotationPath}::PowerShell command or parameter casing differs from Invoke-Formatter."
		$failed = $true
	}

	foreach ($issue in (Invoke-ScriptAnalyzer -Path $file -Settings $settings)) {
		# The hosted lint runner does not have the Veeam assemblies.
		if ($issue.Severity -eq 'Information' -and $issue.RuleName -eq 'TypeNotFound' -and
			$issue.ScriptName -eq 'VBRSessionInfo.psm1' -and $issue.Message -like "*'Veeam.Backup.Core.CBackupSession'*") {
			continue
		}

		$level = 'warning'
		if ($issue.Severity -in 'Error', 'ParseError', 'Warning') {
			$level = 'error'
			$failed = $true
		}
		$message = "$($issue.RuleName) - $($issue.Message)".Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
		$location = "file=$annotationPath"
		if ($issue.Line -gt 0) {
			$location += ",line=$($issue.Line),col=$($issue.Column)"
		}
		Write-Output "::${level} ${location}::$message"
	}
}

if ($failed) {
	exit 1
}
