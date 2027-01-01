# Entries of endstate-expected.json that Remora deliberately does not reproduce.
# Like = PowerShell -like pattern over 'kind|path|name'. Every entry needs a reason; the unit test fails on one that matches nothing.
@{
    Entries = @(
        @{
            Like = 'value|HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion|EditionSubVersion'
            Reason = 'Marker that only tells wdtool.exe it runs on a playbook installation. Remora has no wdtool.'
        }
        @{
            Like = 'value|HKLM\SOFTWARE\WinDebloat\Weekly Update|*'
            Reason = 'Tells the playbook''s weekly updater to keep Edge Update''s tasks off. Remora''s updater reads that from the tasks themselves.'
        }
        @{
            Like = 'value|HKLM\SOFTWARE\Policies\Microsoft\Windows\System|AllowCrossDeviceClipboard'
            Reason = '1 lets the clipboard go to other devices through Microsoft. 0 keeps it on this PC; the local history (Win+V) still works.'
        }
        @{
            Like = 'value|HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search|AllowCloudSearch'
            Reason = '2 leaves cloud search to the user. 0 turns it off.'
        }
        @{
            Like = 'value|HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\lsass.exe\PerfOptions|CpuPriorityClass'
            Reason = 'Idle priority for the process that signs you in can make Windows wait on a busy PC.'
        }
        @{
            Like = 'value|HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sihost.exe\PerfOptions|*'
            Reason = 'Same for the process behind the taskbar, Start and notifications.'
        }
    )
}
