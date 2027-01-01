#Requires -Version 7
<#
.SYNOPSIS
    Applies Remora in a Hyper-V test VM and checks the result. Exit code 0 = every check passed.

.DESCRIPTION
    Phases, each one started from a checkpoint:

    Apply    clean checkpoint -> unit tests -> apply -> restart -> the finishing task runs by itself -> end state, status.
             When all checks pass, the VM is saved as checkpoint 'remora-applied', which the other phases start from.
    Update   remora-applied -> updates run -> restart -> status right away (what did Windows undo?) -> the finishing task repairs
             it by itself -> restart -> end state, status. Fails when no cumulative update is pending: then only 'updates run'
             itself and the pause after it were tested.
    Revert   remora-applied -> revert everything -> two restarts -> compare with the clean Windows from before the apply.

    Needs a member of Hyper-V Administrators and a VM as described in AGENTS.md. Results: summary.json and one log per step in -OutDir.

.EXAMPLE
    pwsh -File tests\vm\Invoke-VmTest.ps1 -Phase Apply,Revert
#>
param(
    [string[]]$Phase = @('Apply'),
    [string]$VMName = 'windowstest-2612-hv',
    [string]$Checkpoint = 'clean-defender-off-UAC-off',
    [string]$UpdateMatch = '\(\d{5}\.\d+\)',          # titles end in the new build: '2026-12 Security Update (KB5143579) (26300.10251)'
    [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$Phase = @($Phase | ForEach-Object { $_ -split ',' } | Where-Object { $_ })      # through pwsh -File, a list arrives as one string
foreach ($p in $Phase) { if ($p -notin 'Apply', 'Update', 'Revert') { throw "Unknown phase '$p'." } }
$repo = Split-Path (Split-Path $PSScriptRoot)
if (-not $OutDir) { $OutDir = Join-Path $repo ('out\vm\{0:yyyyMMdd-HHmmss}-{1}' -f (Get-Date), ($Phase -join '-').ToLowerInvariant()) }
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
[void](New-Item -ItemType Directory -Force $OutDir)
$password = if ($env:REMORA_VM_PASSWORD) { $env:REMORA_VM_PASSWORD } else { '1' }
$script:Cred = [pscredential]::new('.\admin', (ConvertTo-SecureString $password -AsPlainText -Force))
. (Join-Path $PSScriptRoot 'Guest.ps1')
. (Join-Path $repo 'engine\Common.ps1')                  # Get-Prop, used by Parity.ps1
. (Join-Path $repo 'tools\Parity.ps1')
$exceptions = Import-PowerShellDataFile (Join-Path $repo 'tests\parity\not-ported.psd1')
$applied = 'remora-applied'
# Windows sets this again at every restart, with or without Remora.
$resetAtStart = 'value|HKCU\System\GameConfigStore|GameDVR_Enabled'

# What stays different after a revert, and why. Like = pattern over 'kind|path|name'.
$revertKnown = @(
    'file|%WinDir%\InboxApps\*'                                                    # deleted installers are not restored
    'value|HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy|VerifiedAndReputablePolicyState'   # restored, then Windows sets it at the restart
    'value|HKCU\System\GameConfigStore|GameDVR_FSEBehaviorMode'                    # same
    'value|*\UnattendSettings\SQMClient|CEIPEnabled'                               # Windows creates it
)

$summary = [ordered]@{ Started = (Get-Date).ToString('o'); VM = $VMName; Commit = (git -C $repo describe --always --dirty); Phases = [ordered]@{} }
$script:Checks = @()
function Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    $script:Checks += [ordered]@{ Phase = $script:Current; Name = $Name; Ok = $Ok; Detail = $Detail }
    Write-Host ('         {0}  {1}{2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $(if ($Detail) { "  ($Detail)" })) -ForegroundColor $(if ($Ok) { 'Green' } else { 'Red' })
}
function Get-Failed { param($Lines) @($Lines | Where-Object { $_ -match '\[ERROR\]|not verified after apply' }) }
function Get-Drift { param($Lines) @($Lines | Where-Object { $_ -match '^\[DRIFT' }) }
function Show-Entry { param($List) ($List | ForEach-Object { "$($_.path)|$($_.name) $($_.reason) $($_.actual)" }) -join '; ' }
function Test-Applied {
    # The state every machine must be in after an apply, whatever happened to it in between.
    param([string]$Tag)
    $e = Get-EndState "$Tag-endstate"
    $new = @($e.Mismatches | Where-Object { -not (Get-ParityException $_ $exceptions) -and ('{0}|{1}|{2}' -f $_.kind, $_.path, $_.name) -ne $resetAtStart })
    Check "$Tag : end state" ($new.Count -eq 0 -and $e.Counts.error -eq 0) "$($e.Counts.ok) of $($e.Counts.checked)$(if ($new) { '; ' + (Show-Entry $new) })"
    $f = Get-GuestFacts
    Check "$Tag : no Defender, OneDrive, Edge or Widgets process" ($f.Processes.Count -eq 0) ($f.Processes -join ', ')
    Check "$Tag : 5 cabs installed" ($f.Cabs -eq 5) "$($f.Cabs)"
    Check "$Tag : no removed app came back" ($f.Returned.Count -eq 0) ($f.Returned -join ', ')
    $s = Invoke-Remora "$Tag-status" 'status -Profile playbook'
    Check "$Tag : status finds everything in place" ($s.Code -eq 0 -and @($s.Lines | Where-Object { $_ -match ' 0 DRIFTED since last apply, 0 not applied' }).Count -eq 1) (@($s.Lines | Where-Object { $_ -match '^\[(DRIFT|NOT SET|UNKNOWN)' }) -join '; ')
    $retry = @(Invoke-Guest { (Get-Content C:\ProgramData\Remora\state.json -Raw | ConvertFrom-Json).Retry.PSObject.Properties | ForEach-Object Name })
    Check "$Tag : nothing left to retry" ($retry.Count -eq 0) ($retry -join ', ')
    $h = @(Invoke-Guest { & "$env:SystemRoot\System32\Dism.exe" /English /Online /Cleanup-Image /ScanHealth })
    Check "$Tag : the component store is healthy" (@($h | Where-Object { $_ -match 'No component store corruption detected' }).Count -eq 1) (@($h | Where-Object { $_ -match 'component store|Error' }) -join ' ')
    return $f
}

function Invoke-ApplyPhase {
    Restore-Guest $Checkpoint
    Copy-Repo $repo
    $t = Invoke-GuestTask 'unit-tests' 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\remora\tests\Invoke-Tests.ps1' -Minutes 10
    Check 'unit tests' ($t.Code -eq 0) (@($t.Lines | Where-Object { $_ -match '^\s*FAIL|passed, \d+ failed' }) -join '; ')
    $clean = Get-EndState 'clean-endstate'
    Invoke-Guest { param($json) Set-Content C:\remora-test\clean-endstate.json $json -Encoding utf8 } ($clean.Mismatches | ConvertTo-Json -Depth 5 -Compress)      # Revert compares with it
    $a = Invoke-Remora 'apply' 'apply -Profile playbook -Yes'
    # Windows blocks some values until the restart, which ones differs per build. Test-Applied checks that nothing of this is left.
    $waits = @($a.Lines | ForEach-Object { if ($_ -match '\[WARN\] (\S+): not verified after apply') { $Matches[1] } })
    $bad = @($a.Lines | Where-Object { $_ -match 'requirement not met' })
    $summary.WaitedForRestart = $waits
    Check 'apply ran to the end' ($bad.Count -eq 0 -and @($a.Lines | Where-Object { $_ -match '\] Run \S+: \d+ applied/verified' }).Count -eq 1) "$($a.Seconds) s; waits for the restart: $($waits -join ', ') $($bad -join '; ')"
    Restart-Guest
    Check 'the finishing task ran after the restart' (Wait-Finish)
    $f = Test-Applied 'applied'
    $writable = Invoke-Guest { [bool]((Get-Acl 'C:\Program Files\Remora').Access | Where-Object { "$($_.IdentityReference)" -match '\\Users$' -and "$($_.FileSystemRights)" -match 'Write|Modify|FullControl' }) }
    Check 'the copy for the tasks is not writable for users' (-not $writable)
    if (@($script:Checks | Where-Object { $_.Phase -eq 'Apply' -and -not $_.Ok }).Count -eq 0) { Save-Guest $applied "$($summary.Commit), build $($f.Build), $(Get-Date -Format 'yyyy-MM-dd HH:mm')" }
    else { Say "not saved as '$applied', because a check failed" }
}

function Invoke-UpdatePhase {
    Restore-Guest $applied
    Copy-Repo $repo
    $before = Get-GuestFacts
    $u = Invoke-Remora 'updates-run' 'updates run -Yes -NoRestart' -Minutes 90
    $done = @($u.Lines | ForEach-Object { if ($_ -match '\[OK\] Installed: (.+)$') { $Matches[1] } })
    $summary.Update = $done
    Check 'updates run' ($u.Code -eq 0) ("$($u.Seconds) s; $($done -join '; ') " + (@($u.Lines | Where-Object { $_ -match '\[ERROR\]' }) -join '; '))
    $ok = @($done | Where-Object { $_ -match $UpdateMatch }).Count -gt 0
    if (-not $ok) {
        $p = Invoke-Remora 'updates-status' 'updates status'
        Check 'updates are paused again' (@($p.Lines | Where-Object { $_ -match 'PAUSED until 2038' }).Count -eq 1) ($p.Lines -join ' ')
    }
    Check 'a cumulative update was pending and installed' $ok
    if (-not $ok) { return }
    Restart-Guest -Minutes 60
    # Before the tasks start (3 minutes after the start), so that this shows what Windows did.
    $e = Get-EndState 'updated-endstate'
    $s = Invoke-Remora 'updated-status' 'status -Profile playbook'
    $after = Get-GuestFacts
    Check 'the build went up' ($after.Build -ne $before.Build) "$($before.Build) -> $($after.Build)"
    $new = @($e.Mismatches | Where-Object { -not (Get-ParityException $_ $exceptions) })
    $drift = Get-Drift $s.Lines
    $summary.Drift = @{ Status = $drift; EndState = @($new); Facts = $after }
    $new = @($new | Where-Object { ('{0}|{1}|{2}' -f $_.kind, $_.path, $_.name) -ne $resetAtStart })
    Say "Windows undid: $($new.Count) end state entries, $($drift.Count) tweaks"; $drift | ForEach-Object { Write-Host "         $_" }
    Check 'status sees it when the end state changed' ($new.Count -eq 0 -or $s.Code -eq 1) (Show-Entry $new)
    Check 'the finishing task ran after the update' (Wait-Finish -Minutes 20)
    $p = Invoke-Remora 'updates-status' 'updates status'
    Check 'updates are paused again' (@($p.Lines | Where-Object { $_ -match 'PAUSED until 2038' }).Count -eq 1) ($p.Lines -join ' ')
    Restart-Guest
    [void](Test-Applied 'repaired')
}

function Invoke-RevertPhase {
    Restore-Guest $applied
    Copy-Repo $repo
    $r = Invoke-Remora 'revert' 'revert -Only * -Yes'
    # Windows Update does not deliver the Internet Explorer capability on build 26300, on an untouched Windows either.
    $bad = @(Get-Failed $r.Lines | Where-Object { $_ -notmatch 'feat\.internet-explorer-capability' })
    Check 'revert' ($bad.Count -eq 0) ("$($r.Seconds) s" + $(if ($bad) { '; ' + ($bad -join '; ') }))
    Restart-Guest
    Start-Sleep -Seconds 60                               # the Defender repair task starts 30 s after the start
    Restart-Guest
    Start-Sleep -Seconds 30
    $f = Get-GuestFacts
    Check 'reverted: Defender protects in real time' $f.RealTime
    Check 'reverted: no cab left' ($f.Cabs -eq 0) "$($f.Cabs)"
    $left = Invoke-Guest { $s = Get-Content C:\ProgramData\Remora\state.json -Raw | ConvertFrom-Json; @($s.Applied.PSObject.Properties).Count + @($s.Retry.PSObject.Properties).Count }
    Check 'reverted: no tweak recorded, no finishing task' ($left -eq 0 -and -not $f.FinishTask) "$left recorded"
    # An entry counts when its actual state is not the one of the clean Windows. An empty key left behind does not matter.
    $text = { param($m) '{0}|{1}|{2}' -f $m.kind, $m.path, $m.name }
    $state = { param($m) if ($m.reason -in 'key missing', 'value missing') { 'absent' } else { "$($m.reason) $($m.actual)" } }
    $clean = @{}; Invoke-Guest { Get-Content C:\remora-test\clean-endstate.json -Raw -Encoding utf8 } | ConvertFrom-Json | ForEach-Object { $clean[(& $text $_)] = & $state $_ }
    $now = @{}; (Get-EndState 'reverted-endstate').Mismatches | ForEach-Object { $now[(& $text $_)] = & $state $_ }
    $diff = @(@($clean.Keys) + @($now.Keys) | Sort-Object -Unique | Where-Object { $clean[$_] -ne $now[$_] })
    $new = @($diff | Where-Object { $d = $_; @($revertKnown | Where-Object { $d -like $_ }).Count -eq 0 })
    Check 'reverted: like the clean Windows' ($new.Count -eq 0) "$($diff.Count - $new.Count) known differences$(if ($new) { '; ' + (($new | ForEach-Object { "$_ clean '$($clean[$_])' now '$($now[$_])'" }) -join '; ') })"
}

foreach ($p in $Phase) {
    $script:Current = $p; $sw = [Diagnostics.Stopwatch]::StartNew()
    Write-Host "=== $p" -ForegroundColor Cyan
    try { & "Invoke-${p}Phase" }
    catch { Check "phase $p ran to the end" $false "$($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)" }
    $summary.Phases[$p] = [int]$sw.Elapsed.TotalSeconds
}
$failed = @($script:Checks | Where-Object { -not $_.Ok })
$summary.Checks = $script:Checks; $summary.Passed = $script:Checks.Count - $failed.Count; $summary.Failed = $failed.Count
[IO.File]::WriteAllText((Join-Path $OutDir 'summary.json'), ($summary | ConvertTo-Json -Depth 8))
Say "$($summary.Passed) passed, $($failed.Count) failed; $OutDir"
exit $(if ($failed.Count) { 1 } else { 0 })
