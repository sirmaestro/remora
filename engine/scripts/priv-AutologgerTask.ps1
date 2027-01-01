# Script action: a startup task that switches the telemetry autologgers off again. Windows resets their values at every start and
# runs the Diagtrack-Listener session even when the DiagTrack service is gone. The command is in the task itself, so no file is needed.
# Stop-EtwTraceSession works for that session; logman is refused even as SYSTEM.
# NOTE: scriptblocks returned from a script file do not see this file's variables when called later.

return @{
    Test = {
        param($Action)
        $t = Get-ScheduledTask -TaskName 'Remora-Autologgers' -ErrorAction SilentlyContinue
        if ($t -and $t.State -ne 'Disabled') { return @{ Status = 'Applied'; Detail = ''; Prior = $null } }
        return @{ Status = 'Pending'; Detail = 'startup task Remora-Autologgers not registered'; Prior = $null }
    }
    Apply = {
        param($Action, $Test)
        $code = "foreach (`$n in 'Diagtrack-Listener','SQMLogger','SetupPlatformTel') { `$k = 'HKLM:\SYSTEM\CurrentControlSet\Control\WMI\Autologger\' + `$n; " +
            "if (Test-Path `$k) { Set-ItemProperty `$k -Name Start -Value 0 -Type DWord } }; Stop-EtwTraceSession -Name 'Diagtrack-Listener' -ErrorAction SilentlyContinue"
        $run = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -Command `"$code`""
        $trigger = New-ScheduledTaskTrigger -AtStartup
        $trigger.Delay = 'PT1M'
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName 'Remora-Autologgers' -Action $run -Trigger $trigger -User 'SYSTEM' -RunLevel Highest -Settings $settings -Force | Out-Null
    }
    Undo = {
        param($Action, $Prior)
        Unregister-ScheduledTask -TaskName 'Remora-Autologgers' -Confirm:$false -ErrorAction SilentlyContinue
    }
}
