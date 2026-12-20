# Hash the complete offline page copy, the displayed pages, and the supplemental terms.
function Get-TextHash([string]$Text) {
    $Hash = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($Hash.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-','').ToLowerInvariant() }
    finally { $Hash.Dispose() }
}
function Get-LicenseInfo([string]$Payload,[string]$Version) {
    if($Version -notin @('5.8.4','5.9.0')) { throw 'Unsupported license version.' }
    # The combined product contains two engine releases; the newer EULA applies
    # to its included licensed technology (Epic EULA, section 8(a)).
    $Url = 'https://www.unrealengine.com/eula/unrealengine'
    $Label = 'Unreal Engine EULA (December 10, 2026)'
    $ExpectedPages = 13
    $LicenseDir = Join-Path $Payload 'Licenses'
    $Official = Join-Path $LicenseDir 'UE-5.9.0.pdf'
    $PageDir = Join-Path $LicenseDir 'UE-5.9.0'
    if(!(Test-Path -LiteralPath $Official -PathType Leaf)) { throw 'The offline Epic EULA is missing.' }
    $Pages = @()
    for($i=1;$i -le $ExpectedPages;$i++) {
        $Page = Join-Path $PageDir ('page-{0:00}.jpg' -f $i)
        if(!(Test-Path -LiteralPath $Page -PathType Leaf)) { throw "EULA page $i is missing." }
        $Pages += $Page
    }
    $Terms = Get-Content -LiteralPath (Join-Path $LicenseDir 'PluginTerms-DRAFT.txt') -Raw -Encoding UTF8
    $Beta = Get-Content -LiteralPath (Join-Path $LicenseDir 'BetaNotice.txt') -Raw -Encoding UTF8
    $Hashes = @( (Get-FileHash -LiteralPath $Official -Algorithm SHA256).Hash )
    foreach($Page in $Pages) { $Hashes += (Get-FileHash -LiteralPath $Page -Algorithm SHA256).Hash }
    return @{ Label=$Label; Url=$Url; PdfPath=$Official; Pages=$Pages; Terms=$Terms; Beta=$Beta; Full=$true; LicenseHash=(Get-TextHash (($Hashes -join "`n")+"`n"+$Terms)); BetaHash=(Get-TextHash $Beta) }
}
function Save-Acceptance([string]$Payload,[string]$Version,[string]$Path) {
    $Info = Get-LicenseInfo $Payload $Version
    $Record = [ordered]@{
        setupVersion='1.0.0-beta.1-RC3'; engineVersion=$Version
        licenseName=$Info.Label; officialUrl=$Info.Url; fullOfflinePageCopyIncluded=$Info.Full
        licenseHash=$Info.LicenseHash; betaHash=$Info.BetaHash
        licenseAccepted=$true; betaRiskAccepted=$true
        acceptedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    $Record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Path -Encoding UTF8
}
function Assert-Acceptance([string]$Payload,[string]$Version,[string]$Path) {
    if(!$Path -or !(Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'License and beta risk confirmation are required. Launch the setup wizard.' }
    $Record = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $Info = Get-LicenseInfo $Payload $Version
    if($Record.engineVersion -cne $Version -or $Record.setupVersion -cne '1.0.0-beta.1-RC3' -or
       $Record.licenseAccepted -ne $true -or $Record.betaRiskAccepted -ne $true -or
       $Record.licenseHash -cne $Info.LicenseHash -or $Record.betaHash -cne $Info.BetaHash) {
        throw 'License/risks were not accepted for this selected version and exact terms.'
    }
}
