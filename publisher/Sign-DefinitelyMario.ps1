# Publisher-only local signing. No keys are exported or copied. Run in Windows PowerShell.
param([string]$SetupPath)
$ErrorActionPreference = 'Stop'
if([string]::IsNullOrWhiteSpace($SetupPath)) {
    Add-Type -AssemblyName System.Windows.Forms
    $Dialog = New-Object System.Windows.Forms.OpenFileDialog
    $Dialog.Title='Select the final setup executable to sign'
    $Dialog.Filter='Windows setup (*.exe)|*.exe'
    $Dialog.CheckFileExists=$true
    if($Dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { $Dialog.Dispose(); return }
    $SetupPath=$Dialog.FileName
    $Dialog.Dispose()
}
$SetupPath=(Resolve-Path -LiteralPath $SetupPath).Path
if([IO.Path]::GetExtension($SetupPath) -ine '.exe') { throw 'Select the setup EXE.' }
$Sdk=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$SignTool=Get-ChildItem -LiteralPath $Sdk -Recurse -File -Filter 'signtool.exe' -ErrorAction SilentlyContinue |
    Where-Object { $_.Directory.Name -eq 'x64' } | Sort-Object FullName -Descending | Select-Object -First 1
if(!$SignTool) { throw 'Windows SDK SignTool was not found. Install the Windows SDK signing tools through Visual Studio Installer.' }
$Cert=Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
    Where-Object { $_.Subject -eq 'CN=Definitely Mario' -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) } |
    Sort-Object NotAfter -Descending | Select-Object -First 1
if(!$Cert) {
    $Cert=New-SelfSignedCertificate -Subject 'CN=Definitely Mario' -Type CodeSigningCert -CertStoreLocation 'Cert:\CurrentUser\My' -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddYears(2)
}
& $SignTool.FullName sign /s My /sha1 $Cert.Thumbprint /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 /d 'Git for Unreal Engine' $SetupPath
if($LASTEXITCODE -ne 0) { throw "Signing failed (exit code $LASTEXITCODE)." }
$Signature=Get-AuthenticodeSignature -LiteralPath $SetupPath
if(!$Signature.SignerCertificate -or $Signature.SignerCertificate.Thumbprint -ne $Cert.Thumbprint) { throw 'The expected signing certificate was not found in the signature.' }
$Hash=(Get-FileHash -LiteralPath $SetupPath -Algorithm SHA256).Hash.ToLowerInvariant()
$HashFile="$SetupPath.sha256"
"$Hash  $([IO.Path]::GetFileName($SetupPath))" | Set-Content -LiteralPath $HashFile -Encoding ASCII
Write-Host "Publisher signature added: $($Cert.Subject)" -ForegroundColor Green
Write-Host "Certificate thumbprint: $($Cert.Thumbprint)"
Write-Host "Windows trust status: $($Signature.Status) (self-signed certificates are not publicly trusted)."
Write-Host "SHA-256: $Hash"
Write-Host "Checksum file: $HashFile"
Write-Host 'Keep the private key in your local certificate store. Do not upload it or ask users to import it.'
