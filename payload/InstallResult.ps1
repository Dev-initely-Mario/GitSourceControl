# The worker publishes an atomic, installation-specific result. The UI does not
# infer success from human-readable logs or a potentially unavailable ExitCode.
function Write-InstallResult([string]$Path,[string]$Version,[string]$Mode,
    [ValidateSet('success','failure','cancelled')][string]$Status,[string]$Message,[string]$InstalledPath='') {
    if([string]::IsNullOrWhiteSpace($Path)) { return }
    $Temporary = $Path + '.tmp-' + [Guid]::NewGuid().ToString('N')
    try {
        $Record = [ordered]@{
            schema=1; engineVersion=$Version; mode=$Mode; status=$Status
            message=$Message; installedPath=$InstalledPath
            completedAtUtc=[DateTime]::UtcNow.ToString('o')
        }
        $Record | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $Temporary -Encoding UTF8
        Move-Item -LiteralPath $Temporary -Destination $Path -ErrorAction Stop
    } catch {
        Write-Warning ('Could not write installation result: ' + $_.Exception.Message)
    } finally {
        if(Test-Path -LiteralPath $Temporary -PathType Leaf) {
            Remove-Item -LiteralPath $Temporary -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-InstallOutcome([string]$Path,[string]$Version,[string]$Mode,[string]$ProjectRoot,[object]$ExitCode) {
    if($null -eq $ExitCode -or [string]::IsNullOrWhiteSpace([string]$ExitCode)) { $ExitCode = $null }
    $CodeText = if($null -eq $ExitCode) { 'unavailable' } else { [string]$ExitCode }
    $Unknown = @{ Status='unknown'; Message="Installation outcome could not be verified (exit code: $CodeText). Review the installation log." }
    try {
        if(!(Test-Path -LiteralPath $Path -PathType Leaf)) { return $Unknown }
        $Record = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if($Record.schema -ne 1 -or $Record.engineVersion -cne $Version -or $Record.mode -cne $Mode) {
            return $Unknown
        }
        switch($Record.status) {
            'success' {
                if($null -ne $ExitCode -and $ExitCode -ne 0) { return $Unknown }
                $Expected = [IO.Path]::GetFullPath((Join-Path $ProjectRoot 'Plugins\GitSourceControl'))
                $Actual = [IO.Path]::GetFullPath([string]$Record.installedPath)
                if(![string]::Equals($Expected,$Actual,[StringComparison]::OrdinalIgnoreCase)) { return $Unknown }
                if(!(Test-Path -LiteralPath (Join-Path $Expected 'GitSourceControl.uplugin') -PathType Leaf) -or
                   !(Test-Path -LiteralPath (Join-Path $Expected 'Binaries\Win64\UnrealEditor-GitSourceControl.dll') -PathType Leaf)) {
                    return $Unknown
                }
                return @{ Status='success'; Message='Installation successful.' }
            }
            'failure' { return @{ Status='failure'; Message=[string]$Record.message } }
            'cancelled' { return @{ Status='cancelled'; Message=[string]$Record.message } }
            default { return $Unknown }
        }
    } catch { return $Unknown }
}
