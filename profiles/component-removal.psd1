# Written by hand (not generated from TWEAKS.md; tools\New-Profiles.ps1 leaves it alone).
@{
    Description = 'Remove Defender, AI, OneDrive, telemetry and system components with the CBS cabs (turn Tamper Protection off first; restart after).'
    Tweaks = @(
        'ai.remove-copilot-appx'
        'ai.recall-feature-remove'
        'svc.ai-fabric'
        'edge.remove-onedrive'
        'sec.defender-disable'
        'feat.winsxs-system-components-removal'
        'sec.defender-remove-package'
        'ai.winsxs-ai-removal'
        'edge.onedrive-remove-package'
        'priv.telemetry-removal-package'
    )
}
