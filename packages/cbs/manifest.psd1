# The CBS removal cabs the Cbs action can install. Every cab is checked against its SHA-256 before it reaches DISM.
# Update: take a newer upstream release, review it, replace the files and the hashes here together.
#   Identity   package name as Windows records it under Component Based Servicing\Packages
#   KeepKeys   HKLM keys that must exist while the package is being removed (see Undo-ActionCbs)
#   Repair     cmd.exe command line that SYSTEM runs at startup after the removal, until it succeeds once
@{
    Source   = 'https://github.com/meetrevision/packages/releases/tag/2.4.0.0'
    Version  = '2.4.0.0'
    Arch     = 'AMD64'
    Packages = @{
        SystemPackages = @{
            Identity = 'Revision-ReviOS-SystemPackages-Removal'
            File     = 'Revision-ReviOS-SystemPackages-Removal.31bf3856ad364e35.amd64.2.4.0.0.cab'
            Sha256   = '11ff18499d45da61ff143706a9e0ba1380f9f7c8ce979622ea2c014c0f6d132b'
        }
        Defender       = @{
            Identity = 'Revision-ReviOS-Defender-Removal'
            File     = 'Revision-ReviOS-Defender-Removal.31bf3856ad364e35.amd64.2.4.0.0.cab'
            Sha256   = '45d1c6bb088f6bd0e6dfda1b8e916cee4fbb728adfc99a4936dbadeecff04e03'
            # Without these keys Windows rolls the removal back at the restart (CBS.log: 0x800f0921) and Defender stays gone.
            KeepKeys = @(
                'SOFTWARE\Policies\Microsoft\Windows Defender'
                'SOFTWARE\Policies\Microsoft\Windows Advanced Threat Protection'
            )
            # Security Center comes back without a Start value, and only SYSTEM and TrustedInstaller may write its key.
            # It runs again after one more restart.
            Repair   = '"%ProgramFiles%\Windows Defender\MpCmdRun.exe" -WDEnable & reg query HKLM\SYSTEM\CurrentControlSet\Services\wscsvc /v Type && (reg query HKLM\SYSTEM\CurrentControlSet\Services\wscsvc /v Start || reg add HKLM\SYSTEM\CurrentControlSet\Services\wscsvc /v Start /t REG_DWORD /d 2 /f)'
        }
        AI             = @{
            Identity = 'Revision-ReviOS-AI-Removal'
            File     = 'Revision-ReviOS-AI-Removal.31bf3856ad364e35.amd64.2.4.0.0.cab'
            Sha256   = 'dd96645a0b8e8df0faea0dfca3c92da387226039d6ae63425915aab43e764196'
        }
        OneDrive       = @{
            Identity = 'Revision-ReviOS-OneDrive-Removal'
            File     = 'Revision-ReviOS-OneDrive-Removal.31bf3856ad364e35.amd64.2.4.0.0.cab'
            Sha256   = '7c18b9ef7435a454abeb65a73c7e3f10adf66d96c457176648e435f7ad726b41'
        }
        Telemetry      = @{
            Identity = 'Revision-ReviOS-Telemetry-Removal'
            File     = 'Revision-ReviOS-Telemetry-Removal.31bf3856ad364e35.amd64.2.4.0.0.cab'
            Sha256   = 'eb7c9425a8004cfb6d6ac556c85f8251f23aa2c9799a1bb79f113b96daeef84e'
        }
    }
}
