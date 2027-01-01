# Script action: remove the Win32 Copilot app. Edge Update installs it to Program Files (x86)\Microsoft\Copilot, so it is not an
# Appx package. It can arrive minutes after the first network connection, and an interrupted install leaves only the folder.

return @{
    Test = {
        param($Action)
        $dir = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Copilot'
        if (Test-Path -LiteralPath $dir) { return @{ Status = 'Pending'; Detail = "$dir exists"; Prior = $null } }
        return @{ Status = 'Applied'; Detail = ''; Prior = $null }
    }
    Apply = {
        param($Action, $Test)
        $dir = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Copilot'
        Get-Process -Name copilotapp, copilotapp_proxy -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        foreach ($setup in @(Get-ChildItem -Path "$dir\Application\*\Installer\copilot_setup.exe" -ErrorAction SilentlyContinue)) {
            $p = Start-Process -FilePath $setup.FullName -ArgumentList '--uninstall --mscopilot --channel=stable --system-level --force-uninstall' -PassThru -WindowStyle Hidden
            if ($p.WaitForExit(120000)) { Write-Log INFO "Copilot uninstaller exit code: $($p.ExitCode)" }
            else { $p | Stop-Process -Force -ErrorAction SilentlyContinue; Write-Log WARN 'The Copilot uninstaller did not finish within 120 s.' }
        }
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
    Undo = {
        param($Action, $Prior)
        Write-Log WARN 'The Copilot app is not restored. Reinstall it from the Microsoft Store.'
    }
}
