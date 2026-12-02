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
	}

	BeforeEach {
		Mock Set-VeeamJobOptions {}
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
		Should -Invoke -CommandName Set-VeeamJobOptions -Times 1 -Exactly
	}

	It 'leaves <Command> untouched in All mode' -ForEach @(
		@{ Command = 'C:\Scripts\Custom.cmd' }
		@{ Command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Other\VeeamNotify\Bootstrap.ps1' }
		@{ Command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Veeam Scripts\VeeamNotify\Bootstrap.ps1" -JobId custom' }
	) {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $Command

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptCommandLine | Should -BeExactly $Command
		Should -Invoke -CommandName Set-VeeamJobOptions -Times 0 -Exactly
	}

	It 'does not rewrite the current enabled hook' {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $newCommand

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		Should -Invoke -CommandName Set-VeeamJobOptions -Times 0 -Exactly
	}

	It 'writes a Windows PowerShell hook for a job without a script' {
		$job.Options.JobScriptCommand.PostScriptEnabled = $false
		$desktopExe = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'

		Set-BackupJobPostScript -Job $job -PowerShellExePath $desktopExe -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptCommandLine | Should -BeExactly ('"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}"' -f $desktopExe, $bootstrapPath)
		$job.Options.JobScriptCommand.PostScriptEnabled | Should -BeTrue
		Should -Invoke -CommandName Set-VeeamJobOptions -Times 1 -Exactly
	}

	It 'enables the current hook if it is disabled' {
		$job.Options.JobScriptCommand.PostScriptCommandLine = $newCommand
		$job.Options.JobScriptCommand.PostScriptEnabled = $false

		Set-BackupJobPostScript -Job $job -PowerShellExePath $powerShellExePath -BootstrapPath $bootstrapPath -AskBeforeConfiguring $false

		$job.Options.JobScriptCommand.PostScriptEnabled | Should -BeTrue
		Should -Invoke -CommandName Set-VeeamJobOptions -Times 1 -Exactly
	}
}
