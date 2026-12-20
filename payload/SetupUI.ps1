# Windows PowerShell 5.1 / WinForms. No network calls, except user-clicked community links.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Compatibility.ps1')
. (Join-Path $PSScriptRoot 'Acceptance.ps1')
. (Join-Path $PSScriptRoot 'InstallResult.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:Running = $false
$script:Worker = $null
$script:LogDirectory = $null
$script:Stdout = $null
$script:Stderr = $null
$script:ResultPath = $null
$script:LastLog = ''
$script:CurrentPage = 'Method'
$script:Mode = $null
$script:Version = $null
$script:Selection = $null
$script:LicenseInfo = $null
$script:EulaIndex = 0
$nl = [Environment]::NewLine
$blue = [System.Drawing.Color]::FromArgb(34,91,168)
$ink = [System.Drawing.Color]::FromArgb(28,37,51)
$muted = [System.Drawing.Color]::FromArgb(85,100,120)
$panel = [System.Drawing.Color]::FromArgb(243,246,250)
$white = [System.Drawing.Color]::White
$green = [System.Drawing.Color]::FromArgb(23,115,73)
$red = [System.Drawing.Color]::FromArgb(173,41,48)
$font = New-Object System.Drawing.Font('Segoe UI',10)
$large = New-Object System.Drawing.Font('Segoe UI',21,[System.Drawing.FontStyle]::Bold)
$small = New-Object System.Drawing.Font('Segoe UI',9)
$bold = New-Object System.Drawing.Font('Segoe UI',10,[System.Drawing.FontStyle]::Bold)
$mono = New-Object System.Drawing.Font('Consolas',9)
function Place($Parent,$Control,[int]$X,[int]$Y,[int]$W,[int]$H) {
    $Control.Location = New-Object System.Drawing.Point($X,$Y)
    $Control.Size = New-Object System.Drawing.Size($W,$H)
    $Parent.Controls.Add($Control)
    return $Control
}
function Label($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W,[int]$H,$Font,$Color) {
    $Control = New-Object System.Windows.Forms.Label
    $Control.Text = $Text; $Control.Font = $Font; $Control.ForeColor = $Color
    return (Place $Parent $Control $X $Y $W $H)
}
function Button($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W,[int]$H,[bool]$Primary=$false) {
    $Control = New-Object System.Windows.Forms.Button
    $Control.Text = $Text; $Control.Font = $bold
    if($Primary) {
        $Control.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $Control.FlatAppearance.BorderSize = 0
        $Control.BackColor = $blue; $Control.ForeColor = $white
    }
    return (Place $Parent $Control $X $Y $W $H)
}
function Radio($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W,[int]$H) {
    $Control = New-Object System.Windows.Forms.RadioButton
    $Control.Text = $Text; $Control.Font = $bold
    return (Place $Parent $Control $X $Y $W $H)
}
function Check($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W,[int]$H) {
    $Control = New-Object System.Windows.Forms.CheckBox
    $Control.Text = $Text; $Control.Font = $bold
    return (Place $Parent $Control $X $Y $W $H)
}
function ReadBox($Parent,[int]$X,[int]$Y,[int]$W,[int]$H) {
    $Control = New-Object System.Windows.Forms.RichTextBox
    $Control.ReadOnly = $true; $Control.Font = $font
    $Control.BackColor = $white; $Control.ForeColor = $ink
    $Control.WordWrap = $true; $Control.DetectUrls = $false
    $Control.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical
    return (Place $Parent $Control $X $Y $W $H)
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Git for Unreal Engine - Beta Setup'
$form.ClientSize = New-Object System.Drawing.Size(800,674)
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
$form.ShowInTaskbar = $true; $form.TopMost = $true; $form.MaximizeBox = $false
$form.Font = $font; $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi; $form.BackColor = $white

$header = Place $form (New-Object System.Windows.Forms.Panel) 0 0 800 106
$header.BackColor = $panel
$null = Label $header 'Git for Unreal Engine' 28 13 730 38 $large $ink
$null = Label $header 'Independently maintained Unreal Engine Git plugin fork | BETA' 30 55 730 22 $small $muted
$headerStep = Label $header 'Choose how to install the plugin' 30 78 730 21 $small $blue

function Tile($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W,[int]$H) {
    $Control = Button $Parent $Text $X $Y $W $H
    $Control.Font = New-Object System.Drawing.Font('Segoe UI',15,[System.Drawing.FontStyle]::Bold)
    $Control.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $Control.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(180,195,215)
    $Control.FlatAppearance.BorderSize = 1
    $Control.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(222,235,251)
    $Control.BackColor = $panel
    $Control.ForeColor = $ink
    $Control.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $Control
}

$methodPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$null = Label $methodPage 'Choose an installation method' 0 0 744 42 $large $ink
$null = Label $methodPage 'Select the option that fits your development environment.' 0 52 744 30 $font $muted
$precompiled = Tile $methodPage 'Precompiled' 0 104 360 150
$build = Tile $methodPage 'Build from Source' 384 104 360 150
$null = Label $methodPage 'Recommended for most users' 12 270 336 28 $bold $green
$null = Label $methodPage 'Install the included Windows x64 plugin. No Visual Studio or compilation required.' 12 306 336 85 $font $muted
$null = Label $methodPage 'Compile with your own toolchain' 396 270 336 28 $bold $ink
$null = Label $methodPage 'Requires Visual Studio and a compatible Unreal Engine C++ toolchain.' 396 306 336 85 $font $muted

$versionPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$versionPage.Visible = $false
$null = Label $versionPage 'Choose your Unreal Engine version' 0 0 744 42 $large $ink
$versionSub = Label $versionPage '' 0 52 744 30 $font $muted
$v58 = Tile $versionPage "Unreal Engine 5.8$nl(5.8.4)" 0 104 360 150
$v59 = Tile $versionPage "Unreal Engine 5.9$nl(5.9.0)" 384 104 360 150
$null = Label $versionPage 'Select the exact version installed for your project.' 0 280 744 50 $font $muted

$pathsPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$pathsPage.Visible = $false
$null = Label $pathsPage 'Select the installation location' 0 0 744 42 $large $ink
$selectedSummary = Label $pathsPage '' 0 52 744 28 $bold $blue

$enginePathPanel = Place $pathsPage (New-Object System.Windows.Forms.Panel) 0 104 744 104
$null = Label $enginePathPanel 'Unreal Engine installation folder' 0 0 700 24 $bold $ink
$engineText = Place $enginePathPanel (New-Object System.Windows.Forms.TextBox) 0 29 610 30
$engineBrowse = Button $enginePathPanel 'Browse...' 624 27 120 31
$null = Label $enginePathPanel 'Select the folder containing Engine for the version chosen above.' 0 63 730 23 $small $muted

$projectPathPanel = Place $pathsPage (New-Object System.Windows.Forms.Panel) 0 222 744 110
$null = Label $projectPathPanel 'Unreal project file' 0 0 700 24 $bold $ink
$projectText = Place $projectPathPanel (New-Object System.Windows.Forms.TextBox) 0 29 610 30
$projectBrowse = Button $projectPathPanel 'Browse...' 624 27 120 31
$null = Label $projectPathPanel 'Select your .uproject file. Setup installs into this project only.' 0 63 738 24 $small $muted

$details = Place $pathsPage (New-Object System.Windows.Forms.Panel) 0 357 744 95
$details.BackColor = $panel
$detailText = Label $details '' 12 12 720 70 $font $muted

$licensePage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$licensePage.Visible = $false
$licenseTitle = Label $licensePage 'Unreal Engine License Agreement' 0 0 744 28 $bold $ink
$licenseSub = Label $licensePage 'Read the applicable Epic EULA and the supplementary plugin terms.' 0 30 744 26 $small $muted
$licenseTabs = Place $licensePage (New-Object System.Windows.Forms.TabControl) 0 60 744 318
$eulaTab = New-Object System.Windows.Forms.TabPage
$eulaTab.Text = 'Epic EULA (offline)'
$termsTab = New-Object System.Windows.Forms.TabPage
$termsTab.Text = 'Supplementary plugin terms (draft)'
$licenseTabs.TabPages.Add($eulaTab)
$licenseTabs.TabPages.Add($termsTab)
$eulaScroll = Place $eulaTab (New-Object System.Windows.Forms.Panel) 0 0 733 287
$eulaScroll.AutoScroll = $true
$eulaScroll.BackColor = $white
$eulaPicture = Place $eulaScroll (New-Object System.Windows.Forms.PictureBox) 0 0 700 906
$eulaPicture.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$licenseTermsBox = ReadBox $termsTab 0 0 733 287
$previousPage = Button $licensePage 'Previous' 0 387 91 33
$pageIndicator = Label $licensePage '' 99 393 104 26 $font $ink
$nextPage = Button $licensePage 'Next page' 205 387 104 33
$offlineButton = Button $licensePage 'Open offline PDF' 326 387 185 33
$officialButton = Button $licensePage 'Official website' 527 387 217 33
$licenseCheck = Check $licensePage 'I have read and agree to the Epic EULA and supplementary plugin terms.' 0 429 744 38

$betaPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$betaPage.Visible = $false
$null = Label $betaPage 'Important: Experimental beta software' 0 0 744 28 $bold $red
$betaBox = ReadBox $betaPage 0 38 744 375
$betaCheck = Check $betaPage 'I understand the beta risks and voluntarily choose to proceed.' 0 428 744 39

$progressPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$progressPage.Visible = $false
$status = Label $progressPage 'Preparing installation...' 0 0 744 27 $bold $ink
$progress = Place $progressPage (New-Object System.Windows.Forms.ProgressBar) 0 33 744 21
$progress.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
$progress.MarqueeAnimationSpeed = 35
$null = Label $progressPage 'Installation log' 0 68 744 22 $small $muted
$log = Place $progressPage (New-Object System.Windows.Forms.RichTextBox) 0 95 744 332
$log.Font = $mono; $log.ReadOnly = $true; $log.WordWrap = $false
$log.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Both
$log.BackColor = [System.Drawing.Color]::FromArgb(24,30,40)
$log.ForeColor = [System.Drawing.Color]::FromArgb(222,232,245); $log.DetectUrls = $false
$logButton = Button $progressPage 'Open log folder' 0 437 170 32

$finishPage = Place $form (New-Object System.Windows.Forms.Panel) 28 122 744 474
$finishPage.Visible = $false
$null = Label $finishPage 'Installation successful!' 0 0 740 40 $large $green
$finishSummary = Label $finishPage '' 0 48 744 58 $font $ink
$community = Place $finishPage (New-Object System.Windows.Forms.Panel) 0 116 744 263
$community.BackColor = $panel
$null = Label $community 'Developed and maintained by Definitely Mario' 16 15 710 26 $bold $ink
$null = Label $community 'Join our community for tutorials, feedback, updates and development tips.' 16 49 710 27 $font $muted
$links = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Community.json') -Raw | ConvertFrom-Json
$LinkY = 87
foreach($Item in @(@{Key='youtube';Text='YouTube - Definitely Mario'},@{Key='discord';Text='Join our Discord'},@{Key='github';Text='GitHub - releases and issues'},@{Key='patreon';Text='Patreon'})) {
    $Url = [string]$links.($Item.Key)
    if($Url -match '^https://') {
        $LinkButton = Button $community $Item.Text 16 $LinkY 712 37
        $LinkButton.Tag = $Url
        $LinkButton.Add_Click({ param($Sender,$EventArgs); try{ Start-Process -FilePath ([string]$Sender.Tag) }catch{ Show-Error $_.Exception.Message } })
        $LinkY += 41
    }
}
$launchCheck = Check $finishPage 'Launch Unreal Engine when I click Finish' 0 394 744 37
$finishLog = Button $finishPage 'Open log folder' 0 437 170 32

$footer = Place $form (New-Object System.Windows.Forms.Panel) 0 612 800 62
$footer.BackColor = $panel
$null = Label $footer 'Beta 1.0.0 RC3 | Windows x64' 28 22 350 24 $small $muted
$back = Button $footer 'Back' 404 13 112 37
$cancel = Button $footer 'Cancel' 528 13 112 37
$next = Button $footer 'Next' 652 13 120 37 $true
$form.AcceptButton = $next

function Show-Error([string]$Message) {
    [void][System.Windows.Forms.MessageBox]::Show($form,$Message,'Git setup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)
}
function Set-Page([string]$Name) {
    $script:CurrentPage = $Name
    foreach($Entry in @(@{Name='Method';Panel=$methodPage},@{Name='Version';Panel=$versionPage},@{Name='Paths';Panel=$pathsPage},@{Name='License';Panel=$licensePage},@{Name='Beta';Panel=$betaPage},@{Name='Progress';Panel=$progressPage},@{Name='Finish';Panel=$finishPage})) {
        $Entry.Panel.Visible = ($Name -eq $Entry.Name)
        if($Entry.Panel.Visible) { $Entry.Panel.BringToFront() }
    }
    $back.Enabled = $Name -in @('Version','Paths','License','Beta')
    $next.Visible = $Name -notin @('Method','Version')
    $form.AcceptButton = if($next.Visible) { $next } else { $null }
    $cancel.Enabled = $Name -notin @('Progress','Finish')
    switch($Name) {
        'Method' {
            $headerStep.Text = 'Installation method'; $next.Enabled = $false
        }
        'Version' {
            $headerStep.Text = 'Unreal Engine version'
            $versionSub.Text = if($script:Mode -eq 'Build') { 'Build from Source' } else { 'Precompiled installation' }
            $next.Enabled = $false
        }
        'Paths' {
            $headerStep.Text = 'Project and installation paths'; $next.Text = 'Next'; $next.Enabled = $true
            $IsBuild = $script:Mode -eq 'Build'
            $selectedSummary.Text = $(if($IsBuild){'Build from Source'}else{'Precompiled'}) + " | Unreal Engine $($script:Version)"
            $enginePathPanel.Visible = $IsBuild
            $projectPathPanel.Location = New-Object System.Drawing.Point(0,$(if($IsBuild){222}else{104}))
            $details.Location = New-Object System.Drawing.Point(0,$(if($IsBuild){357}else{239}))
            $detailText.Text = if($IsBuild) {
                'Setup builds for the selected installation and validates the package before replacing existing plugin files.'
            } else {
                'No engine path is required. Setup checks the project and package. If the associated engine is found, its BuildId is verified; otherwise compatibility remains unverified.'
            }
        }
        'License' { $headerStep.Text = 'License agreement'; $next.Text = 'Next'; $next.Enabled = $licenseCheck.Checked }
        'Beta' { $headerStep.Text = 'Beta risk acknowledgment'; $next.Text = 'Install'; $next.Enabled = ($licenseCheck.Checked -and $betaCheck.Checked) }
        'Progress' { $headerStep.Text = 'Installing plugin'; $next.Text = 'Finish'; $next.Enabled = $false }
        'Finish' { $headerStep.Text = 'Thank you for trying our beta'; $next.Text = 'Finish'; $next.Enabled = $true }
    }
}
$precompiled.Add_Click({ $script:Mode='Precompiled'; Set-Page 'Version' })
$build.Add_Click({ $script:Mode='Build'; Set-Page 'Version' })
$v58.Add_Click({ $script:Version='5.8.4'; Set-Page 'Paths' })
$v59.Add_Click({ $script:Version='5.9.0'; Set-Page 'Paths' })
$licenseCheck.Add_CheckedChanged({ if($script:CurrentPage -eq 'License') { $next.Enabled = $licenseCheck.Checked } })
$betaCheck.Add_CheckedChanged({ if($script:CurrentPage -eq 'Beta') { $next.Enabled = ($licenseCheck.Checked -and $betaCheck.Checked) } })
function Show-LicensePageImage {
    if(!$script:LicenseInfo) { return }
    $Pages = $script:LicenseInfo.Pages
    $script:EulaIndex = [Math]::Max(0,[Math]::Min($Pages.Count-1,$script:EulaIndex))
    $OldImage = $eulaPicture.Image
    $eulaPicture.Image = [System.Drawing.Image]::FromFile($Pages[$script:EulaIndex])
    if($OldImage) { $OldImage.Dispose() }
    $eulaPicture.Size = New-Object System.Drawing.Size(700,[int](700.0*$eulaPicture.Image.Height/$eulaPicture.Image.Width))
    $eulaScroll.AutoScrollPosition = New-Object System.Drawing.Point(0,0)
    $pageIndicator.Text = "Page $($script:EulaIndex+1) / $($Pages.Count)"
    $previousPage.Enabled = $script:EulaIndex -gt 0
    $nextPage.Enabled = $script:EulaIndex -lt ($Pages.Count-1)
}
$previousPage.Add_Click({ if($script:EulaIndex -gt 0) { $licenseTabs.SelectedTab=$eulaTab; $script:EulaIndex--; Show-LicensePageImage } })
$nextPage.Add_Click({ if($script:LicenseInfo -and $script:EulaIndex -lt ($script:LicenseInfo.Pages.Count-1)) { $licenseTabs.SelectedTab=$eulaTab; $script:EulaIndex++; Show-LicensePageImage } })
$offlineButton.Add_Click({ try { if($script:LicenseInfo) { Start-Process -FilePath $script:LicenseInfo.PdfPath } } catch { Show-Error $_.Exception.Message } })
$officialButton.Add_Click({ try { if($script:LicenseInfo) { Start-Process -FilePath $script:LicenseInfo.Url } } catch { Show-Error $_.Exception.Message } })
$engineBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select your Unreal Engine installation folder'
    $dlg.ShowNewFolderButton = $false
    if($engineText.Text -and (Test-Path -LiteralPath $engineText.Text -PathType Container)) { $dlg.SelectedPath = $engineText.Text }
    if($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) { $engineText.Text = $dlg.SelectedPath }
    $dlg.Dispose()
})
$projectBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Select an Unreal project'; $dlg.Filter = 'Unreal projects (*.uproject)|*.uproject'
    $dlg.CheckFileExists = $true; $dlg.Multiselect = $false
    if($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) { $projectText.Text = $dlg.FileName }
    $dlg.Dispose()
})
function Validate-Selection {
    if(Get-Process -Name UnrealEditor -ErrorAction SilentlyContinue) { throw 'Close all Unreal Editor windows before continuing.' }
    if($script:Version -notin @('5.8.4','5.9.0') -or $script:Mode -notin @('Precompiled','Build')) {
        throw 'Choose an installation method and engine version.'
    }
    $Version = $script:Version
    $Mode = $script:Mode
    if([string]::IsNullOrWhiteSpace($projectText.Text)) { throw 'Select your Unreal project file.' }
    $ProjectFile = (Resolve-Path -LiteralPath $projectText.Text.Trim().Trim('"')).Path
    if(!(Test-Path -LiteralPath $ProjectFile -PathType Leaf) -or [IO.Path]::GetExtension($ProjectFile) -ne '.uproject') { throw 'Select a valid .uproject file.' }
    $Project = Split-Path -Parent $ProjectFile
    $null = Assert-Project $Project $Version
    $EngineInput = if($Mode -eq 'Build') { $engineText.Text } else { '' }
    $Engine = Resolve-InstallEngine $Mode $EngineInput $ProjectFile $Version
    if($Mode -eq 'Precompiled') {
        $Package = Join-Path (Join-Path (Join-Path $PSScriptRoot 'Packages') $Version) 'Precompiled'
        $null = Assert-PluginPackage $Package $Engine.BuildId
    }
    $Descriptor = Join-Path $Project 'Plugins\GitSourceControl\GitSourceControl.uplugin'
    $ExistingDir = Join-Path $Project 'Plugins\GitSourceControl'
    if((Test-Path -LiteralPath $ExistingDir) -and !(Test-Path -LiteralPath $Descriptor -PathType Leaf)) { throw 'The destination exists but does not contain a recognized plugin.' }
    $ExistingVersion = $null
    if(Test-Path -LiteralPath $Descriptor -PathType Leaf) {
        $ExistingVersion = (Get-Content -LiteralPath $Descriptor -Raw | ConvertFrom-Json).VersionName
        if($ExistingVersion -notin @('1.4-push.1','1.4-push.2','1.4-push.2.1')) { throw "An unrelated GitSourceControl version ($ExistingVersion) is installed. Back it up outside Plugins first." }
    }
    return @{Engine=$Engine.Root;EngineVerified=$Engine.Verified;Project=$Project;ProjectFile=$ProjectFile;ExistingVersion=$ExistingVersion;Mode=$Mode;Version=$Version}
}
function Read-SharedLog([string]$Path) {
    if(!$Path -or !(Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try {
        $Stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        try {
            if($Stream.Length -gt 131072) { $null = $Stream.Seek(-131072,[IO.SeekOrigin]::End) }
            $Reader = New-Object IO.StreamReader($Stream,[Text.Encoding]::UTF8,$true)
            try { return $Reader.ReadToEnd() } finally { $Reader.Dispose() }
        } finally { $Stream.Dispose() }
    } catch { return '' }
}
function Refresh-Log {
    $OutText = Read-SharedLog $script:Stdout; $ErrText = Read-SharedLog $script:Stderr
    $Combined = $OutText
    if($ErrText) { $Combined += $nl + '--- STDERR ---' + $nl + $ErrText }
    if($Combined -ne $script:LastLog) {
        $script:LastLog = $Combined; $log.Text = $Combined
        $log.SelectionStart = $log.TextLength; $log.ScrollToCaret()
    }
    if($OutText -match 'Previous plugin backed up|Installation successful') { $status.Text = 'Finalizing installation...' }
    elseif($OutText -match 'Installing precompiled') { $status.Text = 'Installing the validated precompiled plugin...' }
    elseif($OutText -match 'Compile \[x64\]|Building UnrealEditor|Building plugin') { $status.Text = 'Compiling the Unreal Engine plugin...' }
    elseif($OutText -match 'Running AutomationTool') { $status.Text = 'Starting Unreal Build Tool...' }
}
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 400
$timer.Add_Tick({
    Refresh-Log
    if($script:Worker -and $script:Worker.HasExited) {
        $timer.Stop()
        $Code = $null
        try {
            $script:Worker.WaitForExit()
            $Code = $script:Worker.ExitCode
        } catch {
            # Windows PowerShell may lose the process handle after exit.
        }
        Refresh-Log
        $Outcome = Get-InstallOutcome $script:ResultPath $script:Selection.Version $script:Selection.Mode $script:Selection.Project $Code
        $script:Running = $false
        $script:Worker.Dispose(); $script:Worker = $null
        $progress.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
        $progress.MarqueeAnimationSpeed = 0
        if($Outcome.Status -eq 'success') {
            $progress.Value = 100
            $finishSummary.Text = "Plugin installed for Unreal Engine $($script:Selection.Version). Restart Unreal Engine to use the new Revision Control features."
            Set-Page 'Finish'
        } else {
            $progress.Value = 0
            $status.ForeColor = if($Outcome.Status -eq 'failure') { $red } else { $muted }
            $status.Text = if($Outcome.Status -eq 'failure'){ 'Installation failed. See the log below.' }
                           elseif($Outcome.Status -eq 'cancelled'){ 'Installation cancelled.' }
                           else { 'Installation outcome unverified. See the log below.' }
            $log.AppendText($nl + $nl + $Outcome.Message)
            $next.Enabled = $true; $next.Text = 'Close'; $back.Enabled = $true
        }
    }
})
function Start-Installation {
    if(!$licenseCheck.Checked -or !$betaCheck.Checked) { throw 'Both license and beta risk consent are required.' }
    $Selection = Validate-Selection
    if($Selection.Version -ne $script:Selection.Version) { throw 'Engine version changed. Review the license again.' }
    if($Selection.ExistingVersion) {
        $Answer = [System.Windows.Forms.MessageBox]::Show($form,"Update $($Selection.ExistingVersion)? The recognized previous plugin is backed up only after validation.",'Confirm update',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
        if($Answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }
    $script:Selection = $Selection
    $LogBase = Join-Path $env:LOCALAPPDATA 'UnrealGitSetup\Logs'
    $script:LogDirectory = Join-Path $LogBase ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,6))
    New-Item -ItemType Directory -Path $script:LogDirectory -Force | Out-Null
    $Receipt = Join-Path $script:LogDirectory 'Acceptance.json'
    Save-Acceptance $PSScriptRoot $Selection.Version $Receipt
    $script:Stdout = Join-Path $script:LogDirectory 'Build.log'; $script:Stderr = Join-Path $script:LogDirectory 'Errors.log'
    $script:ResultPath = Join-Path $script:LogDirectory 'Result.json'
    $PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $Installer = Join-Path $PSScriptRoot 'Install.ps1'
    $Arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $Installer + '" -ProjectRoot "' + $Selection.Project + '" -EngineVersion ' + $Selection.Version + ' -Mode ' + $Selection.Mode + ' -AcceptancePath "' + $Receipt + '" -AcceptUpdate'
    $Arguments += ' -ResultPath "' + $script:ResultPath + '"'
    if($Selection.Engine) { $Arguments += ' -EngineRoot "' + $Selection.Engine + '"' }
    $script:Worker = Start-Process -FilePath $PowerShell -ArgumentList $Arguments -WindowStyle Hidden -RedirectStandardOutput $script:Stdout -RedirectStandardError $script:Stderr -PassThru
    # Retain the native process handle immediately, when available, so ExitCode
    # remains accessible even if a fast worker exits before the next timer tick.
    try { $null = $script:Worker.Handle } catch {}
    $script:Running = $true
    $status.ForeColor = $ink; $status.Text = 'Preparing installation...'
    $progress.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee; $progress.MarqueeAnimationSpeed = 35
    $script:LastLog = ''; $log.Clear()
    Set-Page 'Progress'; $timer.Start()
}
$next.Add_Click({
    if($script:Running) { return }
    try {
        switch($script:CurrentPage) {
            'Paths' {
                $script:Selection = Validate-Selection
                if(!$script:Selection.EngineVerified) {
                    $Answer = [System.Windows.Forms.MessageBox]::Show($form,'Setup could not verify the installed engine BuildId. Only the precompiled package for your selected exact version will be installed. An incompatible package may prevent Unreal from loading the plugin. Continue?','Engine compatibility not verified',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
                    if($Answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
                }
                $script:LicenseInfo = Get-LicenseInfo $PSScriptRoot $script:Selection.Version
                $licenseTitle.Text = $script:LicenseInfo.Label
                $licenseSub.Text = 'Current EULA for both versions. Read both tabs or open the full offline PDF.'
                $licenseTermsBox.Text = $script:LicenseInfo.Terms
                $licenseTermsBox.SelectionStart = 0; $licenseTermsBox.ScrollToCaret()
                $script:EulaIndex = 0; $licenseTabs.SelectedTab=$eulaTab
                Show-LicensePageImage
                $licenseCheck.Checked = $false; $betaCheck.Checked = $false
                Set-Page 'License'
            }
            'License' {
                if(!$licenseCheck.Checked) { return }
                $betaBox.Text = $script:LicenseInfo.Beta; $betaBox.SelectionStart = 0; $betaBox.ScrollToCaret()
                $betaCheck.Checked = $false; Set-Page 'Beta'
            }
            'Beta' { Start-Installation }
            'Progress' { $form.Close() }
            'Finish' {
                if($launchCheck.Checked) {
                    if($script:Selection.Engine) {
                        $Editor = Join-Path $script:Selection.Engine 'Engine\Binaries\Win64\UnrealEditor.exe'
                        Start-Process -FilePath $Editor -ArgumentList ('"' + $script:Selection.ProjectFile + '"')
                    } else {
                        Start-Process -FilePath $script:Selection.ProjectFile
                    }
                }
                $form.Close()
            }
        }
    } catch { Show-Error $_.Exception.Message }
})
$back.Add_Click({
    if($script:Running){return}
    switch($script:CurrentPage) {
        'Version' { Set-Page 'Method' }
        'Paths' { Set-Page 'Version' }
        'License' { $licenseCheck.Checked=$false; $betaCheck.Checked=$false; Set-Page 'Paths' }
        'Beta' { $betaCheck.Checked=$false; Set-Page 'License' }
        'Progress' { $licenseCheck.Checked=$false; $betaCheck.Checked=$false; Set-Page 'Method' }
    }
})
$cancel.Add_Click({ if(!$script:Running) { $form.Close() } })
function Open-LogFolder { if($script:LogDirectory -and (Test-Path -LiteralPath $script:LogDirectory)){ Start-Process -FilePath explorer.exe -ArgumentList ('"' + $script:LogDirectory + '"') } }
$logButton.Add_Click({ Open-LogFolder }); $finishLog.Add_Click({ Open-LogFolder })
$form.Add_FormClosing({
    param($Sender,$EventArgs)
    if($script:Running) {
        $EventArgs.Cancel = $true
        [void][System.Windows.Forms.MessageBox]::Show($form,'Please let the installation complete.','Installation in progress',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)
    }
})
Set-Page 'Method'
$form.Add_Shown({
    Write-StartupLog 'Setup window shown.'
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    $form.ActiveControl = $precompiled
    $form.BringToFront(); $form.Activate(); $form.TopMost = $false
})
Write-StartupLog 'Entering WinForms message loop.'
[System.Windows.Forms.Application]::Run($form)
if($eulaPicture.Image) { $eulaPicture.Image.Dispose(); $eulaPicture.Image=$null }
$timer.Dispose(); $form.Dispose()
