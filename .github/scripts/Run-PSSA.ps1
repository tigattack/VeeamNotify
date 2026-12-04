param (
	[array]$Files
)

$ErrorActionPreference = 'Stop'
$failed = $false

foreach ($file in $Files) {
	$path = Resolve-Path -LiteralPath $file -Relative
	$annotationPath = $path.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A').Replace(':', '%3A').Replace(',', '%2C')
	foreach ($issue in (Invoke-ScriptAnalyzer -Path $file -Settings "$PSScriptRoot/pssa-settings.psd1")) {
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
