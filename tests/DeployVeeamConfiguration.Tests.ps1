Describe 'VeeamNotify post-job configuration' {
	BeforeAll {
		$path = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'resources/DeployVeeamConfiguration.ps1'
		$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
		foreach ($statement in $ast.EndBlock.Statements) {
			if ($statement -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
				. ([scriptblock]::Create($statement.Extent.Text))
			}
		}

		$bootstrapPath = 'C:\Veeam Scripts\VeeamNotify\Bootstrap.ps1'
		$powerShellExePath = 'C:\Program Files\PowerShell\7\pwsh.exe'
		$newCommand = '"C:\Program Files\PowerShell\7\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -File "C:\Veeam Scripts\VeeamNotify\Bootstrap.ps1"'

		function Set-VBRJobOptions { [CmdletBinding()] param($Job, $Options) }
		function Set-VBRJobScriptOptions { [CmdletBinding()] param($JobScriptOptions, [switch]$PostScriptEnabled, $PostCommand) }
		function Set-VBRComputerBackupJob { [CmdletBinding()] param($Job, $ScriptOptions) }
		function Get-VBRJob { [CmdletBinding()] param() }
		function Get-VBRComputerBackupJob { [CmdletBinding()] param($Mode) }
	}

	BeforeEach {
		Mock Set-VBRJobOptions {}
		$job = [pscustomobject]@{
			Name    = 'Test job'
			Options = [pscustomobject]@{
				JobScriptCommand = [pscustomobject]@{
					PostScriptEnabled     = $true
					PostScriptCommandLine = ''
				}
			}
		}
		$job | Add-Member -MemberType ScriptMethod -Name GetOptions -Value { $this.Options }
	}

	It 'migrates <Launcher> to the selected shell' -ForEach @(
		@{ Launcher = 'powershell.exe' }
		@{ Launcher = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' }
		@{ Launcher = '"C:\Program Files\PowerShell\7\pwsh.exe"' }
	) {
		$job.Options.JobScriptCommand.PostScriptCommandLine = "$Launcher -NoProfile -ExecutionPolicy Bypass -File $bootstrapPath"

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptCommandLine | Should -BeExactly $newCommand
		Should -Invoke -CommandName Set-VBRJobOptions -Times 1 -Exactly
	}

	It 'leaves <Command> untouched in All mode' -ForEach @(
		@{ Command = 'C:\Scripts\Custom.cmd' }
		@{ Command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Other\VeeamNotify\Bootstrap.ps1' }
		@{ Command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Veeam Scripts\VeeamNotify\Bootstrap.ps1" -JobId custom' }
	) {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $Command

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptCommandLine | Should -BeExactly $Command
		Should -Invoke -CommandName Set-VBRJobOptions -Times 0 -Exactly
	}

	It 'does not rewrite the current enabled hook' {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $newCommand

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		Should -Invoke -CommandName Set-VBRJobOptions -Times 0 -Exactly
	}

	It 'writes a Windows PowerShell hook for a job without a script' {
		$job.Options.JobScriptCommand.PostScriptEnabled = $false
		$desktopExe = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'

		Set-BackupJobPostScript -Job $job -PowerShellExePath $desktopExe -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptCommandLine | Should -BeExactly ('"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}"' -f $desktopExe, $bootstrapPath)
		$job.Options.JobScriptCommand.PostScriptEnabled | Should -BeTrue
		Should -Invoke -CommandName Set-VBRJobOptions -Times 1 -Exactly
	}

	It 'enables the current hook if it is disabled' {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $newCommand
		$job.Options.JobScriptCommand.PostScriptEnabled = $false

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptEnabled | Should -BeTrue
		Should -Invoke -CommandName Set-VBRJobOptions -Times 1 -Exactly
	}

	Context 'Native Agent jobs' {
		BeforeEach {
			$agentJob = [pscustomobject]@{
				Name          = 'Test Agent job'
				Mode          = 'ManagedByBackupServer'
				ScriptOptions = [pscustomobject]@{
					PostScriptEnabled = $false
					PostCommand       = ''
				}
			}
			$updatedOptions = [pscustomobject]@{ PostScriptEnabled = $true; PostCommand = $newCommand }
			Mock Set-VBRJobScriptOptions { $updatedOptions }
			Mock Set-VBRComputerBackupJob {}
		}

		It '<Scenario> an Agent hook' -ForEach @(
			@{ Scenario = 'Creates'; Enabled = $false; ExistingCommand = '' }
			@{ Scenario = 'Migrates'; Enabled = $true; ExistingCommand = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Veeam Scripts\VeeamNotify\Bootstrap.ps1"' }
			@{ Scenario = 'Re-enables'; Enabled = $false; ExistingCommand = 'current' }
		) {
			$agentJob.ScriptOptions.PostScriptEnabled = $Enabled
			$agentJob.ScriptOptions.PostCommand = if ($ExistingCommand -eq 'current') { $newCommand } else { $ExistingCommand }

			Set-BackupJobPostScript -Job $agentJob -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

			Should -Invoke -CommandName Set-VBRJobScriptOptions -Times 1 -Exactly -ParameterFilter {
				$JobScriptOptions -eq $agentJob.ScriptOptions -and $PostScriptEnabled -and $PostCommand -ceq $newCommand
			}
			Should -Invoke -CommandName Set-VBRComputerBackupJob -Times 1 -Exactly -ParameterFilter {
				$Job -eq $agentJob -and $ScriptOptions -eq $updatedOptions
			}
			Should -Invoke -CommandName Set-VBRJobOptions -Times 0 -Exactly
		}

		It 'leaves <Scenario> Agent hooks untouched in All mode' -ForEach @(
			@{ Scenario = 'current'; Enabled = $true }
			@{ Scenario = 'disabled unrelated'; Enabled = $false }
			@{ Scenario = 'enabled unrelated'; Enabled = $true }
		) {
			$agentJob.ScriptOptions.PostScriptEnabled = $Enabled
			$agentJob.ScriptOptions.PostCommand = if ($Scenario -eq 'current') { $newCommand } else { 'C:\Scripts\Custom.cmd' }

			Set-BackupJobPostScript -Job $agentJob -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

			Should -Invoke -CommandName Set-VBRJobScriptOptions -Times 0 -Exactly
			Should -Invoke -CommandName Set-VBRComputerBackupJob -Times 0 -Exactly
			Should -Invoke -CommandName Set-VBRJobOptions -Times 0 -Exactly
		}

		It '<Scenario> an interactive overwrite of an unrelated Agent hook' -ForEach @(
			@{ Scenario = 'Declines'; Choice = 1; Writes = 0 }
			@{ Scenario = 'Confirms'; Choice = 0; Writes = 1 }
		) {
			$agentJob.ScriptOptions.PostScriptEnabled = $true
			$agentJob.ScriptOptions.PostCommand = 'C:\Scripts\Custom.cmd'
			Mock Show-Prompt { $Choice }

			Set-BackupJobPostScript -Job $agentJob -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath

			Should -Invoke -CommandName Show-Prompt -Times 1 -Exactly -ParameterFilter {
				$Title -eq 'Overwrite Job Configuration' -and $DefaultOption -eq 1
			}
			Should -Invoke -CommandName Set-VBRJobScriptOptions -Times $Writes -Exactly
			Should -Invoke -CommandName Set-VBRComputerBackupJob -Times $Writes -Exactly
		}

		It 'routes an Agent script-options failure to DeploymentError without updating the job' {
			Mock Set-VBRJobScriptOptions { throw 'Cannot set Agent script options' }
			Mock DeploymentError { throw 'DeploymentError invoked' }

			{
				Set-BackupJobPostScript -Job $agentJob -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false
			} | Should -Throw -ExpectedMessage 'DeploymentError invoked'

			Should -Invoke -CommandName Set-VBRJobScriptOptions -Times 1 -Exactly
			Should -Invoke -CommandName Set-VBRComputerBackupJob -Times 0 -Exactly
		}
	}

	It 'discovers backup, replica, and server-managed Agent jobs only' {
		Mock Get-VBRJob {
			[pscustomobject]@{ Name = 'Backup'; JobType = 'Backup' }
			[pscustomobject]@{ Name = 'Replica'; JobType = 'Replica' }
			[pscustomobject]@{ Name = 'Unsupported'; JobType = 'BackupCopy' }
		}
		Mock Get-VBRComputerBackupJob {
			@(
				[pscustomobject]@{ Name = 'Server Agent'; Mode = 'ManagedByBackupServer' }
				[pscustomobject]@{ Name = 'Client Agent'; Mode = 'ManagedByAgent' }
			) | Where-Object { -not $Mode -or $_.Mode -eq $Mode }
		}

		$jobs = @(Get-SupportedVeeamJob)

		$jobs.Count | Should -Be 3
		$jobs.Name | Should -Contain 'Backup'
		$jobs.Name | Should -Contain 'Replica'
		$jobs.Name | Should -Contain 'Server Agent'
		Should -Invoke -CommandName Get-VBRComputerBackupJob -Times 1 -Exactly -ParameterFilter { $Mode -eq 'ManagedByBackupServer' }
	}

	It 'routes job discovery failure to DeploymentError' {
		$discovery = $ast.EndBlock.Statements | Where-Object {
			$_ -is [System.Management.Automation.Language.TryStatementAst] -and
			$_.Body.Extent.Text -match '\$backupJobs\s*=\s*@\(Get-SupportedVeeamJob\)'
		}
		@($discovery).Count | Should -Be 1

		Mock Get-VBRJob {}
		Mock Get-VBRComputerBackupJob { throw 'Cannot discover Agent jobs' }
		Mock DeploymentError { throw 'DeploymentError invoked' }

		{ & ([scriptblock]::Create($discovery.Extent.Text)) } | Should -Throw -ExpectedMessage 'DeploymentError invoked'
		Should -Invoke -CommandName Get-VBRComputerBackupJob -Times 1 -Exactly
	}
}
