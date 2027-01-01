# Host side helpers for Invoke-VmTest.ps1 (PowerShell 7, member of Hyper-V Administrators). Everything goes through PowerShell Direct.
# Expects $VMName, $OutDir and $script:Cred.

function Say { param([string]$Text) Write-Host ('{0:HH:mm:ss} {1}' -f (Get-Date), $Text) }

function Invoke-Guest {
    param([scriptblock]$Block, [object[]]$Arguments)
    Invoke-Command -VMName $VMName -Credential $script:Cred -ScriptBlock $Block -ArgumentList $Arguments -ErrorAction Stop
}

function Get-GuestUptime {
    # Seconds since the start, once the desktop is there; $null before that. Never the boot time: the guest's clock jumps when
    # a tweak changes RealTimeIsUniversal.
    try { Invoke-Guest { if (Get-Process explorer -ErrorAction Ignore) { [Diagnostics.Stopwatch]::GetTimestamp() / [Diagnostics.Stopwatch]::Frequency } } } catch { $null }
}

function Wait-Guest {
    param([int]$Minutes = 12)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalMinutes -lt $Minutes) { if (Get-GuestUptime) { return }; Start-Sleep -Seconds 2 }
    throw "The guest showed no desktop within $Minutes minutes."
}

function Restart-Guest {
    param([int]$Minutes = 25)
    Wait-Guest
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Invoke-Guest { shutdown.exe /r /t 0 }
    while ($sw.Elapsed.TotalMinutes -lt $Minutes) {
        Start-Sleep -Seconds 3
        $up = Get-GuestUptime
        if ($up -and $up -lt $sw.Elapsed.TotalSeconds) { Say "restarted, desktop after $([int]$sw.Elapsed.TotalSeconds) s"; return }
    }
    throw "The guest did not come back within $Minutes minutes after the restart."
}

function Restore-Guest {
    param([string]$Checkpoint)
    $cp = @(Get-VMSnapshot -VMName $VMName -Name $Checkpoint -ErrorAction SilentlyContinue)
    if ($cp.Count -ne 1) { throw "$VMName has $($cp.Count) checkpoints named '$Checkpoint'." }
    $cp[0] | Restore-VMSnapshot -Confirm:$false
    if ((Get-VM $VMName).State -ne 'Running') { Start-VM $VMName }
    Wait-Guest
    Say "restored '$Checkpoint' $(Invoke-Guest { Get-Content C:\remora-test\checkpoint.txt -ErrorAction Ignore })"
}

function Save-Guest {
    # Offline checkpoint; replaces an older one of the same name. The notes go into the guest: C:\remora-test\checkpoint.txt.
    param([string]$Checkpoint, [string]$Notes)
    Invoke-Guest { param($n) Set-Content C:\remora-test\checkpoint.txt $n } $Notes
    Invoke-Guest { shutdown.exe /s /t 0 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-VM $VMName).State -ne 'Off') { if ($sw.Elapsed.TotalMinutes -gt 5) { throw 'The guest did not shut down.' }; Start-Sleep -Seconds 1 }
    Get-VMSnapshot -VMName $VMName -Name $Checkpoint -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false
    Checkpoint-VM -Name $VMName -SnapshotName $Checkpoint
    # Hyper-V can take a moment to list the new checkpoint.
    $sw.Restart()
    while (@(Get-VMSnapshot -VMName $VMName -Name $Checkpoint -ErrorAction SilentlyContinue).Count -ne 1) { if ($sw.Elapsed.TotalMinutes -gt 1) { throw "The checkpoint '$Checkpoint' was not saved." }; Start-Sleep -Milliseconds 500 }
    Say "saved checkpoint '$Checkpoint'"
}

function Copy-Repo {
    # The working tree (committed or not) to C:\remora in the guest.
    param([string]$Repo)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('remora-vm-' + [guid]::NewGuid().ToString('N'))
    $stage = Join-Path $tmp 'stage'; $zip = Join-Path $tmp 'repo.zip'
    try {
        $files = @(git -C $Repo ls-files --cached --others --exclude-standard | Where-Object { Test-Path -LiteralPath (Join-Path $Repo $_) })
        foreach ($f in $files) { $to = Join-Path $stage $f; [void](New-Item -ItemType Directory -Force (Split-Path $to)); Copy-Item -LiteralPath (Join-Path $Repo $f) $to }
        Compress-Archive -Path "$stage\*" -DestinationPath $zip
        $s = New-PSSession -VMName $VMName -Credential $script:Cred
        try {
            Copy-Item -ToSession $s $zip C:\remora.zip -Force
            if ((Invoke-Command -Session $s { (Get-FileHash C:\remora.zip).Hash }) -ne (Get-FileHash $zip).Hash) { throw 'The copy in the guest differs.' }
            Invoke-Command -Session $s { if (Test-Path C:\remora) { Remove-Item C:\remora -Recurse -Force }; Expand-Archive C:\remora.zip C:\remora; Remove-Item C:\remora.zip }
        }
        finally { Remove-PSSession $s }
    }
    finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    Say "copied $($files.Count) files, hash equal"
}

function Invoke-GuestTask {
    # Runs a command line in the guest as a scheduled task, in the desktop session of admin or as SYSTEM, and waits for it.
    # Returns @{ Code; Seconds; Lines }; the output is also saved as <Tag>.log.
    param([string]$Tag, [string]$CommandLine, [switch]$System, [int]$Minutes = 45)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Invoke-Guest {
        param($tag, $line, $system)
        [void](New-Item -ItemType Directory -Force C:\remora-test); Remove-Item "C:\remora-test\$tag.*" -Force -ErrorAction Ignore
        # The redirect goes first: 'echo 0> file' would redirect stream 0.
        Set-Content "C:\remora-test\$tag.cmd" "@$line > C:\remora-test\$tag.log 2>&1`r`n@>C:\remora-test\$tag.exit echo %ERRORLEVEL%" -Encoding ascii
        $p = if ($system) { New-ScheduledTaskPrincipal -UserId SYSTEM -LogonType ServiceAccount -RunLevel Highest } else { New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\$env:USERNAME" -LogonType Interactive -RunLevel Highest }
        [void](Register-ScheduledTask "remora-test-$tag" -Action (New-ScheduledTaskAction -Execute cmd.exe -Argument "/c C:\remora-test\$tag.cmd") -Principal $p -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force)
        Start-ScheduledTask "remora-test-$tag"
    } $Tag, $CommandLine, ([bool]$System)
    $code = $null
    while ($sw.Elapsed.TotalMinutes -lt $Minutes) {
        Start-Sleep -Seconds 3
        $code = try { Invoke-Guest { param($tag) if (Test-Path "C:\remora-test\$tag.exit") { "$(Get-Content "C:\remora-test\$tag.exit" -Raw)".Trim() } } $Tag } catch { $null }
        if ("$code") { break }
    }
    if (-not "$code") { throw "$Tag did not finish within $Minutes minutes." }
    $lines = @(Invoke-Guest { param($tag) Unregister-ScheduledTask "remora-test-$tag" -Confirm:$false; Get-Content "C:\remora-test\$tag.log" } $Tag | ForEach-Object { "$_" })
    [IO.File]::WriteAllLines((Join-Path $OutDir "$Tag.log"), [string[]]$lines)
    Say "$Tag : exit $code after $([int]$sw.Elapsed.TotalSeconds) s"
    return @{ Code = [int]$code; Seconds = [int]$sw.Elapsed.TotalSeconds; Lines = $lines }
}

function Invoke-Remora {
    param([string]$Tag, [string]$Arguments, [int]$Minutes = 45)
    Invoke-GuestTask -Tag $Tag -Minutes $Minutes -CommandLine "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\remora\remora.ps1 $Arguments"
}

function Get-EndState {
    # Compares the guest with tests\parity\endstate-expected.json. Saves <Tag>.json; returns @{ Counts; Mismatches }.
    param([string]$Tag)
    $raw = Invoke-Guest { cmd.exe /c 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\remora\tests\vm\EndState.ps1 -ExpectedFile C:\remora\tests\parity\endstate-expected.json 2>&1' }
    $text = $raw -join "`n"
    if ($text -notmatch '(?s)VMTEST_ENDSTATE_BEGIN\s*(\{.*\})\s*VMTEST_ENDSTATE_END') { throw "The end state check gave no result: $text" }
    [IO.File]::WriteAllText((Join-Path $OutDir "$Tag.json"), $Matches[1])
    $r = $Matches[1] | ConvertFrom-Json
    Say "$Tag : $($r.counts.ok) of $($r.counts.checked) as expected"
    return @{ Counts = $r.counts; Mismatches = @($r.mismatches) }
}

function Get-GuestFacts {
    Invoke-Guest {
        $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $cbs = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
        $mp = if (Get-Command Get-MpComputerStatus -ErrorAction Ignore) { Get-MpComputerStatus -ErrorAction Ignore }      # gone when Defender is removed
        [pscustomobject]@{
            Build         = "$($v.CurrentBuild).$($v.UBR)"
            Processes     = @(Get-Process MsMpEng, MpDefenderCoreService, NisSrv, OneDrive, msedge, Widgets -ErrorAction Ignore | ForEach-Object Name | Select-Object -Unique)
            Cabs          = @(Get-ChildItem "$cbs\Packages" | Where-Object { $_.PSChildName -like 'Revision-ReviOS-*' -and $_.GetValue('CurrentState') -eq 0x70 }).Count
            Returned      = @('MSTeams', 'Microsoft.Copilot', 'Microsoft.StartExperiencesApp', 'Microsoft.WidgetsPlatformRuntime', 'MicrosoftWindows.Client.WebExperience', 'Microsoft.XboxGamingOverlay' | Where-Object { Get-AppxPackage -AllUsers -Name $_ })
            RealTime      = [bool]$mp.RealTimeProtectionEnabled
            RebootPending = Test-Path "$cbs\RebootPending"
            FinishTask    = [bool](Get-ScheduledTask Remora-Finish -ErrorAction Ignore)
        }
    }
}

function Wait-Finish {
    # Waits until the finishing task has done its first run after the restart. Returns whether it did.
    param([int]$Minutes = 15)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalMinutes -lt $Minutes) {
        $done = Invoke-Guest {
            $t = Get-ScheduledTask Remora-Finish -ErrorAction Ignore
            -not $t -or ($t.State -eq 'Ready' -and [int](Get-Content C:\ProgramData\Remora\state.json -Raw | ConvertFrom-Json).Finish.Runs -ge 1)
        }
        if ($done) { Say "finishing task done after $([int]$sw.Elapsed.TotalSeconds) s"; return $true }
        Start-Sleep -Seconds 5
    }
    return $false
}
