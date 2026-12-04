Describe 'Installer published releases' {
	BeforeAll {
		$installerPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'Installer.ps1'
	}

	It 'installs <Source> from GitHub' -ForEach @(
		@{ Source = 'v1.1.1'; SourceParams = @{ Version = 'v1.1.1' } }
		@{ Source = 'the latest stable release'; SourceParams = @{ Latest = 'Release' } }
	) {
		$installDir = New-Item -Path (Join-Path $TestDrive 'install') -ItemType Directory
		& $installerPath @SourceParams -InstallParentPath $installDir.FullName -NonInteractive
		foreach ($file in 'Bootstrap.ps1', 'AlertSender.ps1', 'resources/version.txt') {
			Join-Path $installDir.FullName "VeeamNotify/$file" | Should -Exist
		}
	}
}
