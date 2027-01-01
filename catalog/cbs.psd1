# Component removal through the bundled CBS cabs (packages\cbs). Used by profiles\component-removal.psd1, not by all/base.
# Phase 5: after sec.defender-disable (4), before everything else, like the playbook. A cab deletes the registry keys of its components at the
# restart, but only those that exist when it is added; values written afterwards stay.
@{
    Tweaks = @(
        @{
            Id = 'feat.winsxs-system-components-removal'; Name = 'Remove the ReviOS list of system components (CBS cab)'
            Risk = 'high'; Phase = 5; Reboot = $true; Source = 'RV,RT'; Requires = @('admin')
            Actions = @( @{ Type = 'Cbs'; Package = 'SystemPackages' } )
        }
        @{
            Id = 'sec.defender-remove-package'; Name = 'Remove Microsoft Defender components (CBS cab): no Defender processes after the restart'
            Risk = 'high'; Phase = 5; Reboot = $true; Source = 'RV,RT'; Requires = @('admin', 'tamper-off')
            Note = 'Apply sec.defender-disable first (the component-removal profile does). Undo needs two restarts, a few minutes apart.'
            Actions = @( @{ Type = 'Cbs'; Package = 'Defender' } )
        }
        @{
            Id = 'ai.winsxs-ai-removal'; Name = 'Remove AI components: AIX, CoreAI, Copilot, AIFabric (CBS cab)'
            Risk = 'high'; Phase = 5; Reboot = $true; Source = 'RV,RT'; Requires = @('admin')
            Note = 'The five feature overrides keep File Explorer from falling back to the Windows 10 ribbon once AIFabric is gone.'
            Actions = @(
                # Value names are the scrambled forms of features 58375086, 63366798, 58375066, 61199980 and 40012896.
                @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides'; Name = '1561856655'; Kind = 'DWord'; Value = 0 }
                @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides'; Name = '497250959'; Kind = 'DWord'; Value = 0 }
                @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides'; Name = '890768015'; Kind = 'DWord'; Value = 0 }
                @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides'; Name = '3653481614'; Kind = 'DWord'; Value = 0 }
                @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides'; Name = '3245750924'; Kind = 'DWord'; Value = 0 }
                @{ Type = 'Cbs'; Package = 'AI' }
            )
        }
        @{
            Id = 'edge.onedrive-remove-package'; Name = 'Remove the OneDrive setup components (CBS cab), so new accounts do not get it'
            Risk = 'high'; Phase = 5; Reboot = $true; Source = 'RV,RT'; Requires = @('admin')
            Actions = @( @{ Type = 'Cbs'; Package = 'OneDrive' } )
        }
        @{
            Id = 'priv.telemetry-removal-package'; Name = 'Remove telemetry components (CBS cab)'
            Risk = 'high'; Phase = 5; Reboot = $true; Source = 'RV'; Requires = @('admin')
            Actions = @( @{ Type = 'Cbs'; Package = 'Telemetry' } )
        }
    )
}
