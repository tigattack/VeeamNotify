param(
	[String]$InstallParentPath = 'C:\VeeamScripts'
)

function Write-StatusMessage {
	param(
		[string]$Message,
		[string]$Status = 'Info',
		[string]$JobName = ''
	)

	$prefix = if ($JobName) { "[$JobName] " } else { '' }

	switch ($Status) {
		'Success' { Write-Host -ForegroundColor Green "`n$prefix$Message" }
		'Warning' { Write-Host -ForegroundColor Yellow "`n$prefix$Message" }
		'Error' { Write-Host -ForegroundColor Red "`n$prefix$Message" }
		default { Write-Host "$prefix$Message" }
	}
}

# Function to be used when an error is encountered
function DeploymentError {
	$issues = 'https://github.com/tigattack/VeeamNotify/issues'

	Write-StatusMessage -Status 'Error' -Message "An error occured $($_.ScriptStackTrace.Split("`n")[0]): $($_.Exception.Message)"
	Write-StatusMessage -Message "`nPlease raise an issue at $issues"

	$launchIssuesPrompt_yes = New-Object System.Management.Automation.Host.ChoiceDescription '&Yes', 'Open a new issue'
	$launchIssuesPrompt_no = New-Object System.Management.Automation.Host.ChoiceDescription '&No', 'Do nothing'
	$launchIssuesPrompt_opts = [System.Management.Automation.Host.ChoiceDescription[]]($launchIssuesPrompt_yes, $launchIssuesPrompt_no)
	$launchIssuesPrompt_result = $host.UI.PromptForChoice('Open a new issue', 'Do you wish to open the new issue page in your browser?', $launchIssuesPrompt_opts, -1)

	if ($launchIssuesPrompt_result -eq 0) {
		Start-Process "$issues/new?assignees=tigattack&labels=bug&template=bug_report.yml&title=[BUG]+Veeam%20configuration%20deployment%20error"
	}
	exit 1
}

function Get-VeeamJobPostScript {
	param([Parameter(Mandatory)]$Job)

	if ($Job.Mode -eq 'ManagedByBackupServer') {
		return @{
			Enabled = $Job.ScriptOptions.PostScriptEnabled
			Command = $Job.ScriptOptions.PostCommand
		}
	}

	$options = $Job.GetOptions().JobScriptCommand
	return @{
		Enabled = $options.PostScriptEnabled
		Command = $options.PostScriptCommandLine
	}
}

function Set-VeeamJobPostScript {
	param(
		[Parameter(Mandatory)]$Job,
		[Parameter(Mandatory)][string]$Command
	)

	if ($Job.Mode -eq 'ManagedByBackupServer') {
		$options = Set-VBRJobScriptOptions -JobScriptOptions $Job.ScriptOptions -PostScriptEnabled -PostCommand $Command -ErrorAction Stop
		Set-VBRComputerBackupJob -Job $Job -ScriptOptions $options -ErrorAction Stop | Out-Null
	}
	else {
		$options = $Job.GetOptions()
		$options.JobScriptCommand.PostScriptEnabled = $true
		$options.JobScriptCommand.PostScriptCommandLine = $Command
		Set-VBRJobOptions -Job $Job -Options $options -ErrorAction Stop | Out-Null
	}
}

function Get-SupportedVeeamJob {
	$jobs = @(
		Get-VBRJob -WarningAction SilentlyContinue -ErrorAction Stop | Where-Object { $_.JobType -in 'Backup', 'Replica' }
		Get-VBRComputerBackupJob -Mode ManagedByBackupServer -ErrorAction Stop
	)
	$jobs | Sort-Object -Property Name, Type
}

function Get-VeeamJobTypeLabel {
	param($Job)

	if ($Job.Mode -eq 'ManagedByBackupServer') {
		return 'Agent'
	}

	return $Job.TypeToString
}

function New-PromptChoice {
	param(
		[string]$Label,
		[string]$HelpMessage
	)

	return New-Object System.Management.Automation.Host.ChoiceDescription $Label, $HelpMessage
}

function Show-Prompt {
	param(
		[string]$Title,
		[string]$Message,
		[System.Management.Automation.Host.ChoiceDescription[]]$Choices,
		[int]$DefaultOption = -1
	)

	return $host.UI.PromptForChoice($Title, $Message, $Choices, $DefaultOption)
}

function Test-VeeamNotifyPostScript {
	param(
		[string]$PostScriptCmd,
		[string]$BootstrapPath
	)

	$launcher = '(?:[A-Z]:\\(?:[^\\/:*?"<>|&\r\n]+\\)*)?(?:powershell|pwsh)\.exe'
	$scriptPath = [regex]::Escape($BootstrapPath)
	return $PostScriptCmd -match ('^\s*(?:"{0}"|{0})\s+-NoProfile\s+-ExecutionPolicy\s+Bypass\s+-File\s+(?:"{1}"|{1})\s*$' -f $launcher, $scriptPath)
}

function Update-ExistingPostScript {
	param(
		[Parameter(Mandatory)]$Job,
		[string]$NewPostScriptCmd,
		[string]$CurrentPostScriptCmd,
		[bool]$AskBeforeOverwriting = $true
	)

	Write-StatusMessage -Status 'Warning' -JobName $Job.Name -Message 'Job has an existing post-job script:'
	Write-StatusMessage -Message $CurrentPostScriptCmd

	if ($AskBeforeOverwriting) {
		Write-StatusMessage -Message "`nIf you wish to receive notifications for this job, you must overwrite the existing post-job script."

		$overwriteYes = New-PromptChoice -Label '&Yes' -HelpMessage 'Overwrite the current post-job script.'
		$overwriteNo = New-PromptChoice -Label '&No' -HelpMessage 'Skip configuration of this job, leaving it as-is.'
		$overwriteOptions = @($overwriteYes, $overwriteNo)

		$overwriteResult = Show-Prompt -Title 'Overwrite Job Configuration' -Message 'Do you wish to overwrite the existing post-job script?' -Choices $overwriteOptions -DefaultOption 1

		switch ($overwriteResult) {
			0 { $shouldUpdate = $true }
			1 {
				$shouldUpdate = $false
				Write-StatusMessage -JobName $Job.Name -Message 'Skipping job'
			}
		}
	}
	else {
		$shouldUpdate = $true
	}

	if ($shouldUpdate) {
		try {
			# Check to see if the script has even changed
			if ($CurrentPostScriptCmd -ne $NewPostScriptCmd) {
				# Script is not the same. Update the script command line.
				Set-VeeamJobPostScript -Job $Job -Command $NewPostScriptCmd

				Write-StatusMessage -JobName $Job.Name -Message 'Updated post-job script:'
				Write-StatusMessage -Message "Old: $CurrentPostScriptCmd"
				Write-StatusMessage -Message "New: $NewPostScriptCmd"
				Write-StatusMessage -Status 'Success' -JobName $Job.Name -Message 'Job is now configured for VeeamNotify.'
			}
			else {
				# Script hasn't changed. Notify user of this and continue.
				Write-StatusMessage -Status 'Warning' -JobName $Job.Name -Message 'Job is already configured for VeeamNotify; Skipping.'
			}
		}
		catch {
			DeploymentError
		}
	}
}

function Enable-PostScript {
	param(
		[Parameter(Mandatory)]$Job,
		[string]$NewPostScriptCmd,
		[bool]$AskBeforeEnabling = $true
	)

	if ($AskBeforeEnabling) {
		$setNewYes = New-PromptChoice -Label '&Yes' -HelpMessage 'Configure this job to send notifications.'
		$setNewNo = New-PromptChoice -Label '&No' -HelpMessage 'Skip configuration of this job, leaving it as-is.'
		$setNewOptions = @($setNewYes, $setNewNo)

		$setNewMessage = 'Do you wish to receive notifications for this job?'
		$setNewResult = Show-Prompt -Title "Configure Job: $($Job.Name) ($(Get-VeeamJobTypeLabel -Job $Job))" -Message $setNewMessage -Choices $setNewOptions

		switch ($setNewResult) {
			0 { $shouldEnable = $true }
			1 {
				$shouldEnable = $false
				Write-StatusMessage -JobName $Job.Name -Message 'Skipping job'
			}
		}
	}
	else {
		$shouldEnable = $true
	}

	if ($shouldEnable) {
		try {
			Set-VeeamJobPostScript -Job $Job -Command $NewPostScriptCmd

			Write-StatusMessage -Status 'Success' -JobName $Job.Name -Message 'Job is now configured for VeeamNotify.'
		}
		catch {
			DeploymentError
		}
	}
}

function Set-BackupJobPostScript {
	param(
		[Parameter(Mandatory)]$Job,
		[string]$PowerShellExePath,
		[string]$BootstrapPath,
		[bool]$AskBeforeConfiguring = $true
	)

	$newPostScriptCmd = '"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}"' -f $PowerShellExePath, $BootstrapPath

	$postScript = Get-VeeamJobPostScript -Job $Job
	$postScriptEnabled = $postScript.Enabled
	$postScriptCmd = $postScript.Command

	if ($postScriptEnabled -and $postScriptCmd -eq $NewPostScriptCmd) {
		Write-StatusMessage -Status 'Warning' -JobName $Job.Name -Message 'Job is already configured for VeeamNotify; Skipping.'
		return
	}

	if ($postScriptCmd -and -not (Test-VeeamNotifyPostScript -PostScriptCmd $postScriptCmd -BootstrapPath $BootstrapPath)) {
		if (-not $AskBeforeConfiguring -or -not $postScriptEnabled) {
			Write-StatusMessage -Status 'Warning' -JobName $Job.Name -Message 'Leaving the unrelated post-job script unchanged.'
			return
		}
		return Update-ExistingPostScript -Job $Job -NewPostScriptCmd $NewPostScriptCmd -CurrentPostScriptCmd $postScriptCmd
	}

	if ($postScriptEnabled -and $postScriptCmd) {
		return Update-ExistingPostScript -Job $Job -NewPostScriptCmd $NewPostScriptCmd -CurrentPostScriptCmd $postScriptCmd -AskBeforeOverwriting $false
	}

	return Enable-PostScript -Job $Job -NewPostScriptCmd $NewPostScriptCmd -AskBeforeEnabling $AskBeforeConfiguring
}

function Show-JobSelectionMenu {
	param([array]$Jobs)

	$jobMenu = @{}
	$menuIndex = 1

	Write-StatusMessage -Message "`nAvailable jobs:"
	foreach ($job in $Jobs) {
		Write-StatusMessage -Message "$menuIndex. $($job.Name) ($(Get-VeeamJobTypeLabel -Job $job))"
		$jobMenu.Add($menuIndex, $job)
		$menuIndex++
	}

	Write-StatusMessage -Message "`n0. Exit job configuration"

	return $jobMenu
}

function Get-JobSelection {
	param([hashtable]$JobMenu)

	do {
		$selection = Read-Host "`nEnter the job number to configure (0 to exit)"

		if ($selection -eq '0') {
			return $null
		}

		$intSelection = 0
		if ([int]::TryParse($selection, [ref]$intSelection) -and $JobMenu.ContainsKey($intSelection)) {
			return $JobMenu[$intSelection]
		}

		Write-StatusMessage -Status 'Error' -Message 'Invalid selection. Please enter a valid job number.'
	} while ($true)
}

# Consolidated configuration function
function Start-JobConfiguration {
	param(
		[array]$Jobs,
		[string]$PowerShellExePath,
		[string]$BootstrapPath,
		[ValidateSet('All', 'Interactive', 'None')]
		[string]$Mode = 'Interactive'
	)

	switch ($Mode) {
		'All' {
			foreach ($job in $Jobs) {
				Set-BackupJobPostScript -Job $job -PowerShellExePath $PowerShellExePath -BootstrapPath $BootstrapPath -AskBeforeConfiguring $false
			}
		}
		'Interactive' {
			$jobMenu = Show-JobSelectionMenu -Jobs $Jobs
			do {
				$selectedJob = Get-JobSelection -JobMenu $jobMenu
				if ($null -eq $selectedJob) { break }

				Set-BackupJobPostScript -Job $selectedJob -PowerShellExePath $PowerShellExePath -BootstrapPath $BootstrapPath
			} while ($true)
		}
		'None' {
			Write-StatusMessage -Status 'Warning' -Message 'Skipping VeeamNotify configuration deployment for all jobs.'
		}
	}
}

# Main script execution starts here

Write-StatusMessage -Message "Importing Veeam module and discovering supported jobs, please wait...`n"

try {
	Import-Module Veeam.Backup.PowerShell -DisableNameChecking -ErrorAction Stop
}
catch {
	throw "Could not load Veeam.Backup.PowerShell in PowerShell $($PSVersionTable.PSVersion). Run deployment in Windows PowerShell 5.1 for VBR 12 or the PowerShell 7 version required by VBR 13. Module error: $($_.Exception.Message)"
}

$powershellExe = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell.exe' } else { 'pwsh.exe' }
$powershellExePath = Join-Path -Path $PSHOME -ChildPath $powershellExe
$bootstrapPath = Join-Path -Path $InstallParentPath -ChildPath 'VeeamNotify\Bootstrap.ps1'

try {
	$backupJobs = @(Get-SupportedVeeamJob)
}
catch {
	DeploymentError
}

# Make sure we found some jobs
if ($backupJobs.Count -eq 0) {
	Write-StatusMessage -Status 'Warning' -Message 'No supported jobs found; Exiting.'
	Start-Sleep 10
	exit
}
else {
	Write-StatusMessage -Message "Found $($backupJobs.count) supported jobs:"
	$backupJobs | Format-Table -Property Name, @{Name = 'Type'; Expression = { Get-VeeamJobTypeLabel -Job $_ } } -AutoSize
}

# Query config backup
$backupYes = New-PromptChoice -Label '&Yes' -HelpMessage 'Create a Veeam configuration backup.'
$backupNo = New-PromptChoice -Label '&No' -HelpMessage 'Do not create a Veeam configuration backup.'
$backupOptions = @($backupYes, $backupNo)
$backupMessage = "This script can create a Veeam configuration backup for you before making any changes.`nDo you want to create a backup now?"
$backupResult = Show-Prompt -Title 'Veeam Configuration Backup' -Message $backupMessage -Choices $backupOptions -DefaultOption 0

if ($backupResult -eq 0) {
	# Run backup
	Write-StatusMessage -Message "`nCreating backup, please wait..."
	$backupExecution = Start-VBRConfigurationBackupJob
	if ($backupExecution.Result -ne 'Failed') {
		Write-StatusMessage -Status 'Success' -Message 'Backup completed successfully.'
	}
	else {
		$continueYes = New-PromptChoice -Label '&Yes' -HelpMessage 'Continue anyway.'
		$continueNo = New-PromptChoice -Label '&No' -HelpMessage 'Exit now.'
		$continueOptions = @($continueYes, $continueNo)
		$continueResult = Show-Prompt -Title 'Backup Failed' -Message 'Do you want to continue anyway?' -Choices $continueOptions

		if ($continueResult -eq 1) {
			Write-StatusMessage -Message 'Exiting.'
			Start-Sleep 10
			exit
		}
		else {
			Write-StatusMessage -Status 'Warning' -Message 'Continuing anyway.'
		}
	}
}

# Query configure all or selected jobs
$modeInteractive = New-PromptChoice -Label '&Interactive' -HelpMessage 'Choose jobs to configure one by one.'
$modeAll = New-PromptChoice -Label '&All' -HelpMessage 'Configure all supported jobs except those with unrelated post-job scripts.'
$modeNone = New-PromptChoice -Label '&None' -HelpMessage 'Do not configure any jobs.'
$modeOptions = @($modeInteractive, $modeAll, $modeNone)
$modeMessage = 'How would you like to configure your jobs?'
$modeResult = Show-Prompt -Title 'Configuration Mode' -Message $modeMessage -Choices $modeOptions -DefaultOption 0

switch ($modeResult) {
	0 { Start-JobConfiguration -Jobs $backupJobs -PowerShellExePath $powershellExePath -BootstrapPath $bootstrapPath -Mode 'Interactive' }
	1 { Start-JobConfiguration -Jobs $backupJobs -PowerShellExePath $powershellExePath -BootstrapPath $bootstrapPath -Mode 'All' }
	2 { Start-JobConfiguration -Jobs $backupJobs -PowerShellExePath $powershellExePath -BootstrapPath $bootstrapPath -Mode 'None' }
}

if ($MyInvocation.ScriptName -notlike '*Installer.ps1') {
	Write-StatusMessage -Status 'Success' -Message "`nFinished. Exiting."
	Start-Sleep 10
}

exit
