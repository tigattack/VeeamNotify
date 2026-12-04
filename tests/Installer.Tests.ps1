Describe 'Installer.ps1' {
	BeforeAll {
		$repoRoot = Split-Path -Path $PSScriptRoot -Parent
		$installerPath = Join-Path $repoRoot 'Installer.ps1'
		$installDir = New-Item -Path (Join-Path $TestDrive 'install') -ItemType Directory
		$fixtureArchive = Join-Path $TestDrive 'checkout.zip'
		$fixtureBranch = 'pester-' + [guid]::NewGuid().ToString('N')
		$files = @(git -C $repoRoot ls-tree -r --name-only HEAD -- Bootstrap.ps1 AlertSender.ps1 config resources)
		if ($LASTEXITCODE -ne 0 -or $files.Count -eq 0) {
			throw 'Could not list installer fixture files from HEAD.'
		}
		foreach ($requiredFile in 'Bootstrap.ps1', 'AlertSender.ps1', 'resources/version.txt') {
			$files | Should -Contain $requiredFile
		}
		# shortcut: match the installer's expected ZIP root; add a GitHub-style root fixture when testing the timestamp-based fallback.
		git -C $repoRoot archive --format=zip "--output=$fixtureArchive" "--prefix=VeeamNotify-$fixtureBranch/" HEAD -- $files
		if ($LASTEXITCODE -ne 0) {
			throw 'Could not build installer fixture archive from HEAD.'
		}
	}

	It 'installs the checkout snapshot from a mocked GitHub branch' {
		$api = 'https://api.github.com/repos/tigattack/VeeamNotify'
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
	}
}
