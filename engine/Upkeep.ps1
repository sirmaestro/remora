# Work that runs without you: the finishing task after the restart, and the weekly app update.

$script:StageDir = Join-Path $env:ProgramFiles 'Remora'
$script:FinishTask = 'Remora-Finish'
$script:WeeklyTask = 'Remora-Weekly'
$script:Lock = $null

# ---------- one run at a time ----------

function Enter-RemoraLock {
    # Two runs at once would overwrite each other's state.json and unload each other's user hives. Windows drops the lock when the process ends.
    param([int]$TimeoutMinutes = 15)
    if ($script:Lock) { return }
    Initialize-DataDir
    $file = Join-Path $script:DataDir 'lock'
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes); $told = $false
    while ($true) {
        try { $script:Lock = [IO.File]::Open($file, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None); return }
        catch [System.IO.IOException] {
            if ((Get-Date) -ge $deadline) { throw 'Another Remora run is still active. Try again when it has finished.' }
            if (-not $told) { Write-Log INFO 'Another Remora run is active (the finishing task after a restart, for example). Waiting for it...'; $told = $true }
            Start-Sleep -Seconds 2
        }
    }
}

function Exit-RemoraLock { if ($script:Lock) { $script:Lock.Close(); $script:Lock = $null } }

# ---------- scheduled tasks ----------

function Copy-Remora {
    # The tasks run elevated, so they must not use files that a normal user can change. They get their own copy in Program Files.
    param([switch]$IfPresent)
    if ($script:Root -eq $script:StageDir) { return }
    if ($IfPresent -and -not (Test-Path -LiteralPath $script:StageDir)) { return }
    New-Item -ItemType Directory -Force -Path $script:StageDir | Out-Null
    foreach ($d in 'apps', 'backup', 'catalog', 'engine', 'packages', 'profiles') {
        & "$env:SystemRoot\System32\robocopy.exe" (Join-Path $script:Root $d) (Join-Path $script:StageDir $d) /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "could not copy $d to $script:StageDir (robocopy exit $LASTEXITCODE)" }
    }
    foreach ($f in 'remora.ps1', 'LICENSE') { Copy-Item -LiteralPath (Join-Path $script:Root $f) -Destination $script:StageDir -Force }
}

function Register-RemoraTask {
    param([string]$Name, [string]$Arguments, $Trigger, $Principal, $Settings)
    Copy-Remora
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" {1}' -f (Join-Path $script:StageDir 'remora.ps1'), $Arguments)
    Register-ScheduledTask -TaskName $Name -Action $action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force -ErrorAction Stop | Out-Null
}

function Unregister-RemoraTask {
    param([string]$Name)
    Unregister-ScheduledTask -TaskName $Name -Confirm:$false -ErrorAction SilentlyContinue
}

function Register-StartupTask {
    # As SYSTEM, some minutes after the start and after each sign-in.
    param([string]$Name, [string]$Arguments, [string]$StartupDelay = 'PT3M', [string]$LogonDelay = 'PT5M')
    $boot = New-ScheduledTaskTrigger -AtStartup; $boot.Delay = $StartupDelay
    $logon = New-ScheduledTaskTrigger -AtLogOn; $logon.Delay = $LogonDelay
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
    Register-RemoraTask $Name $Arguments @($boot, $logon) $principal $settings
}

# ---------- finishing after the restart ----------
# Some values can only be set after a restart (UCPD blocks them until then), and Windows installs some apps again in the first
# days. The first run is a full drift pass. Later runs only look at tweaks marked Sweep in the catalog, so settings that you
# change yourself in the meantime stay yours. The task removes itself after 3 runs in a row with nothing to do, or 20 runs.

function Get-SweepIds { return @((Get-Catalog).Values | Where-Object { Get-Prop $_ 'Sweep' $false } | ForEach-Object { $_.Id }) }

function Register-Finish {
    param($State)
    $State.Finish = @{ Runs = 0; Clean = 0 }
    Register-StartupTask $script:FinishTask 'finish -Quiet'
}

function Invoke-Finish {
    Assert-Admin
    Enter-RemoraLock
    $state = Get-State
    $f = Get-Prop $state 'Finish' @{ Runs = 0; Clean = 0 }
    $first = [int]$f.Runs -eq 0
    $f.Runs = [int]$f.Runs + 1
    $state.Finish = $f
    Save-State $state          # counted before the work, so that a run that fails every time ends too
    if ($first) { [void](Invoke-Apply -DriftOnly -Yes -NoExplorerRestart) }
    else { [void](Invoke-Apply -DriftOnly -Yes -NoExplorerRestart -Only (Get-SweepIds)) }
    $state = Get-State
    if ($first) { Complete-UpdateRun $state }
    $state.Finish.Clean = $(if ($script:LastWork -eq 0) { [int]$state.Finish.Clean + 1 } else { 0 })
    if ($state.Finish.Clean -ge 3 -or $state.Finish.Runs -ge 20) {
        Write-Log OK "Finished after $($state.Finish.Runs) run(s); removing the task $script:FinishTask."
        $state.Remove('Finish')
        Unregister-RemoraTask $script:FinishTask
    }
    Save-State $state
    return 0
}

# ---------- weekly app update ----------

function Find-Winget {
    $cmd = Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $hit = Get-ChildItem -Path "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*_8wekyb3d8bbwe\winget.exe" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}

function Invoke-Winget {
    # Writes winget's text to the log without its progress bars; returns the exit code.
    param([string]$Winget, [string[]]$Arguments)
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'     # stderr must not throw under 'Stop'
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }     # winget writes UTF-8
    $progress = '^[' + [char]0x2580 + '-' + [char]0x259F + '\s\d.%/KMGB\\|-]+$'
    try {
        & $Winget @Arguments 2>&1 | ForEach-Object {
            $t = ([string]$_).Trim()
            if ($t -and $t -notmatch $progress) { Write-Log INFO "  $t" }
        }
        return $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $eap }
}

function Wait-WingetSource {
    for ($i = 0; $i -lt 12; $i++) {
        $c = New-Object Net.Sockets.TcpClient
        try { if ($c.ConnectAsync('cdn.winget.microsoft.com', 443).Wait(5000)) { return $true } } catch { } finally { $c.Close() }
        Start-Sleep -Seconds 10
    }
    return $false
}

function Get-WebView2Version {
    $arp = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView' -ErrorAction SilentlyContinue
    if (Get-Prop $arp 'DisplayVersion') { return [version]$arp.DisplayVersion }
    $c = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}' -ErrorAction SilentlyContinue
    if (Get-Prop $c 'pv') { return [version]$c.pv }
    return $null
}

function Update-WebView2 {
    # With Edge removed, Edge Update's own tasks are off, so nothing else updates WebView2, and winget upgrade does not see it.
    # Returns $true when it ran the installer.
    param([string]$Winget)
    $id = 'Microsoft.EdgeWebView2Runtime'
    $have = Get-WebView2Version
    if (-not $have) { return $false }
    if (@(Get-ScheduledTask -TaskName 'MicrosoftEdgeUpdateTaskMachine*' -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' }).Count -gt 0) { return $false }
    $latest = $null
    foreach ($line in @(& $Winget show --id $id --exact --source winget --accept-source-agreements --disable-interactivity)) {
        if ("$line" -match '^\s*Version:\s*(\d+(\.\d+){1,3})\s*$') { $latest = [version]$Matches[1]; break }
    }
    if (-not $latest) { Write-Log WARN 'Could not read the WebView2 version from winget.'; return $false }
    if ($have -ge $latest) { Write-Log INFO "WebView2 $have is current."; return $false }
    Write-Log INFO "WebView2 $have -> $latest"
    $tmp = Join-Path $env:TEMP ('remora-webview2-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        # winget checks the installer against the SHA-256 in its manifest.
        [void](Invoke-Winget $Winget @('download', '--id', $id, '--exact', '--source', 'winget', '--download-directory', $tmp, '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'))
        $exe = Get-ChildItem -LiteralPath $tmp -Filter '*.exe' | Select-Object -First 1
        if (-not $exe) { Write-Log WARN 'winget did not download the WebView2 installer.'; return $false }
        $p = Start-Process -FilePath $exe.FullName -ArgumentList '/silent /install' -PassThru -WindowStyle Hidden
        if ($p.WaitForExit(600000)) {
            $level = if ($p.ExitCode -in @(0, 3010)) { 'OK' } else { 'WARN' }
            Write-Log $level ('WebView2 installer exit code 0x{0:X8}, version is now {1}' -f $p.ExitCode, (Get-WebView2Version))
        }
        else { $p | Stop-Process -Force -ErrorAction SilentlyContinue; Write-Log WARN 'The WebView2 installer did not finish within 10 minutes.' }
        return $true
    }
    finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Invoke-WeeklyRun {
    # Exit code 1 only when it could not start; Task Scheduler then tries again.
    param([switch]$Sweep)
    Assert-Admin
    $script:LogFile = Join-Path $script:LogDir ('weekly-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    $code = 0; $webview = $false
    $winget = Find-Winget
    if (-not $winget) { Write-Log ERROR 'winget.exe not found. Run: remora.ps1 apps'; $code = 1 }
    elseif (-not (Wait-WingetSource)) { Write-Log ERROR 'cdn.winget.microsoft.com is unreachable.'; $code = 1 }
    else {
        [void](Invoke-Winget $winget @('source', 'update', '--name', 'winget', '--disable-interactivity'))
        $rc = Invoke-Winget $winget @('upgrade', '--all', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        if ($rc -in @(0, -1978335189)) { Write-Log OK 'winget upgrade finished.' }       # 0x8A15002B: nothing to upgrade
        else { Write-Log WARN ('winget upgrade finished with exit code 0x{0:X8}; what failed is tried again next week.' -f $rc) }
        $webview = Update-WebView2 $winget
    }
    if ($Sweep) { [void](Invoke-Apply -DriftOnly -Yes -NoExplorerRestart -Only (Get-SweepIds)) }
    elseif ($webview) { [void](Invoke-Apply -DriftOnly -Yes -NoExplorerRestart -Only '*.edgeupdate-manual') }     # the installer turns the updater on again
    Get-ChildItem -LiteralPath $script:LogDir -Filter 'weekly-*.log' | Sort-Object Name -Descending | Select-Object -Skip 12 | Remove-Item -Force -ErrorAction SilentlyContinue
    return $code
}

function Invoke-Weekly {
    param([string]$Mode, [switch]$Sweep)
    switch ($Mode) {
        'on' {
            Assert-Admin
            # For the signed-in user, elevated: winget then sees both this user's apps and the machine-wide ones.
            $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Highest
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RunOnlyIfNetworkAvailable `
                -ExecutionTimeLimit (New-TimeSpan -Hours 2) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 30)
            Register-RemoraTask $script:WeeklyTask ('weekly run -Quiet' + $(if ($Sweep) { ' -Sweep' })) (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '12:00') $principal $settings
            Write-Log OK "Weekly app update is on: Sundays 12:00, or at the next chance. Logs: $script:LogDir\weekly-*.log"
            return 0
        }
        'off' { Assert-Admin; Unregister-RemoraTask $script:WeeklyTask; Write-Log OK 'Weekly app update is off.'; return 0 }
        'run' { return (Invoke-WeeklyRun -Sweep:$Sweep) }
        'status' {
            $t = Get-ScheduledTask -TaskName $script:WeeklyTask -ErrorAction SilentlyContinue
            if (-not $t) { Write-Host 'Weekly app update is off.'; return 0 }
            $i = $t | Get-ScheduledTaskInfo
            Write-Host ("Weekly app update is on{0}. Next run: {1}. Last run: {2} (result {3})." -f $(if ($t.Actions[0].Arguments -match '-Sweep') { ', with sweep' }), $i.NextRunTime, $i.LastRunTime, $i.LastTaskResult)
            return 0
        }
        default { throw 'weekly needs: on | off | run | status' }
    }
}
