@{
    Tweaks = @(
        @{
            Id = 'task.application-experience'; Name = 'Disable Application Experience tasks (AitAgent, Compatibility Appraiser, ProgramDataUpdater, MareBackup, StartupAppTask, PcaPatchDbTask)'
            Risk = 'low'; Phase = 20; Source = 'RV,WH,OD'
            Note = 'Explicit names only; absent tasks are N/A.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'AitAgent'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'Microsoft Compatibility Appraiser'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'ProgramDataUpdater'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'MareBackup'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'StartupAppTask'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'PcaPatchDbTask'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.ceip'; Name = 'Disable Customer Experience Improvement Program tasks (Consolidator, UsbCeip, KernelCeipTask)'
            Risk = 'low'; Phase = 20; Source = 'RV,WH,OD'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'KernelCeipTask'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.wer-queue'; Name = 'Disable Windows Error Reporting QueueReporting task'
            Risk = 'low'; Phase = 20; Source = 'RV,WH,OD'
            Note = 'Pairs with svc.wersvc.'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Windows Error Reporting\'; Name = 'QueueReporting'; State = 'Disabled' } )
        }
        @{
            Id = 'task.disk-diagnostic'; Name = 'Disable DiskDiagnostic data collector and resolver tasks'
            Risk = 'low'; Phase = 20; Source = 'RV,WH,OD'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\DiskDiagnostic\'; Name = 'Microsoft-Windows-DiskDiagnosticDataCollector'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\DiskDiagnostic\'; Name = 'Microsoft-Windows-DiskDiagnosticResolver'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.diagnosis-scheduled'; Name = 'Disable \Diagnosis\Scheduled task (scheduled maintenance diagnostics)'
            Risk = 'low'; Phase = 20; Source = 'OD'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Diagnosis\'; Name = 'Scheduled'; State = 'Disabled' } )
        }
        @{
            Id = 'task.power-efficiency'; Name = 'Disable Power Efficiency Diagnostics AnalyzeSystem task'
            Risk = 'low'; Phase = 20; Source = 'RV,WH'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Power Efficiency Diagnostics\'; Name = 'AnalyzeSystem'; State = 'Disabled' } )
        }
        @{
            Id = 'task.memory-diagnostic'; Name = 'Disable MemoryDiagnostic ProcessMemoryDiagnosticEvents and RunFullMemoryDiagnostic tasks'
            Risk = 'low'; Phase = 20; Source = 'RV'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\MemoryDiagnostic\'; Name = 'ProcessMemoryDiagnosticEvents'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\MemoryDiagnostic\'; Name = 'RunFullMemoryDiagnostic'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.feedback-siuf'; Name = 'Disable Feedback\Siuf DmClient and DmClientOnScenarioDownload tasks'
            Risk = 'low'; Phase = 20; Source = 'WH,OD'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Feedback\Siuf\'; Name = 'DmClient'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Feedback\Siuf\'; Name = 'DmClientOnScenarioDownload'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.sqm'; Name = 'Disable PI\Sqm-Tasks (software quality metrics) task'
            Risk = 'low'; Phase = 20; Source = 'WH'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\PI\'; Name = 'Sqm-Tasks'; State = 'Disabled' } )
        }
        @{
            Id = 'task.office'; Name = 'Disable all scheduled tasks under \Microsoft\Office\ (telemetry, Office Actions Server)'
            Risk = 'low'; Phase = 20; Source = 'RV,WH'
            Note = 'Enumerated at runtime; N/A when Office is not installed.'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Office\'; Name = '*'; State = 'Disabled' } )
        }
        @{
            Id = 'task.ucpd-velocity'; Name = 'Disable AppxDeploymentClient\UCPD velocity task'
            Risk = 'low'; Phase = 20; Source = 'RV'
            Note = 'Pair with svc.ucpd, else the task re-enables the driver. Windows updates can re-enable it (drift).'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\AppxDeploymentClient\'; Name = 'UCPD velocity'; State = 'Disabled' } )
        }
        @{
            Id = 'task.windows-ai-recall'; Name = 'Disable the Recall tasks (WindowsAI\Recall and the older RecallConfiguration, RecallPipeline)'
            Risk = 'low'; Phase = 20; Source = 'WH,PB'
            Note = 'N/A when Recall tasks are absent.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\WindowsAI\'; Name = 'RecallConfiguration'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\WindowsAI\'; Name = 'RecallPipeline'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\WindowsAI\Recall\'; Name = '*'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.click-to-do-models'; Name = 'Disable the tasks that install AI models for Click to Do and Settings'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'They fetch AI models for features that the ai.* tweaks switch off.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\WindowsAI\ClickToDo\'; Name = '*'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\WindowsAI\Settings\'; Name = '*'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.soft-landing'; Name = 'Disable the SoftLanding tasks (tips and suggestions)'
            Risk = 'low'; Phase = 20; Sweep = $true; Source = 'PB'
            Note = 'One folder per user. Windows can add tasks to it, so the finishing task looks again. Older builds keep them under \Microsoft\Windows.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\SoftLanding\*'; Name = '*'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\SoftLanding\*'; Name = '*'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.usage-insights'; Name = 'Disable the UsageAndQualityInsights and SustainabilityTelemetry tasks'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\UsageAndQualityInsights\'; Name = '*'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Sustainability\'; Name = 'SustainabilityTelemetry'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.device-census'; Name = 'Disable the Device Information tasks (devicecensus.exe)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'They collect hardware and settings data for Microsoft. Windows Update can use it to pick feature updates.'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Device Information\'; Name = '*'; State = 'Disabled' } )
        }
        @{
            Id = 'task.cloud-backup'; Name = 'Disable the app list and settings backup tasks (Windows Backup)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'Restoring from a backup (CloudRestore\Restore) stays possible.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\AppListBackup\'; Name = '*'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\CloudRestore\'; Name = 'Backup'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.push-to-install'; Name = 'Disable the PushToInstall tasks (app installs started from the Store website)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\PushToInstall\'; Name = '*'; State = 'Disabled' } )
        }
        @{
            Id = 'task.family-safety'; Name = 'Disable the Family Safety tasks'
            Risk = 'low'; Phase = 20; Source = 'WH,RM'
            Note = 'Leave it on when a child account uses this PC.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Shell\'; Name = 'FamilySafetyMonitor'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Shell\'; Name = 'FamilySafetyRefreshTask'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.maps-update'; Name = 'Disable the offline Maps tasks; Downloaded Maps Manager (MapsBroker): Manual'
            Risk = 'low'; Phase = 20; Source = 'WH,OD,WU,RM'
            Note = 'The Maps app is removed by appx.maps. An app that asks for offline maps can still start the service.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Maps\'; Name = '*'; State = 'Disabled' }
                @{ Type = 'Service'; Name = 'MapsBroker'; Start = 'Manual' }
            )
        }
        @{
            Id = 'task.autochk-proxy'; Name = 'Disable Autochk\Proxy (sends disk check data to the Customer Experience Improvement Program)'
            Risk = 'low'; Phase = 20; Source = 'WH,OD'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Autochk\'; Name = 'Proxy'; State = 'Disabled' } )
        }
        @{
            Id = 'task.speech-models'; Name = 'Disable the daily speech model download (task and policy)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'Speech models that are already installed keep working.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Speech\'; Name = 'SpeechModelDownloadTask'; State = 'Disabled' }
                @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Speech'; Name = 'AllowSpeechModelUpdate'; Kind = 'DWord'; Value = 0 }
            )
        }
        @{
            Id = 'task.device-directory'; Name = 'Disable the DeviceDirectoryClient tasks (register this PC with the Microsoft account, Find my device)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'The PC is no longer kept up to date on account.microsoft.com/devices. priv.find-my-device-off is the policy for the same feature.'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\DeviceDirectoryClient\'; Name = '*'; State = 'Disabled' } )
        }
        @{
            Id = 'task.account-sync'; Name = 'Disable tasks that sync consent, language and themes with the Microsoft account, and the account recovery reminder'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'priv.settings-sync-off already blocks the language and theme sync.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\ConsentUX\UnifiedConsent\'; Name = 'UnifiedConsentSyncTask'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\International\'; Name = 'Synchronize Language Settings'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Shell\'; Name = 'ThemesSyncedImageDownload'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\AccountHealth\'; Name = 'RecoverabilityToastTask'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.recommended-troubleshooting'; Name = 'Disable the recommended troubleshooting scan (fixes that Microsoft picks and downloads)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'It asks troubleshooting.microsoft.com for fixes and runs them. The troubleshooters in Settings are separate.'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Diagnosis\'; Name = 'RecommendedTroubleshootingScanner'; State = 'Disabled' } )
        }
        @{
            Id = 'task.power-grid'; Name = 'Disable the power grid forecast (lets Windows Update pick hours with cleaner electricity)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Actions = @( @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Sustainability\'; Name = 'PowerGridForecastTask'; State = 'Disabled' } )
        }
        @{
            Id = 'task.unused-business'; Name = 'Disable tasks for features this PC does not use (Remote Assistance, hotpatch monitor, Windows Information Protection)'
            Risk = 'low'; Phase = 20; Source = 'RM'
            Note = 'Remote Assistance is already off. Hotpatching needs an Enterprise licence. Windows Information Protection (EDP) is discontinued.'
            Actions = @(
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\RemoteAssistance\'; Name = 'RemoteAssistanceTask'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\Hotpatch\'; Name = 'Monitoring'; State = 'Disabled' }
                @{ Type = 'ScheduledTask'; Path = '\Microsoft\Windows\EDP\'; Name = '*'; State = 'Disabled' }
            )
        }
        @{
            Id = 'task.etw-diagnostic-channels'; Name = 'Turn off SleepStudy, Kernel-Processor-Power and UserModePowerService diagnostic ETW channels'
            Risk = 'low'; Phase = 20; Source = 'RV'
            Note = 'wevtutil, not a task. Revert re-enables the channels.'
            Actions = @(
                @{
                    Type = 'Exec'
                    Test = '$r = $true; foreach ($c in @("Microsoft-Windows-SleepStudy/Diagnostic", "Microsoft-Windows-Kernel-Processor-Power/Diagnostic", "Microsoft-Windows-UserModePowerService/Diagnostic")) { $o = @(wevtutil gl $c 2>$null); if ($LASTEXITCODE -eq 0 -and @($o | Where-Object { $_ -match "^enabled:\s*true" }).Count -gt 0) { $r = $false } }; $r'
                    Apply = 'foreach ($c in @("Microsoft-Windows-SleepStudy/Diagnostic", "Microsoft-Windows-Kernel-Processor-Power/Diagnostic", "Microsoft-Windows-UserModePowerService/Diagnostic")) { wevtutil sl $c /q:false 2>$null | Out-Null; wevtutil sl $c /e:false 2>$null | Out-Null }'
                    Revert = 'foreach ($c in @("Microsoft-Windows-SleepStudy/Diagnostic", "Microsoft-Windows-Kernel-Processor-Power/Diagnostic", "Microsoft-Windows-UserModePowerService/Diagnostic")) { wevtutil sl $c /e:true 2>$null | Out-Null }'
                }
            )
        }
    )
}
