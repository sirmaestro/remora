<#
.SYNOPSIS
    Windows 11 (24H2+) debloat / tweak CLI. Declarative catalog, snapshots, drift detection.

.DESCRIPTION
    remora.ps1 <command> [options]

    list      [-Profile P] [-Only ids] [-Category pfx]      list catalog tweaks
    validate                                                  check catalog + profiles for errors
    plan      [-Profile P] [-Only ids] [-Detail]            dry run: shows what would change (never writes)
    apply     [-Profile P] [-Only ids] [-Yes] [-DriftOnly]  apply pending tweaks (needs admin); snapshots first
              [-Skip ids]                                    leave these out, e.g. -Skip svc.xbox-services (also for list and plan)
    status    [-Profile P]                                   report tweaks that Windows reverted (drift)
    revert    [-Run <id|last>] [-Only ids] [-Yes]           restore the state captured before apply
    schedule  -Profile P | -Remove                           run 'apply -DriftOnly' at startup/logon as SYSTEM
    updates   run [-Yes] [-NoRestart] [-DryRun]              resume, install the updates, restart, repair what they undid, pause again
              pause | resume | status                        pause Windows Update to 2038 / clear the pause
    apps      [-Group a,b|all] [-DryRun] [-NoAssociations] [-KeepDesktopShortcuts]
                                                              install app groups (apps\groups\*.json) with winget; no -Group = base + a menu
    weekly    on [-Sweep] | off | run | status               update all apps every Sunday; -Sweep also removes apps Windows brought back
    backup    plan | export | import  -Path <folder>         save files and app settings before a reinstall, and put them back
              [-Include Files,Apps] [-ExtraPath dir] [-MaxFileMB n] [-IncludeSecrets] [-DryRun] [-Overwrite]
    finish                                                    what the task Remora-Finish runs after the restart; it removes itself

    Ids accept wildcards, e.g. -Only 'priv.*,svc.diagtrack'. -Category takes the id prefix (priv, svc, appx...).
    Once a month:  updates run.  It leaves out drivers, optional previews and new Windows versions.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('help', 'list', 'validate', 'plan', 'apply', 'status', 'revert', 'schedule', 'updates', 'apps', 'weekly', 'backup', 'finish')]
    [string]$Command = 'help',
    [Parameter(Position = 1)][string]$Arg,
    [string]$Profile,
    [string[]]$Only,
    [string[]]$Category,
    [string[]]$Skip,
    [string]$Run,
    [switch]$Yes,
    [switch]$DriftOnly,
    [switch]$Detail,
    [switch]$PendingOnly,
    [switch]$NoExplorerRestart,
    [switch]$Force,
    [switch]$Remove,
    [switch]$Quiet,
    [switch]$NoFinish,
    [switch]$NoRestart,
    [switch]$Sweep,
    [switch]$DryRun,
    [string[]]$Group,
    [switch]$NoAssociations,
    [switch]$KeepDesktopShortcuts,
    [string]$Path,
    [string[]]$Include,
    [string[]]$ExtraPath,
    [int]$MaxFileMB,
    [switch]$IncludeSecrets,
    [switch]$Overwrite
)

$ErrorActionPreference = 'Stop'
$script:Root = $PSScriptRoot
$script:EngineRoot = Join-Path $PSScriptRoot 'engine'

. (Join-Path $script:EngineRoot 'Common.ps1')
. (Join-Path $script:EngineRoot 'Hives.ps1')
. (Join-Path $script:EngineRoot 'TrustedInstaller.ps1')
foreach ($f in (Get-ChildItem (Join-Path $script:EngineRoot 'Actions') -Filter '*.ps1' | Sort-Object Name)) { . $f.FullName }
. (Join-Path $script:EngineRoot 'Catalog.ps1')
. (Join-Path $script:EngineRoot 'Snapshot.ps1')
. (Join-Path $script:EngineRoot 'Commands.ps1')
. (Join-Path $script:EngineRoot 'Upkeep.ps1')
. (Join-Path $script:EngineRoot 'Updates.ps1')

$script:Quiet = [bool]$Quiet
$code = 0
try {
    try { Initialize-DataDir }
    catch {
        # not elevated / ProgramData not writable: fall back to a per-user location for logs
        $script:DataDir = Join-Path $env:LOCALAPPDATA 'Remora'
        $script:RunsDir = Join-Path $script:DataDir 'runs'
        $script:LogDir = Join-Path $script:DataDir 'logs'
        $script:StateFile = Join-Path $script:DataDir 'state.json'
        Initialize-DataDir
    }
    if (Test-IsAdmin) { Protect-DataDir }
    switch ($Command) {
        'help' { Get-Help $PSCommandPath -Detailed | Out-String | Write-Host }
        'list' { Invoke-List -Profile $Profile -Only $Only -Category $Category -Skip $Skip }
        'validate' { $bad = Invoke-Validate; if ($bad -gt 0) { $code = 1 } }
        'plan' { $code = Invoke-Plan -Profile $Profile -Only $Only -Category $Category -Skip $Skip -Detail:$Detail -PendingOnly:$PendingOnly }
        'apply' { $code = Invoke-Apply -Profile $Profile -Only $Only -Category $Category -Skip $Skip -Yes:$Yes -DriftOnly:$DriftOnly -NoExplorerRestart:$NoExplorerRestart -Force:$Force -NoFinish:$NoFinish }
        'status' { $code = Invoke-Status -Profile $Profile -Only $Only -Category $Category }
        'revert' { $code = Invoke-Revert -Run $(if ($Run) { $Run } else { $Arg }) -Only $Only -Yes:$Yes }
        'schedule' { $code = Invoke-Schedule -Profile $Profile -Remove:$Remove }
        'updates' {
            if (-not $Arg) { throw "updates needs: run | pause | resume | status" }
            $code = Invoke-Updates -Mode $Arg -Yes:$Yes -NoRestart:$NoRestart -DryRun:$DryRun
        }
        'finish' { $code = Invoke-Finish }
        'weekly' { $code = Invoke-Weekly -Mode $Arg -Sweep:$Sweep }
        'apps' {
            $global:LASTEXITCODE = 0
            & (Join-Path $PSScriptRoot 'apps\Install-Apps.ps1') -Group $Group -DryRun:$DryRun -NoAssociations:$NoAssociations -KeepDesktopShortcuts:$KeepDesktopShortcuts -LogDir $script:LogDir
            $code = $LASTEXITCODE
        }
        'backup' {
            if ($Arg -notin @('plan', 'export', 'import')) { throw 'backup needs: plan | export | import' }
            $opt = @{ Action = $Arg; IncludeSecrets = $IncludeSecrets; DryRun = $DryRun; Overwrite = $Overwrite }
            if ($Path) { $opt.Path = $Path }
            if ($Include) { $opt.Include = @($Include | ForEach-Object { $_ -split ',' }) }     # through powershell -File, a list arrives as one string
            if ($ExtraPath) { $opt.ExtraPath = $ExtraPath }
            if ($MaxFileMB) { $opt.MaxFileMB = $MaxFileMB }
            $global:LASTEXITCODE = 0
            & (Join-Path $PSScriptRoot 'backup\Backup.ps1') @opt
            $code = $LASTEXITCODE
        }
    }
}
catch {
    Write-Log ERROR $_.Exception.Message
    if ($env:REMORA_DEBUG) { Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray }
    $code = 1
}
finally {
    Dismount-UserHives
}
exit $code
