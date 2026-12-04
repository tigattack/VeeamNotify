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
		Mock Invoke-RestMethod {
			switch ([string]$Uri) {
				"$api/releases" { return @() }
				"$api/branches" { return [pscustomobject]@{ name = $fixtureBranch } }
				default { throw "Unexpected API request: $Uri" }
			}
		}
		Mock Invoke-WebRequest {
			[string]$Uri | Should -BeExactly "$api/zipball/$fixtureBranch"
			Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
		}

		& $installerPath -Branch $fixtureBranch -InstallParentPath $installDir.FullName -NonInteractive
		$LASTEXITCODE | Should -Be 0
		Should -Invoke Invoke-WebRequest -Exactly -Times 1
		$projectDir = Join-Path $installDir.FullName 'VeeamNotify'
		foreach ($file in $files) {
			Join-Path $projectDir $file | Should -Exist
		}
		Get-Content -LiteralPath $marker | Should -BeExactly 'keep me'
		@(Get-ChildItem -LiteralPath $installDir.FullName).Count | Should -Be 2
	}

	It 'queries releases once when installing the latest stable release' {
		$installDir = Join-Path $TestDrive 'release install'
		$releaseUrl = 'https://example.invalid/stable.zip'
		Mock Invoke-RestMethod {
			switch ([string]$Uri) {
				"$api/releases" { return @{ tag_name = 'v1.0'; prerelease = $false; assets = @(@{ browser_download_url = $releaseUrl }) } }
				"$api/branches" { return @() }
				default { throw "Unexpected API request: $Uri" }
			}
		}
		Mock Invoke-WebRequest {
			[string]$Uri | Should -BeExactly $releaseUrl
			Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
		}

		& $installerPath -Latest Release -InstallParentPath $installDir -NonInteractive

		$LASTEXITCODE | Should -Be 0
		Should -Invoke Invoke-RestMethod -Exactly -Times 1 -ParameterFilter { [string]$Uri -eq "$api/releases" }
		Join-Path $installDir 'VeeamNotify/Bootstrap.ps1' | Should -Exist
	}

	It 'rejects an archive with top-level files and cleans its workspace' {
		$installDir = Join-Path $TestDrive 'malformed install'
		$malformed = Join-Path $TestDrive 'malformed.zip'
		Compress-Archive -LiteralPath (Join-Path $repoRoot 'Bootstrap.ps1'), (Join-Path $repoRoot 'AlertSender.ps1') -DestinationPath $malformed
		Mock Invoke-RestMethod { [pscustomobject]@{ name = $fixtureBranch } }
		Mock Invoke-WebRequest { Copy-Item -LiteralPath $malformed -Destination $OutFile }

		{ & $installerPath -Branch $fixtureBranch -InstallParentPath $installDir -NonInteractive } | Should -Throw '*exactly one top-level directory*'
		@(Get-ChildItem -LiteralPath $installDir -Force).Count | Should -Be 0
	}
}
