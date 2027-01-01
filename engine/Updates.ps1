# Windows updates: pause, resume, and 'updates run', which resumes, installs, restarts, repairs what the update undid and pauses again.

$script:PauseTweak = 'upd.pause-2038'
$script:UpgradeCategory = '3689bdc8-b205-4af4-8d4a-a63924c5e9d5'     # a new Windows version, such as 25H2

# ---------- the pause ----------

function Get-PauseScript { return (& (Join-Path $script:Root 'engine\scripts\UpdatePause.ps1')) }
function Test-UpdatePause { return ((& (Get-PauseScript).Test @{ }).Status -eq 'Applied') }
function Set-UpdatePause { & (Get-PauseScript).Apply @{ } $null }
function Clear-UpdatePause { & (Get-PauseScript).Undo @{ } $null }

function Get-PauseEnd {
    # When the current pause ends, also one made in Settings; $null when updates are not paused.
    $v = Get-Prop (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue) 'PauseUpdatesExpiryTime'
    $end = [datetimeoffset]::MinValue
    if ($v -and [datetimeoffset]::TryParse([string]$v, [ref]$end) -and $end -gt [datetimeoffset]::Now) { return $end }
    return $null
}

# ---------- which Windows is this ----------

function Get-BuildText {
    $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    return "$($v.CurrentBuild).$($v.UBR)"
}

function ConvertFrom-FileTimeParts {
    # The registry returns a DWORD as a signed number.
    param([int]$High, [int]$Low)
    return [datetime]::FromFileTime([BitConverter]::ToInt64([BitConverter]::GetBytes($Low) + [BitConverter]::GetBytes($High), 0))
}

function Get-PatchDate {
    # When the newest cumulative update was installed; $null when there is none.
    $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages')
    if (-not $root) { return $null }
    try {
        $dates = @(foreach ($n in $root.GetSubKeyNames()) {
                if ($n -notlike 'Package_for_RollupFix~*') { continue }
                $k = $root.OpenSubKey($n)
                if (-not $k) { continue }
                try { if ($k.GetValue('CurrentState') -eq 0x70) { ConvertFrom-FileTimeParts $k.GetValue('InstallTimeHigh') $k.GetValue('InstallTimeLow') } }
                finally { $k.Close() }
            })
    }
    finally { $root.Close() }
    return ($dates | Sort-Object -Descending | Select-Object -First 1)
}

function Write-PatchStatus {
    $date = Get-PatchDate
    if (-not $date) { Write-Host "Windows $(Get-BuildText), no cumulative update found."; return }
    $days = [int][Math]::Floor(((Get-Date) - $date).TotalDays)
    Write-Host ('Windows {0}, last cumulative update {1} day(s) ago.' -f (Get-BuildText), $days)
    # Windows gets a security update every month.
    if ($days -gt 35 -and (Get-PauseEnd)) { Write-Host 'Security updates are probably waiting. Run: remora.ps1 updates run' -ForegroundColor Yellow }
}

# ---------- finding and installing ----------

function Find-Updates {
    $session = New-Object -ComObject Microsoft.Update.Session
    $items = @(foreach ($u in $session.CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0').Updates) {
            @{ Title = [string]$u.Title; Type = [int]$u.Type; Optional = [bool]$u.BrowseOnly; Categories = @($u.Categories | ForEach-Object { [string]$_.CategoryID }); Update = $u }
        })
    return @{ Session = $session; Items = $items }
}

function Get-UpdateSkipReason {
    # Why 'updates run' leaves an update out, or '' when it installs it.
    param([hashtable]$Item)
    if ($Item.Type -eq 2) { return 'driver' }
    if ($Item.Categories -contains $script:UpgradeCategory) { return 'new Windows version' }
    if ($Item.Optional) { return 'optional preview' }
    return ''
}

function Install-Updates {
    # Returns @{ RebootRequired; Results = @( @{ Title; Ok; Code } ) }.
    param($Session, [object[]]$Items)
    $list = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($i in $Items) { if (-not $i.Update.EulaAccepted) { $i.Update.AcceptEula() }; [void]$list.Add($i.Update) }
    $d = $Session.CreateUpdateDownloader(); $d.Updates = $list
    Write-Log INFO 'Downloading. A cumulative update can take a while.'
    [void]$d.Download()
    $ready = New-Object -ComObject Microsoft.Update.UpdateColl
    $results = @()
    foreach ($i in $Items) {
        if ($i.Update.IsDownloaded) { [void]$ready.Add($i.Update) } else { $results += @{ Title = $i.Title; Ok = $false; Code = 'not downloaded' } }
    }
    if ($ready.Count -eq 0) { return @{ RebootRequired = $false; Results = $results } }
    Write-Log INFO 'Installing.'
    $n = $Session.CreateUpdateInstaller(); $n.Updates = $ready
    $r = $n.Install()
    for ($x = 0; $x -lt $ready.Count; $x++) {
        $one = $r.GetUpdateResult($x)     # ResultCode 2 = installed, 3 = installed with errors, 4 = failed, 5 = stopped
        $results += @{ Title = [string]$ready.Item($x).Title; Ok = ($one.ResultCode -eq 2); Code = ('result {0}, 0x{1:X8}' -f $one.ResultCode, $one.HResult) }
    }
    return @{ RebootRequired = [bool]$r.RebootRequired; Results = $results }
}

function Test-UpdateRestartPending { return [bool](New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired }

function Start-UpdateRestart {
    & "$env:SystemRoot\System32\shutdown.exe" /r /t 60 /c 'Remora: restart to finish the Windows updates'
    if ($LASTEXITCODE -ne 0) { Write-Log WARN "Windows did not accept the restart (shutdown exit $LASTEXITCODE). Restart yourself." }
    else { Write-Log INFO 'Windows restarts in 60 seconds. To stop that: shutdown /a' }
}

function Repair-UpdateSettings {
    # A search alone already changes an update setting (upd.register-au-off).
    [void](Invoke-Apply -DriftOnly -Yes -NoExplorerRestart -Only 'upd.*')
}

function Invoke-UpdateRun {
    param([switch]$Yes, [switch]$NoRestart, [switch]$DryRun)
    Assert-Admin
    Enter-RemoraLock
    if (Test-UpdateRestartPending) { throw 'Windows is waiting for a restart to finish earlier updates. Restart, then run this again.' }
    $managed = (Get-State).Applied.ContainsKey($script:PauseTweak)
    if (-not $managed -and (Get-PauseEnd)) {
        # Paused in Settings: take it over first, so that 'revert' can bring that pause back.
        [void](Invoke-Apply -Only $script:PauseTweak -Yes -NoFinish)
        $managed = $true
    }
    $waiting = $false
    try {
        Clear-UpdatePause          # Windows Update finds nothing while it is paused
        Write-Log INFO 'Looking for Windows updates.'
        $found = Find-Updates
        $take = @()
        foreach ($i in $found.Items) {
            $why = Get-UpdateSkipReason $i
            if ($why) { Write-Log INFO "Left out ($why): $($i.Title)" } else { $take += $i; Write-Log INFO "To install: $($i.Title)" }
        }
        if ($take.Count -eq 0) { Write-Log OK 'No updates to install.'; Repair-UpdateSettings; return 0 }
        if ($DryRun) { Repair-UpdateSettings; return 0 }
        if (-not $Yes) {
            Write-Host $(if ($NoRestart) { 'You restart Windows yourself if an update needs it.' } else { 'Windows restarts by itself if an update needs it. Save your work.' }) -ForegroundColor Yellow
            if ((Read-Host 'Type YES to install') -cne 'YES') { Write-Log WARN 'Aborted.'; Repair-UpdateSettings; return 2 }
        }
        $before = Get-BuildText
        $r = Install-Updates $found.Session $take
        foreach ($x in $r.Results) { if ($x.Ok) { Write-Log OK "Installed: $($x.Title)" } else { Write-Log ERROR "Not installed ($($x.Code)): $($x.Title)" } }
        $code = $(if (@($r.Results | Where-Object { -not $_.Ok }).Count -gt 0) { 1 } else { 0 })
        if ($r.RebootRequired) {
            # The finishing task does the rest after the restart: repair what the update undid, the pause included.
            $state = Get-State
            $state.Update = @{ Build = $before; Titles = (@($r.Results | Where-Object { $_.Ok } | ForEach-Object { $_.Title }) -join '; ') }
            Register-Finish $state
            Save-State $state
            $waiting = $true
            Write-Log INFO "About 3 minutes after the restart, the task $script:FinishTask repairs what the update changed$(if ($managed) { ' and pauses updates again' })."
            if ($NoRestart) { Write-Log WARN 'Restart Windows to finish the updates. Until then they are not paused.' } else { Start-UpdateRestart }
        }
        elseif (@($r.Results | Where-Object { $_.Ok }).Count -gt 0) {
            if ((Invoke-Apply -DriftOnly -Yes -NoExplorerRestart) -ne 0) { $code = 1 }
        }
        return $code
    }
    finally {
        # Also after an error or Ctrl+C.
        if ($managed -and -not $waiting -and -not (Test-UpdatePause)) { Set-UpdatePause; Write-Log INFO 'Windows Update is paused again.' }
    }
}

function Complete-UpdateRun {
    # Called by the first run of the finishing task after the restart.
    param($State)
    $u = Get-Prop $State 'Update'
    if (-not $u) { return }
    Write-Log OK "Windows updates finished. Build before: $($u.Build), now: $(Get-BuildText). Installed: $($u.Titles)"
    $State.Remove('Update')
}

function Invoke-Updates {
    param([ValidateSet('run', 'pause', 'resume', 'status')][string]$Mode, [switch]$Yes, [switch]$NoRestart, [switch]$DryRun)
    switch ($Mode) {
        'run' { return (Invoke-UpdateRun -Yes:$Yes -NoRestart:$NoRestart -DryRun:$DryRun) }
        'status' {
            $end = Get-PauseEnd
            if ($end) { Write-Host "Windows Update is PAUSED until $($end.ToString('yyyy-MM-dd'))." } else { Write-Host 'Windows Update is not paused.' }
            Write-PatchStatus
            $u = Get-Prop (Get-State) 'Update'
            if ($u) { Write-Host "Waiting for the restart, or for the task $script:FinishTask after it: $($u.Titles)" -ForegroundColor Yellow }
            return 0
        }
        'pause' { return (Invoke-Apply -Only $script:PauseTweak -Yes) }
        'resume' {
            Assert-Admin
            Clear-UpdatePause
            Write-Log OK 'Update pause cleared. Run Windows Update now; afterwards run: remora.ps1 apply -DriftOnly, then: remora.ps1 updates pause'
            return 0
        }
    }
}
