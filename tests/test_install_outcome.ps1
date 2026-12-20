# Regression coverage for Windows PowerShell returning an empty process ExitCode.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../payload/InstallResult.ps1')
$Root = Join-Path ([IO.Path]::GetTempPath()) ('GitSetupOutcome-' + [Guid]::NewGuid().ToString('N'))
$Destination = Join-Path $Root 'Plugins\GitSourceControl'
$Bin = Join-Path $Destination 'Binaries\Win64'
$Record = Join-Path $Root 'Result.json'
New-Item -ItemType Directory -Path $Bin -Force | Out-Null
New-Item -ItemType File -Path (Join-Path $Destination 'GitSourceControl.uplugin') | Out-Null
New-Item -ItemType File -Path (Join-Path $Bin 'UnrealEditor-GitSourceControl.dll') | Out-Null
$script:Count = 0
function Check-Outcome([string]$Name,[string]$Expected,[object]$Code,[string]$Version='5.9.0',[string]$Mode='Precompiled') {
    $Result = Get-InstallOutcome $Record $Version $Mode $Root $Code
    if($Result.Status -ne $Expected) { throw "$Name expected $Expected, received $($Result.Status): $($Result.Message)" }
    Write-Host "PASS: $Name"
    $script:Count++
}
function Set-Record([string]$Status,[string]$Location=$Destination) {
    if(Test-Path -LiteralPath $Record) { Remove-Item -LiteralPath $Record }
    Write-InstallResult $Record '5.9.0' 'Precompiled' $Status 'Test message' $Location
}
try {
    Set-Record 'success'
    Check-Outcome 'successful installation, null exit code' 'success' $null
    Check-Outcome 'successful installation, empty exit code' 'success' ''
    Check-Outcome 'successful installation, zero exit code' 'success' 0
    Check-Outcome 'contradictory nonzero exit code' 'unknown' 1
    Check-Outcome 'different engine selection' 'unknown' $null '5.8.4'
    Check-Outcome 'different installation method' 'unknown' $null '5.9.0' 'Build'
    Set-Record 'success' (Join-Path $Root 'Wrong')
    Check-Outcome 'different destination' 'unknown' $null
    Set-Record 'failure'
    Check-Outcome 'reported failure, null exit code' 'failure' $null
    Set-Record 'cancelled'
    Check-Outcome 'reported cancellation' 'cancelled' 0
    Remove-Item -LiteralPath $Record
    Check-Outcome 'missing result, null exit code' 'unknown' $null
    Check-Outcome 'missing result, zero exit code' 'unknown' 0
    Set-Content -LiteralPath $Record -Value '{invalid json'
    Check-Outcome 'malformed result' 'unknown' $null
    Set-Record 'success'
    Remove-Item -LiteralPath (Join-Path $Bin 'UnrealEditor-GitSourceControl.dll')
    Check-Outcome 'success record but DLL missing' 'unknown' $null
    if($script:Count -ne 13) { throw 'Unexpected test count' }
    Write-Host "ALL $script:Count OUTCOME TESTS PASSED"
} finally { Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue }
