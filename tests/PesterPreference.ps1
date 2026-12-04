[PesterConfiguration]@{
	Run        = @{
		Path = $PSScriptRoot
		Exit = $true
	}
	TestResult = @{
		Enabled      = $true
		OutputFormat = 'JUnitXml'
		OutputPath   = 'testResults.xml'
	}
	Output     = @{
		Verbosity = 'Detailed'
	}
}
