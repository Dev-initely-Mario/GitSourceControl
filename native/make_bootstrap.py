from pathlib import Path
from base64 import b64encode
from zipfile import ZipFile, ZIP_DEFLATED
root = Path(__file__).resolve().parent.parent
payload = root / 'payload'
archive = root / 'native' / 'payload.zip'
with ZipFile(archive, 'w', compression=ZIP_DEFLATED, compresslevel=9) as z:
    for p in sorted(payload.rglob('*')):
        if p.is_file():
            assert not p.is_symlink()
            z.write(p, p.relative_to(payload).as_posix())
encoded = b64encode(archive.read_bytes()).decode('ascii')
bootstrap = r'''$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$Archive = Join-Path $Root 'payload.zip'
$Payload = Join-Path $Root 'payload'
$ExitCode = 0
$script:StartupLog = $null
function Write-StartupLog([string]$Message) {
    try {
        if(!$script:StartupLog) {
            $LogBase = Join-Path $env:LOCALAPPDATA 'UnrealGitSetup\Logs'
            New-Item -ItemType Directory -Path $LogBase -Force | Out-Null
            $script:StartupLog = Join-Path $LogBase ('Startup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $PID + '.log')
        }
        Add-Content -LiteralPath $script:StartupLog -Value ((Get-Date -Format 'HH:mm:ss.fff') + ' ' + $Message) -Encoding UTF8
    } catch {}
}
Write-StartupLog 'Started graphical setup launcher, Beta 1.0.0 RC2 (installation method and version tiles).'
try {
    Add-Type -AssemblyName System.Windows.Forms
    Write-StartupLog 'WinForms assembly loaded.'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.File]::WriteAllBytes($Archive,[Convert]::FromBase64String('PAYLOAD_BASE64'))
    [IO.Compression.ZipFile]::ExtractToDirectory($Archive,$Payload)
    Write-StartupLog 'Payload extracted. Loading setup UI.'
    & (Join-Path $Payload 'SetupUI.ps1')
    Write-StartupLog 'Setup UI closed.' 
} catch {
    $ExitCode = 1
    Write-StartupLog ('ERROR: ' + ($_ | Out-String))
    try {
        [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message,'Git for Unreal Engine - Setup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)
    } catch {}
} finally {
    # These are uniquely created by this executable, never user project paths.
    if(Test-Path -LiteralPath $Payload) { Remove-Item -LiteralPath $Payload -Recurse -Force -ErrorAction SilentlyContinue }
    if(Test-Path -LiteralPath $Archive) { Remove-Item -LiteralPath $Archive -Force -ErrorAction SilentlyContinue }
}
exit $ExitCode
'''.replace('PAYLOAD_BASE64',encoded)
script = bootstrap.replace('\n','\r\n').encode('utf-8-sig')
(root/'native'/'bootstrap.ps1').write_bytes(script)
(root/'native'/'bootstrap.h').write_text('#pragma once\nextern const unsigned char bootstrap_script[];\nextern const unsigned char bootstrap_script_end[];\n')
(root/'native'/'bootstrap.s').write_text('.section .rodata\n.balign 16\n.globl bootstrap_script\nbootstrap_script:\n.incbin "bootstrap.ps1"\n.globl bootstrap_script_end\nbootstrap_script_end:\n.section .note.GNU-stack,"",@progbits\n')
print(f"Payload: {archive.stat().st_size} bytes; bootstrap: {len(script)} bytes")
