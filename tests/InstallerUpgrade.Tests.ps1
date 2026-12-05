Describe 'Installer upgrade' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
	BeforeAll {
		$repoRoot = Split-Path $PSScriptRoot -Parent
		$installer = Join-Path $repoRoot 'Installer.ps1'
		$oldVersion = 'v1.0.0'
		$newVersion = 'v2.0.0'
		$release = New-Item -Path (Join-Path $TestDrive "VeeamNotify-$newVersion") -ItemType Directory
		Copy-Item -LiteralPath (Join-Path $repoRoot 'config'), (Join-Path $repoRoot 'resources') -Destination $release.FullName -Recurse
		Copy-Item -LiteralPath (Join-Path $repoRoot 'Bootstrap.ps1'), (Join-Path $repoRoot 'AlertSender.ps1') -Destination $release.FullName
		Set-Content -LiteralPath (Join-Path $release.FullName 'resources/version.txt') -Value $newVersion
		$archive = Join-Path $TestDrive 'release.zip'
		Compress-Archive -LiteralPath $release.FullName -DestinationPath $archive
	}

	BeforeEach {
		$installParent = Join-Path $TestDrive "install parent $([guid]::NewGuid().ToString('N').Substring(0, 8))"
		$live = Join-Path $installParent 'VeeamNotify'
		$config = Join-Path $live 'config/conf.json'
		$versionFile = Join-Path $live 'resources/version.txt'
		$log = Join-Path $live 'log/old.log'
		$null = New-Item -Path $config, $versionFile, $log -ItemType File -Force
		[IO.File]::WriteAllText($config, "`r`n" + [IO.File]::ReadAllText((Join-Path $repoRoot 'config/conf.example.json')), [Text.Encoding]::UTF8)
		Set-Content -LiteralPath $versionFile -Value $oldVersion
		Set-Content -LiteralPath $log -Value 'historical log'
		$priorBackup = New-Item -Path (Join-Path $installParent 'VeeamNotify.backup-previous') -ItemType Directory
		$priorMarker = Join-Path $priorBackup.FullName 'marker'
		Set-Content -LiteralPath $priorMarker -Value 'keep this backup'
		Mock Invoke-RestMethod {
			if ([string]$Uri -like '*/branches') { throw 'Upgrade must not query branches.' }
			@{ tag_name = $newVersion; prerelease = $false; assets = @(@{ browser_download_url = 'https://example.invalid/release.zip' }) }
		}
		Mock Invoke-WebRequest { Copy-Item -LiteralPath $archive -Destination $OutFile }
		Mock Start-Process { throw 'Upgrade must not start Veeam deployment.' }
		Mock Read-Host { throw 'Upgrade must not prompt for configuration.' }
	}

	AfterEach {
		Should -Invoke Start-Process -Exactly -Times 0
		Should -Invoke Read-Host -Exactly -Times 0
		@(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.stage-*').Count | Should -Be 0
		Get-Content -LiteralPath $priorMarker | Should -BeExactly 'keep this backup'
	}

	It 'upgrades in place, preserves configuration bytes and retains the previous tree' {
		$originalHash = (Get-FileHash -LiteralPath $config).Hash
		$configDir = Split-Path -LiteralPath $config
		$dirAcl = Get-Acl -LiteralPath $configDir
		$users = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
		$inheritedRead = [Security.AccessControl.FileSystemAccessRule]::new($users, 'Read', 'ObjectInherit', 'InheritOnly', 'Allow')
		$dirAcl.AddAccessRule($inheritedRead)
		Set-Acl -LiteralPath $configDir -AclObject $dirAcl
		$acl = Get-Acl -LiteralPath $config
		@($acl.GetAccessRules($false, $true, [Security.Principal.SecurityIdentifier]) | Where-Object IdentityReference -eq $users).Count | Should -BeGreaterThan 0
		$everyone = [Security.Principal.SecurityIdentifier]::new('S-1-1-0')
		$denyExecute = [Security.AccessControl.FileSystemAccessRule]::new($everyone, 'ExecuteFile', 'Deny')
		$acl.AddAccessRule($denyExecute)
		$owner = [Security.Principal.WindowsIdentity]::GetCurrent().User
		$acl.SetOwner($owner)
		Set-Acl -LiteralPath $config -AclObject $acl

		& ([scriptblock]::Create((Get-Content -LiteralPath $installer -Raw))) -Upgrade -InstallParentPath $installParent

		$LASTEXITCODE | Should -Be 0
		Get-Content -LiteralPath $versionFile | Should -BeExactly $newVersion
		(Get-FileHash -LiteralPath $config).Hash | Should -BeExactly $originalHash
		$upgradedAcl = Get-Acl -LiteralPath $config
		$upgradedAcl.AreAccessRulesProtected | Should -BeTrue
		$upgradedAcl.GetOwner([Security.Principal.SecurityIdentifier]) | Should -Be $owner
		$rules = $upgradedAcl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
		@($rules | Where-Object IdentityReference -eq $users).Count | Should -BeGreaterThan 0
		@($rules | Where-Object { $_.IdentityReference -eq $everyone -and $_.AccessControlType -eq 'Deny' -and
				($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ExecuteFile) }).Count | Should -BeGreaterThan 0
		$backup = @(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.backup-*' | Where-Object Name -ne $priorBackup.Name)
		$backup.Count | Should -Be 1
		(Get-FileHash -LiteralPath (Join-Path $backup[0].FullName 'config/conf.json')).Hash | Should -BeExactly $originalHash
		Get-Content -LiteralPath (Join-Path $backup[0].FullName 'log/old.log') | Should -BeExactly 'historical log'
		Get-Content -LiteralPath (Join-Path $backup[0].FullName 'resources/version.txt') | Should -BeExactly $oldVersion
	}

	It 'refuses a configuration that fails the staged schema without renaming live' {
		Set-Content -LiteralPath $config -Value '{}'
		$originalHash = (Get-FileHash -LiteralPath $config).Hash

		{ & $installer -Upgrade -Version $newVersion -InstallParentPath $installParent } | Should -Throw '*incompatible with release*'

		Get-Content -LiteralPath $versionFile | Should -BeExactly $oldVersion
		(Get-FileHash -LiteralPath $config).Hash | Should -BeExactly $originalHash
		@(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.backup-*').Count | Should -Be 1
	}

	It 'refuses malformed configuration: <case>' -ForEach @(
		@{ case = 'comment only'; commentOnly = $true }
		@{ case = 'trailing object'; commentOnly = $false }
	) {
		$secret = 'sentinel-secret-in-malformed-json'
		$invalid = "/* $secret */"
		if (-not $commentOnly) {
			$invalid = (Get-Content -LiteralPath $config -Raw) + "`n{""$secret"":true}"
		}
		Set-Content -LiteralPath $config -Value $invalid
		$originalHash = (Get-FileHash -LiteralPath $config).Hash

		$failure = $null
		$output = try { & $installer -Upgrade -Version $newVersion -InstallParentPath $installParent *>&1 }
		catch { $failure = $_ }

		$failure.Exception.Message | Should -BeLike '*incompatible with release*'
		($output + [string]$failure | Out-String) | Should -Not -Match ([regex]::Escape($secret))
		(Get-FileHash -LiteralPath $config).Hash | Should -BeExactly $originalHash
		@(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.backup-*').Count | Should -Be 1
	}

	It 'warns about leftover staging without masking the original error' {
		Set-Content -LiteralPath $config -Value '{}'
		Mock Remove-Item { throw 'staging directory is locked' } -ParameterFilter { $LiteralPath -like "$installParent\VeeamNotify.stage-*" -and $Recurse }
		$WarningPreference = 'Stop'
		$failure = $null
		$warnings = [System.Collections.Generic.List[string]]::new()
		try {
			& $installer -Upgrade -Version $newVersion -InstallParentPath $installParent 3>&1 | ForEach-Object {
				if ($_ -is [System.Management.Automation.WarningRecord]) { $warnings.Add($_.Message) }
			}
		}
		catch { $failure = $_ }
		$leftover = Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.stage-*'
		try {
			$failure.Exception.Message | Should -BeLike '*incompatible with release*'
			($warnings -join "`n") | Should -Match ([regex]::Escape($leftover.FullName))
			Test-Path -LiteralPath (Join-Path $leftover.FullName "extracted/VeeamNotify-$newVersion/config/conf.json") | Should -BeTrue
		}
		finally {
			[IO.Directory]::Delete($leftover.FullName, $true)
		}
	}

	It 'reports the schema field and rule without exposing the invalid value' {
		$secret = 'sentinel-secret-http-method'
		$invalid = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
		$invalid.services.http.method = $secret
		$invalid | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $config
		$originalHash = (Get-FileHash -LiteralPath $config).Hash

		$failure = $null
		$output = try { & $installer -Upgrade -Version $newVersion -InstallParentPath $installParent *>&1 }
		catch { $failure = $_ }

		$failure.Exception.Message | Should -BeLike '*Failed schema rule Enum at $.services.http.method.*'
		$failure.Exception.Message | Should -Not -Match '\.\.\.and \d+ more'
		($output + [string]$failure | Out-String) | Should -Not -Match ([regex]::Escape($secret))
		Get-Content -LiteralPath $versionFile | Should -BeExactly $oldVersion
		(Get-FileHash -LiteralPath $config).Hash | Should -BeExactly $originalHash
		@(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.backup-*').Count | Should -Be 1
	}

	It 'shows five schema hints and counts the rest' {
		$invalid = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
		foreach ($service in $invalid.services.PSObject.Properties) {
			$service.Value.enabled = 'not a boolean'
		}
		$invalid.logging.enabled = 'not a boolean'
		$invalid.update.notify = 'not a boolean'
		$invalid | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $config

		$failure = $null
		try { & $installer -Upgrade -Version $newVersion -InstallParentPath $installParent }
		catch { $failure = $_ }

		$message = $failure.Exception.Message
		[regex]::Matches($message, '(?m)^Failed schema rule Type at \$\.services\.\w+\.enabled\.$').Count | Should -Be 5
		$message | Should -Match '(?m)^\.\.\.and 2 more\.$'
		$message | Should -Not -Match 'not a boolean'
		Get-Content -LiteralPath $versionFile | Should -BeExactly $oldVersion
	}

	It 'restores the live tree when the second directory move fails' {
		$originalHash = (Get-FileHash -LiteralPath $config).Hash
		Mock Rename-Item {
			[IO.Directory]::Move($LiteralPath, (Join-Path $installParent $NewName))
			$stage = Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.stage-*'
			[IO.Directory]::Move((Join-Path $stage.FullName "extracted/VeeamNotify-$newVersion"), (Join-Path $stage.FullName 'unavailable'))
		} -ParameterFilter { $LiteralPath -eq $live -and $NewName -like 'VeeamNotify.backup-*' }

		{ & $installer -Upgrade -Latest Release -InstallParentPath $installParent } | Should -Throw '*original installation was restored*'

		Get-Content -LiteralPath $versionFile | Should -BeExactly $oldVersion
		(Get-FileHash -LiteralPath $config).Hash | Should -BeExactly $originalHash
		Get-Content -LiteralPath $log | Should -BeExactly 'historical log'
		@(Get-ChildItem -LiteralPath $installParent -Filter 'VeeamNotify.backup-*').Count | Should -Be 1
	}
}
