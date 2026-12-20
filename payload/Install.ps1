param(
    [string]$EngineRoot,
    [string]$ProjectRoot,
    [ValidateSet('5.8.4','5.9.0')] [string]$EngineVersion,
    [string]$AcceptancePath,
    [string]$ResultPath,
    [ValidateSet('Precompiled','Build')] [string]$Mode = 'Build',
    [switch]$AcceptUpdate
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Compatibility.ps1')
. (Join-Path $PSScriptRoot 'Acceptance.ps1')
. (Join-Path $PSScriptRoot 'InstallResult.ps1')
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$OutputEncoding = [System.Text.Encoding]::UTF8

try {
    Assert-Acceptance $PSScriptRoot $EngineVersion $AcceptancePath
    if (Get-Process -Name UnrealEditor -ErrorAction SilentlyContinue) {
        throw 'Close all Unreal Editor windows before installing.'
    }

    if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
        throw 'Select the project folder containing its .uproject file.'
    }
    $ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot.Trim().Trim('"')).Path
    $ProjectFile = Assert-Project $ProjectRoot $EngineVersion
    $Engine = Resolve-InstallEngine $Mode $EngineRoot $ProjectFile $EngineVersion
    $EngineId = $Engine.BuildId
    if($Engine.Verified) {
        Write-Host "Verified engine BuildId: $EngineId"
    } else {
        Write-Host "WARNING: Associated engine not located. Installing only the selected precompiled package (BuildId $EngineId); engine compatibility could not be verified." -ForegroundColor Yellow
    }
    $RunUAT = if($Mode -eq 'Build') { Join-Path $Engine.Root 'Engine\Build\BatchFiles\RunUAT.bat' }
    $Variant = Join-Path (Join-Path $PSScriptRoot 'Packages') $EngineVersion
    $SourceRoot = Join-Path $Variant 'SourcePlugin'
    $Descriptor = Join-Path $SourceRoot 'GitSourceControl.uplugin'

    if ($Mode -eq 'Build' -and !(Test-Path -LiteralPath $Descriptor -PathType Leaf)) {
        throw 'The selected source package is missing.'
    }

    $Plugins = Join-Path $ProjectRoot 'Plugins'
    $Destination = Join-Path $Plugins 'GitSourceControl'
    $Existing = Test-Path -LiteralPath $Destination
    if ($Existing) {
        $ExistingDescriptor = Join-Path $Destination 'GitSourceControl.uplugin'
        if (!(Test-Path -LiteralPath $ExistingDescriptor -PathType Leaf)) {
            throw 'The destination exists but is not a recognized plugin. Nothing was changed.'
        }
        $ExistingVersion = (Get-Content -LiteralPath $ExistingDescriptor -Raw | ConvertFrom-Json).VersionName
        if ($ExistingVersion -notin @('1.4-push.1','1.4-push.2','1.4-push.2.1')) {
            throw "An unrelated GitSourceControl version ($ExistingVersion) is installed. Back it up outside Plugins first."
        }
        if (!$AcceptUpdate) {
            $Answer = Read-Host "Update $ExistingVersion to 1.4-push.2.1? The previous version will be backed up after package validation. (Y/N)"
            if ($Answer -notin @('Y','y','J','j')) {
                Write-Host 'Update cancelled; no files changed.'
                Write-InstallResult $ResultPath $EngineVersion $Mode 'cancelled' 'Update cancelled; no files changed.'
                exit 0
            }
        }
    }
    if (Test-Path -LiteralPath $Plugins) {
        $Duplicates = @(Get-ChildItem -LiteralPath $Plugins -Recurse -File -Filter 'GitSourceControl.uplugin' |
            Where-Object { $_.FullName -ne (Join-Path $Destination 'GitSourceControl.uplugin') })
        if ($Duplicates.Count -gt 0) {
            throw 'Another GitSourceControl plugin exists in this project. Back it up outside Plugins first.'
        }
    }

    if ($Mode -eq 'Precompiled') {
        $Package = Join-Path $Variant 'Precompiled'
        Write-Host 'Installing precompiled Windows x64 plugin (no compiler required)...'
    } else {
        $TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('UEGitPush_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -Path $TempRoot -ItemType Directory | Out-Null
        $Package = Join-Path $TempRoot 'Package'
        Write-Host "Building the plugin for your installed UE $EngineVersion (Win64)..." -ForegroundColor Cyan
        Write-Host "Build directory: $TempRoot"
        & $RunUAT 'BuildPlugin' "-Plugin=$Descriptor" "-Package=$Package" '-TargetPlatforms=Win64'
        if ($LASTEXITCODE -ne 0) {
            throw "Unreal BuildPlugin failed (exit code $LASTEXITCODE). The project is untouched. Keep the build log."
        }
    }
    $BuiltId = Assert-PluginPackage $Package $EngineId
    Write-Host "Validated plugin BuildId: $BuiltId"
    if ((Get-Process -Name UnrealEditor -ErrorAction SilentlyContinue) -or ((Test-Path -LiteralPath $Destination) -ne $Existing)) {
        throw 'The editor was reopened or the plugin directory changed during the build. No files were overwritten.'
    }
    # Include the branch helper even if BuildPlugin filters nonstandard resource extensions.
    $HelperSource = Join-Path $SourceRoot 'Resources\SwitchBranch.ps1'
    $HelperDestination = Join-Path $Package 'Resources\SwitchBranch.ps1'
    if (!(Test-Path -LiteralPath $HelperSource -PathType Leaf)) {
        throw 'The branch-switch helper is missing from the source archive.'
    }
    if ($Mode -eq 'Build') {
        New-Item -ItemType Directory -Path (Split-Path -Parent $HelperDestination) -Force | Out-Null
        Copy-Item -LiteralPath $HelperSource -Destination $HelperDestination -Force
    }
    if (!(Test-Path -LiteralPath $HelperDestination -PathType Leaf)) { throw 'The installation package is missing the branch helper.' }

    New-Item -ItemType Directory -Path $Plugins -Force | Out-Null
    # Stage the new build and back up the old plugin only after validation.
    $Stage = Join-Path $ProjectRoot ('.GitPushInstall_' + [Guid]::NewGuid().ToString('N'))
    Copy-Item -LiteralPath $Package -Destination $Stage -Recurse
    # Include the exact displayed license/notice documents with the installed plugin.
    $StageLicenses = Join-Path $Stage 'Licenses'
    New-Item -ItemType Directory -Path $StageLicenses -Force | Out-Null
    $LicenseInfo = Get-LicenseInfo $PSScriptRoot $EngineVersion
    Copy-Item -LiteralPath $LicenseInfo.PdfPath -Destination (Join-Path $StageLicenses 'Epic-EULA.pdf')
    $LicenseInfo.Terms | Set-Content -LiteralPath (Join-Path $StageLicenses 'PluginTerms-DRAFT.txt') -Encoding UTF8
    $LicenseInfo.Beta | Set-Content -LiteralPath (Join-Path $StageLicenses 'BetaNotice.txt') -Encoding UTF8
    $Backup = $null
    if ($Existing) {
        $BackupFolder = Join-Path $ProjectRoot 'Saved\GitSourceControlBackups'
        New-Item -ItemType Directory -Path $BackupFolder -Force | Out-Null
        $Backup = Join-Path $BackupFolder ('GitSourceControl-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,6))
        Move-Item -LiteralPath $Destination -Destination $Backup
    }
    try {
        Move-Item -LiteralPath $Stage -Destination $Destination
    } catch {
        if ($Backup -and !(Test-Path -LiteralPath $Destination)) {
            Move-Item -LiteralPath $Backup -Destination $Destination
        }
        throw
    }
    if ($Backup) {
        Write-Host "Previous plugin backed up at: $Backup"
    }

    Write-Host 'Installation successful.' -ForegroundColor Green
    Write-Host "Installed at: $Destination"
    Write-Host 'Open the project and use the existing Revision Control menu. Branch, Push and Fetch Branches are available when Git is connected.'
    Write-Host 'The engine installation and the existing Git repository were not modified by the installer.'
    if ($Mode -eq 'Build') { Write-Host "Build package retained at: $Package" }
    else { Write-Host 'Precompiled installation completed without building.' }
    Write-InstallResult $ResultPath $EngineVersion $Mode 'success' 'Installation successful.' $Destination
    exit 0
} catch {
    $FailureMessage = $_.Exception.Message
    Write-Host $FailureMessage -ForegroundColor Red
    Write-InstallResult $ResultPath $EngineVersion $Mode 'failure' $FailureMessage
    exit 1
}
