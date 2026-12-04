BeforeAll {
	$path = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'Installer.ps1'
	$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
	foreach ($statement in $ast.EndBlock.Statements) {
		if ($statement -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
			$statement.Name -in 'Get-VeeamDeploymentShell', 'Invoke-DeploymentTool', 'YesNoPrompt') {
			. ([scriptblock]::Create($statement.Extent.Text))
		}
	}
}

Describe 'Installer deployment shell selection' {
	BeforeEach {
		$previousSystemRoot = $env:SystemRoot
		$previousProgramFiles = $env:ProgramFiles
		$env:SystemRoot = $TestDrive
		$env:ProgramFiles = $TestDrive
		Mock Get-Command {} -ParameterFilter { $Name -eq 'pwsh.exe' -and $CommandType -eq 'Application' }
	}

	AfterEach {
		$env:SystemRoot = $previousSystemRoot
		$env:ProgramFiles = $previousProgramFiles
	}

	It 'selects Windows PowerShell for VBR 12 even with multiple copies of that major' {
		Mock Get-Module {
			@(
				[pscustomobject]@{ Version = [version]'12.1' }
				[pscustomobject]@{ Version = [version]'12.3' }
			)
		} -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }
		$expected = Join-Path $TestDrive 'System32/WindowsPowerShell/v1.0/powershell.exe'
		$null = New-Item -Path $expected -ItemType File -Force

		Get-VeeamDeploymentShell | Should -BeExactly $expected
		Should -Invoke Get-Command -Times 0 -Exactly -ParameterFilter { $Name -eq 'pwsh.exe' }
	}

	It 'selects the first PowerShell 7 application on PATH for VBR <Version>' -ForEach @(
		@{ Version = '13.0' }
		@{ Version = '14.0' }
	) {
		Mock Get-Module { [pscustomobject]@{ Version = [version]$Version } } -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }
		$expected = Join-Path $TestDrive 'custom/pwsh.exe'
		$null = New-Item -Path $expected -ItemType File -Force
		Mock Get-Command {
			[pscustomobject]@{ Path = $expected }
			[pscustomobject]@{ Path = (Join-Path $TestDrive 'other/pwsh.exe') }
		} -ParameterFilter { $Name -eq 'pwsh.exe' -and $CommandType -eq 'Application' }

		Get-VeeamDeploymentShell | Should -BeExactly $expected
	}

	It 'falls back to the PowerShell 7 executable under Program Files for VBR 13' {
		Mock Get-Module { [pscustomobject]@{ Version = [version]'13.0' } } -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }
		$expected = Join-Path $TestDrive 'PowerShell/7/pwsh.exe'
		$null = New-Item -Path $expected -ItemType File -Force

		Get-VeeamDeploymentShell | Should -BeExactly $expected
	}

	It 'reads the manifest when Windows PowerShell reports VBR 13 as version 0.0' {
		$manifestPath = Join-Path $TestDrive 'Veeam.Backup.PowerShell.psd1'
		Set-Content -LiteralPath $manifestPath -Value "@{ ModuleVersion = '13.0.2.29'; PowerShellVersion = '7.0' }"
		Mock Get-Module { [pscustomobject]@{ Version = [version]'0.0'; Path = $manifestPath } } -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }
		$expected = Join-Path $TestDrive 'PowerShell/7/pwsh.exe'
		$null = New-Item -Path $expected -ItemType File -Force

		Get-VeeamDeploymentShell | Should -BeExactly $expected
	}

	It 'rejects <Scenario> module metadata' -ForEach @(
		@{ Scenario = 'missing'; Versions = @() }
		@{ Scenario = 'ambiguous'; Versions = @('12.0', '13.0') }
		@{ Scenario = 'unsupported'; Versions = @('11.0') }
	) {
		Mock Get-Module {
			foreach ($version in $Versions) {
				[pscustomobject]@{ Version = [version]$version }
			}
		} -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }

		{ Get-VeeamDeploymentShell } | Should -Throw '*single supported Veeam PowerShell module version*'
	}

	It 'rejects a directory where the Windows PowerShell executable should be' {
		Mock Get-Module { [pscustomobject]@{ Version = [version]'12.0' } } -ParameterFilter { $ListAvailable -and $Name -eq 'Veeam.Backup.PowerShell' }
		$env:SystemRoot = Join-Path $TestDrive 'invalid-root'
		$path = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
		$null = [System.IO.Directory]::CreateDirectory($path)

		{ Get-VeeamDeploymentShell } | Should -Throw '*requires Windows PowerShell 5.1*'
	}
}

Describe 'Installer deployment launch' {
	BeforeEach {
		$installParent = Join-Path $TestDrive 'Veeam Scripts'
		$shellPath = Join-Path $TestDrive 'PowerShell 7/pwsh.exe'
		Mock YesNoPrompt { $true }
		Mock Get-VeeamDeploymentShell { $shellPath }
		Mock Write-Host {}
	}

	It 'quotes the script and install paths and waits in the existing console' {
		Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
		$scriptPath = Join-Path $installParent 'VeeamNotify/resources/DeployVeeamConfiguration.ps1'
		$expectedArguments = '-NoProfile -File "{0}" -InstallParentPath "{1}"' -f $scriptPath, $installParent

		Invoke-DeploymentTool -InstallParentPath $installParent -Project 'VeeamNotify'

		Should -Invoke Start-Process -Exactly -Times 1 -ParameterFilter {
			$FilePath -eq $shellPath -and $ArgumentList.Count -eq 1 -and $ArgumentList[0] -ceq $expectedArguments -and
			$NoNewWindow -and $Wait -and $PassThru
		}
	}

	It 'reports a nonzero deployment exit code' {
		Mock Start-Process { [pscustomobject]@{ ExitCode = 7 } }

		{ Invoke-DeploymentTool -InstallParentPath $installParent -Project 'VeeamNotify' } | Should -Throw '*deployment failed (exit code 7)*'
	}
}
