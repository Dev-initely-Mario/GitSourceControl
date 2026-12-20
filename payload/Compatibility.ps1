# Shared validation for GUI and worker. Never change Unreal's BuildId.
function Assert-Engine([string]$EngineRoot, [string]$Mode,[string]$SelectedVersion) {
    $VersionFile = Join-Path $EngineRoot 'Engine\Build\Build.version'
    $Editor = Join-Path $EngineRoot 'Engine\Binaries\Win64\UnrealEditor.exe'
    $EngineModules = Join-Path $EngineRoot 'Engine\Binaries\Win64\UnrealEditor.modules'
    foreach ($File in @($VersionFile,$Editor,$EngineModules)) {
        if (!(Test-Path -LiteralPath $File -PathType Leaf)) { throw "Invalid Win64 Unreal installation: missing $File" }
    }
    $Version = Get-Content -LiteralPath $VersionFile -Raw | ConvertFrom-Json
    $Actual = "$($Version.MajorVersion).$($Version.MinorVersion).$($Version.PatchVersion)"
    if ($SelectedVersion -notin @('5.8.4','5.9.0') -or $Actual -cne $SelectedVersion) {
        throw "Selected UE $SelectedVersion, but this folder is UE $Actual. Select the matching version and folder."
    }
    if ($Mode -eq 'Build' -and !(Test-Path -LiteralPath (Join-Path $EngineRoot 'Engine\Build\BatchFiles\RunUAT.bat') -PathType Leaf)) {
        throw 'Unreal AutomationTool is missing. Build from source requires a complete engine and Visual Studio toolchain.'
    }
    $EngineId = [string](Get-Content -LiteralPath $EngineModules -Raw | ConvertFrom-Json).BuildId
    if ([string]::IsNullOrWhiteSpace($EngineId)) { throw 'The Unreal Engine BuildId could not be read.' }
    return $EngineId
}

function Assert-Win64Dll([string]$Path) {
    $Reader = New-Object System.IO.BinaryReader([System.IO.File]::OpenRead($Path))
    try {
        $Stream = $Reader.BaseStream
        if ($Stream.Length -lt 64 -or $Reader.ReadUInt16() -ne 0x5A4D) { throw 'Invalid Windows DLL header.' }
        $Stream.Position = 60
        $Offset = $Reader.ReadUInt32()
        if ($Offset -gt ($Stream.Length - 24)) { throw 'Invalid Windows DLL header offset.' }
        $Stream.Position = $Offset
        if ($Reader.ReadUInt32() -ne 0x4550 -or $Reader.ReadUInt16() -ne 0x8664) { throw 'Plugin DLL is not Windows x64.' }
        $Stream.Position = $Offset + 22
        if (($Reader.ReadUInt16() -band 0x2000) -eq 0) { throw 'The plugin binary is not a DLL.' }
    } finally { $Reader.Dispose() }
}

function Assert-PluginPackage([string]$Package,[string]$EngineId) {
    $Dll = Join-Path $Package 'Binaries\Win64\UnrealEditor-GitSourceControl.dll'
    $Modules = Join-Path $Package 'Binaries\Win64\UnrealEditor.modules'
    $Descriptor = Join-Path $Package 'GitSourceControl.uplugin'
    foreach ($File in @($Dll,$Modules,$Descriptor)) {
        if (!(Test-Path -LiteralPath $File -PathType Leaf)) { throw "Plugin package incomplete: missing $File" }
    }
    $Plugin = Get-Content -LiteralPath $Descriptor -Raw | ConvertFrom-Json
    if ($Plugin.VersionName -ne '1.4-push.2.1') { throw 'Unexpected plugin version in the installation package.' }
    $Manifest = Get-Content -LiteralPath $Modules -Raw | ConvertFrom-Json
    if ($Manifest.Modules.GitSourceControl -ne 'UnrealEditor-GitSourceControl.dll') { throw 'Invalid module mapping in plugin manifest.' }
    Assert-Win64Dll $Dll
    $BuiltId = [string]$Manifest.BuildId
    if ([string]::IsNullOrWhiteSpace($BuiltId) -or $BuiltId -cne $EngineId) {
        throw "BuildId mismatch. Plugin: $BuiltId; Unreal Engine: $EngineId. Choose Build from source for your engine. No files were changed."
    }
    return $BuiltId
}

function Assert-Project([string]$ProjectRoot,[string]$SelectedVersion) {
    $Projects = @(Get-ChildItem -LiteralPath $ProjectRoot -File -Filter '*.uproject')
    if($Projects.Count -ne 1) { throw 'Choose the folder containing exactly one .uproject file.' }
    $Project = Get-Content -LiteralPath $Projects[0].FullName -Raw | ConvertFrom-Json
    $Association = [string]$Project.EngineAssociation
    # Unreal Launcher associations often contain only major.minor; GUID/custom associations
    # are not inferred. Never modify the project's engine association.
    if($Association -match '^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?$') {
        $Expected = $SelectedVersion.Split('.')
        if([int]$Matches[1] -ne [int]$Expected[0] -or [int]$Matches[2] -ne [int]$Expected[1] -or
           ($Matches[3] -and [int]$Matches[3] -ne [int]$Expected[2])) {
            throw "Project is associated with Unreal $Association. Select a matching engine or change the association yourself before installing."
        }
    }
    return $Projects[0].FullName
}

# Precompiled installation is project-only. Look up the engine association without
# selecting a version for the user or modifying any registry/project settings.
function Find-AssociatedEngine([string]$ProjectFile) {
    $Association = [string](Get-Content -LiteralPath $ProjectFile -Raw | ConvertFrom-Json).EngineAssociation
    if([string]::IsNullOrWhiteSpace($Association)) { return $null }
    $Candidates = @()
    if($Association -match '^\d+\.\d+(?:\.\d+)?$') {
        $Parts = $Association.Split('.')
        $MajorMinor = $Parts[0] + '.' + $Parts[1]
        foreach($KeyPath in @("HKLM:\SOFTWARE\EpicGames\Unreal Engine\$MajorMinor","HKLM:\SOFTWARE\WOW6432Node\EpicGames\Unreal Engine\$MajorMinor")) {
            try {
                $Entry = Get-ItemProperty -LiteralPath $KeyPath -Name InstalledDirectory -ErrorAction Stop
                if($Entry.InstalledDirectory) { $Candidates += [string]$Entry.InstalledDirectory }
            } catch {}
        }
        if($env:ProgramData) {
            $LauncherManifest = Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'
            if(Test-Path -LiteralPath $LauncherManifest -PathType Leaf) {
                try {
                    $Manifest = Get-Content -LiteralPath $LauncherManifest -Raw | ConvertFrom-Json
                    foreach($Entry in $Manifest.InstallationList) {
                        if($Entry.AppName -in @("UE_$Association","UE_$MajorMinor") -and $Entry.InstallLocation) {
                            $Candidates += [string]$Entry.InstallLocation
                        }
                    }
                } catch {}
            }
        }
    } else {
        try {
            $Key = Get-Item -LiteralPath 'HKCU:\SOFTWARE\Epic Games\Unreal Engine\Builds' -ErrorAction Stop
            $Path = [string]$Key.GetValue($Association)
            if($Path) { $Candidates += $Path }
        } catch {}
    }
    $ValidPaths = @()
    foreach($Path in $Candidates) {
        try {
            if(Test-Path -LiteralPath (Join-Path $Path 'Engine\Binaries\Win64\UnrealEditor.exe') -PathType Leaf) {
                $ValidPaths += (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
            }
        } catch {}
    }
    $Unique = @($ValidPaths | Sort-Object -Unique)
    if($Unique.Count -eq 1) { return $Unique[0] }
    # No association, no valid installation, or ambiguity: do not guess.
    return $null
}

function Resolve-InstallEngine([string]$Mode,[string]$EngineRoot,[string]$ProjectFile,[string]$Version) {
    if($Mode -eq 'Build') {
        if([string]::IsNullOrWhiteSpace($EngineRoot)) { throw 'Build from source requires the Unreal Engine installation folder.' }
        $Root = (Resolve-Path -LiteralPath $EngineRoot.Trim().Trim('"')).Path
        return @{ Root=$Root; BuildId=(Assert-Engine $Root $Mode $Version); Verified=$true }
    }
    $ExpectedPackageId = switch($Version) {
        '5.8.4' { '55116800' }
        '5.9.0' { '61469031' }
        default { throw 'Unsupported precompiled version.' }
    }
    $Root = if([string]::IsNullOrWhiteSpace($EngineRoot)) { Find-AssociatedEngine $ProjectFile } else {
        (Resolve-Path -LiteralPath $EngineRoot.Trim().Trim('"')).Path
    }
    if($Root) {
        $ActualId = Assert-Engine $Root $Mode $Version
        if($ActualId -cne $ExpectedPackageId) {
            throw "BuildId mismatch. Plugin: $ExpectedPackageId; Unreal Engine: $ActualId. Choose Build from source for your engine. No files were changed."
        }
        return @{ Root=$Root; BuildId=$ExpectedPackageId; Verified=$true }
    }
    return @{ Root=$null; BuildId=$ExpectedPackageId; Verified=$false }
}
