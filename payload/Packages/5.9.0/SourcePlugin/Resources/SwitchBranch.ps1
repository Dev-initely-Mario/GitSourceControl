param(
    [Parameter(Mandatory=$true)][int]$EditorPid,
    [Parameter(Mandatory=$true)][string]$Git,
    [Parameter(Mandatory=$true)][string]$Repository,
    [Parameter(Mandatory=$true)][string]$Project,
    [Parameter(Mandatory=$true)][string]$Editor,
    [Parameter(Mandatory=$true)][string]$TargetRef
)
# Launched hidden by the editor. Never modify assets until that process has exited.
$ErrorActionPreference = 'Stop'
$EditorExited = $false

function Show-Error([string]$Message) {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show($Message, 'Git branch switch',
        [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
}

function Invoke-Git([string]$Directory, [string[]]$Arguments) {
    # Windows PowerShell 5.1 may treat native stderr as nonterminating errors.
    # Exit code, not stderr alone, determines Git success.
    $ErrorActionPreference = 'Continue'
    $ErrorFile = [System.IO.Path]::GetTempFileName()
    try {
        $Output = @(& $Git -C $Directory @Arguments 2>$ErrorFile)
        $Code = $LASTEXITCODE
        if ($Code -ne 0) {
            $Diagnostics = (Get-Content -LiteralPath $ErrorFile -Raw)
            throw "Git $($Arguments[0]) failed (exit $Code). $Diagnostics $($Output -join [Environment]::NewLine)"
        }
        return $Output
    } finally {
        Remove-Item -LiteralPath $ErrorFile -ErrorAction SilentlyContinue
    }
}

try {
    $Process = Get-Process -Id $EditorPid -ErrorAction SilentlyContinue
    if ($Process) {
        # If the user cancels the normal editor-close dialog, time out without switching.
        Wait-Process -Id $EditorPid -Timeout 180 -ErrorAction Stop
    }
    $EditorExited = $true

    if (!(Test-Path -LiteralPath $Git -PathType Leaf) -or
        !(Test-Path -LiteralPath $Project -PathType Leaf) -or
        !(Test-Path -LiteralPath $Editor -PathType Leaf)) {
        throw 'Git, the project file, or the editor executable is missing.'
    }

    $ProjectDirectory = Split-Path -Parent $Project
    $Prefix = (@(Invoke-Git $ProjectDirectory @('rev-parse','--show-prefix')) -join '')
    $PluginRelative = $Prefix + 'Plugins/GitSourceControl'
    $ProjectRelative = $Prefix + (Split-Path -Leaf $Project)

    # Recheck after the editor's normal shutdown. In particular, if its save
    # dialog persisted something, refuse to move branches.
    $Tracked = @(Invoke-Git $Repository @('status','--porcelain=v1','--untracked-files=no'))
    $Other = @(Invoke-Git $Repository @('status','--porcelain=v1','--untracked-files=all','--','.',":(exclude,top,literal)$PluginRelative"))
    if ($Tracked.Count -gt 0 -or $Other.Count -gt 0) {
        throw 'The repository is no longer clean. Commit or revert changes first. No branch switch was attempted.'
    }

    # Also refuse interrupted merges, rebases, cherry-picks and reverts.
    foreach ($Marker in @('MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD','rebase-apply','rebase-merge','sequencer','BISECT_LOG')) {
        $GitPath = (@(Invoke-Git $Repository @('rev-parse','--git-path',$Marker)) -join '')
        if (![System.IO.Path]::IsPathRooted($GitPath)) {
            $GitPath = Join-Path $Repository $GitPath
        }
        if (Test-Path -LiteralPath $GitPath) {
            throw 'A merge, rebase or other Git operation is in progress. Complete it before switching branches.'
        }
    }

    if ($TargetRef.StartsWith('refs/heads/')) {
        $Name = $TargetRef.Substring('refs/heads/'.Length)
        $IsRemote = $false
    } elseif ($TargetRef.StartsWith('refs/remotes/origin/')) {
        $Name = $TargetRef.Substring('refs/remotes/origin/'.Length)
        $IsRemote = $true
    } else {
        throw 'Unsupported branch reference.'
    }
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.StartsWith('-')) {
        throw 'Invalid branch name.'
    }

    # Confirm that the target still exists and contains the project. Refuse changes
    # to the installed plugin itself to avoid accidentally removing this tool.
    $null = Invoke-Git $Repository @('show-ref','--verify',$TargetRef)
    $null = Invoke-Git $Repository @('cat-file','-e',"${TargetRef}:$ProjectRelative")
    $PluginChanges = @(Invoke-Git $Repository @('diff','--name-only','HEAD',$TargetRef,'--',$PluginRelative))
    if ($PluginChanges.Count -gt 0) {
        throw 'The target branch changes the installed Git plugin. Switch using a separate worktree or remove the project-local plugin first.'
    }

    if ($IsRemote) {
        $null = Invoke-Git $Repository @('switch','--no-guess','--create',$Name,'--track',$TargetRef)
    } else {
        $null = Invoke-Git $Repository @('switch','--no-guess','--',$Name)
    }
} catch {
    Show-Error ($_.Exception.Message + [Environment]::NewLine +
        'No force, discard, reset, or automatic stash was used.')
} finally {
    # If closing was canceled, leave the original editor running.
    # Otherwise reopen the project even on a failed Git switch.
    if ($EditorExited -and (Test-Path -LiteralPath $Project) -and (Test-Path -LiteralPath $Editor)) {
        try {
            Start-Process -FilePath $Editor -ArgumentList ('"' + $Project + '"') -WorkingDirectory (Split-Path -Parent $Project)
        } catch {
            Show-Error ('Could not reopen the project. Please open it manually. ' + $_.Exception.Message)
        }
    }
}
