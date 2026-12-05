Describe 'Installer.ps1' {
	BeforeAll {
		$repoRoot = Split-Path -Path $PSScriptRoot -Parent
		$installerPath = Join-Path $repoRoot 'Installer.ps1'
		$fixtureArchive = Join-Path $TestDrive 'checkout.zip'
		$fixtureBranch = 'pester-' + [guid]::NewGuid().ToString('N')
		$api = 'https://api.github.com/repos/tigattack/VeeamNotify'
		$files = @(git -C $repoRoot ls-tree -r --name-only HEAD -- Bootstrap.ps1 AlertSender.ps1 config resources)
		if ($LASTEXITCODE -ne 0 -or $files.Count -eq 0) {
			throw 'Could not list installer fixture files from HEAD.'
		}
		foreach ($requiredFile in 'Bootstrap.ps1', 'AlertSender.ps1', 'resources/version.txt') {
			$files | Should -Contain $requiredFile
		}
		git -C $repoRoot archive --format=zip "--output=$fixtureArchive" '--prefix=tigattack-VeeamNotify-2100906/' HEAD -- $files
		if ($LASTEXITCODE -ne 0) {
			throw 'Could not build installer fixture archive from HEAD.'
		}
	}

	It 'installs a GitHub zipball without renaming a nearby matching directory' {
		$installDir = New-Item -Path (Join-Path $TestDrive 'branch install') -ItemType Directory
		$decoy = New-Item -Path (Join-Path $installDir.FullName 'aaa-VeeamNotify-decoy') -ItemType Directory
		$marker = Join-Path $decoy.FullName 'marker'
		Set-Content -LiteralPath $marker -Value 'keep me'
		Mock Invoke-RestMethod { throw "Unexpected API request: $Uri" }
		Mock Invoke-WebRequest {
			[string]$Uri | Should -BeExactly "$api/zipball/refs/heads/$fixtureBranch"
			Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
		}

		& $installerPath -Branch $fixtureBranch -InstallParentPath $installDir.FullName -NonInteractive
		$LASTEXITCODE | Should -Be 0
		Should -Invoke Invoke-RestMethod -Exactly -Times 0
		Should -Invoke Invoke-WebRequest -Exactly -Times 1
		$projectDir = Join-Path $installDir.FullName 'VeeamNotify'
		foreach ($file in $files) {
			Join-Path $projectDir $file | Should -Exist
		}
		Get-Content -LiteralPath $marker | Should -BeExactly 'keep me'
		@(Get-ChildItem -LiteralPath $installDir.FullName).Count | Should -Be 2
	}

	It 'installs <Tag> with -<Selector> <Value> without querying branches' -ForEach @(
		@{ Selector = 'Latest'; Value = 'Release'; Tag = 'v1.0'; Prerelease = $false }
		@{ Selector = 'Version'; Value = 'v1.1.0-rc.1'; Tag = 'v1.1.0-rc.1'; Prerelease = $true }
	) {
		$installDir = Join-Path $TestDrive "release $Tag"
		$releaseUrl = 'https://example.invalid/stable.zip'
		Mock Invoke-RestMethod {
			switch ([string]$Uri) {
				"$api/releases" { return @{ tag_name = $Tag; prerelease = $Prerelease; assets = @(@{ browser_download_url = 'https://example.invalid/checksums.txt' }, @{ browser_download_url = $releaseUrl }) } }
				default { throw "Unexpected API request: $Uri" }
			}
		}
		Mock Invoke-WebRequest {
			[string]$Uri | Should -BeExactly $releaseUrl
			Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
		}

		$source = @{ $Selector = $Value }
		& $installerPath @source -InstallParentPath $installDir -NonInteractive

		$LASTEXITCODE | Should -Be 0
		Should -Invoke Invoke-RestMethod -Exactly -Times 1 -Scope It -ParameterFilter { [string]$Uri -eq "$api/releases" }
		Should -Invoke Invoke-RestMethod -Exactly -Times 0 -ParameterFilter { [string]$Uri -eq "$api/branches" }
		Join-Path $installDir 'VeeamNotify/Bootstrap.ps1' | Should -Exist
	}

	It 'throws when no stable release is published' {
		Mock Invoke-RestMethod { return @() }

		{ & $installerPath -Latest Release -InstallParentPath (Join-Path $TestDrive 'missing release') -NonInteractive } |
			Should -Throw 'No published release of the requested type is available.'
	}

	It 'preserves the original release lookup failure' {
		Mock Invoke-RestMethod { throw [System.Net.WebException]::new('Could not resolve GitHub') }

		{ & $installerPath -Latest Release -InstallParentPath (Join-Path $TestDrive 'failed lookup') -NonInteractive } |
			Should -Throw -ExceptionType ([System.Net.WebException]) -ExpectedMessage 'Could not resolve GitHub'
	}

	It 'rejects an archive with top-level files and cleans its workspace' {
		$installDir = Join-Path $TestDrive 'malformed install'
		$malformed = Join-Path $TestDrive 'malformed.zip'
		Compress-Archive -LiteralPath (Join-Path $repoRoot 'Bootstrap.ps1'), (Join-Path $repoRoot 'AlertSender.ps1') -DestinationPath $malformed
		Mock Invoke-WebRequest { Copy-Item -LiteralPath $malformed -Destination $OutFile }

		{ & $installerPath -Branch $fixtureBranch -InstallParentPath $installDir -NonInteractive } | Should -Throw '*exactly one top-level directory*'
		@(Get-ChildItem -LiteralPath $installDir -Force).Count | Should -Be 0
	}
}
