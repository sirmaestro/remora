# Action type: Cbs (install a component-removal cab from packages\cbs; needs an elevated session and a restart)
#
#   @{ Type='Cbs'; Package='Defender' }        Package = a name from packages\cbs\manifest.psd1
#
# The cabs are self-signed. The servicing stack accepts them with /IgnoreCheck once the (empty) key below exists;
# without it DISM fails with 0x800b0109. The key stays in place after the install.

$script:CbsHive = [Microsoft.Win32.Registry]::LocalMachine      # tests point these at a throwaway HKCU key
$script:CbsPackagesKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages'
$script:CbsRootSlot = 'SOFTWARE\Microsoft\SystemCertificates\ROOT\Certificates\8A334AA8052DD244A647306A76B8178FA215F344'
$script:CbsManifest = $null

function Get-CbsManifest {
    if (-not $script:CbsManifest) { $script:CbsManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'packages\cbs\manifest.psd1') }
    return $script:CbsManifest
}

function Get-CbsPackage {
    param([string]$Name)
    $p = (Get-CbsManifest).Packages[$Name]
    if (-not $p) { throw "Unknown CBS package '$Name'. Known: $(((Get-CbsManifest).Packages.Keys | Sort-Object) -join ', ')" }
    return $p
}

function Get-CbsCab {
    # Full path of the bundled cab; throws unless its SHA-256 matches the manifest.
    param([string]$Name)
    $p = Get-CbsPackage $Name
    $file = Join-Path $script:Root ('packages\cbs\' + $p.File)
    if (-not (Test-Path -LiteralPath $file)) { throw "Cab not found: $file" }
    $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if ($hash -ne $p.Sha256) { throw "Cab $($p.File) does not match its pinned SHA-256 (got $hash)" }
    return $file
}

function Get-CbsInstalled {
    # Installed (0x70) or waiting for the restart (0x60). Other states, such as 'uninstall pending', count as absent.
    param([string]$Identity)
    $root = $script:CbsHive.OpenSubKey($script:CbsPackagesKey)
    if (-not $root) { return @() }
    try {
        $found = foreach ($n in $root.GetSubKeyNames()) {
            if (-not $n.StartsWith("$Identity~", [StringComparison]::OrdinalIgnoreCase)) { continue }
            $k = $root.OpenSubKey($n)
            if (-not $k) { continue }
            try { $state = $k.GetValue('CurrentState') } finally { $k.Close() }
            if ($state -in @(0x60, 0x70)) { @{ Name = $n; Version = [version]($n -split '~')[-1]; RestartPending = ($state -eq 0x60) } }
        }
    }
    finally { $root.Close() }
    return @($found | Where-Object { $_ })
}

function Invoke-Dism {
    # Runs DISM on the running system; 3010 means done, restart needed.
    param([string[]]$Arguments)
    Dismount-UserHives
    $eap =$ErrorActionPreference; $ErrorActionPreference = 'Continue'     # stderr must not throw under 'Stop'
    try { $out = & "$env:SystemRoot\System32\dism.exe" /Online /English /NoRestart @Arguments 2>&1; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $eap }
    if ($code -in @(0, 3010)) { return }
    $text = @($out | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -notmatch '^\[=*' }) | Select-Object -Last 4
    throw ('DISM exit 0x{0:X8}: {1}' -f $code, ($text -join ' '))
}

function Register-CbsRepair {
    # A startup task that runs the manifest's Repair command as SYSTEM and deletes itself once the command has succeeded.
    param([string]$Package, [string]$Command)
    $name = "Remora-Repair-$Package"
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/c `"$Command && schtasks.exe /delete /tn $name /f`""
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT30S'
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -User 'SYSTEM' -RunLevel Highest -Settings $settings -Force | Out-Null
}

function Test-ActionCbs {
    param([hashtable]$Action)
    $p = Get-CbsPackage $Action.Package
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($arch -ne (Get-CbsManifest).Arch) { return @{ Status = 'NotApplicable'; Detail = "no cab for $arch"; Prior = $null } }
    $have = @(Get-CbsInstalled $p.Identity)
    $prior = @{ Installed = @($have | ForEach-Object { $_.Name }) }
    $current = @($have | Where-Object { $_.Version -ge [version](Get-CbsManifest).Version })
    if ($current.Count -eq 0) { return @{ Status = 'Pending'; Detail = "$($p.Identity) not installed"; Prior = $prior } }
    $wait = @($current | Where-Object { $_.RestartPending }).Count -gt 0
    return @{ Status = 'Applied'; Detail = $(if ($wait) { 'restart pending' } else { '' }); Prior = $prior }
}

function Invoke-ActionCbs {
    param([hashtable]$Action, $Test)
    $cab = Get-CbsCab $Action.Package
    $script:CbsHive.CreateSubKey($script:CbsRootSlot).Close()
    Invoke-Dism @('/Add-Package', '/IgnoreCheck', "/PackagePath:$cab")
}

function Undo-ActionCbs {
    param([hashtable]$Action, $Prior)
    if (@(Get-Prop $Prior 'Installed' @() | Where-Object { $_ }).Count -gt 0) {
        Write-Log WARN "$($Action.Package): this package was already installed before the tool ran; left in place."
        return
    }
    $p = Get-CbsPackage $Action.Package
    $have = @(Get-CbsInstalled $p.Identity)
    if ($have.Count -eq 0) { return }
    foreach ($k in @(Get-Prop $p 'KeepKeys' @())) { $script:CbsHive.CreateSubKey($k).Close() }
    foreach ($h in $have) { Invoke-Dism @('/Remove-Package', "/PackageName:$($h.Name)") }
    $repair = Get-Prop $p 'Repair'
    if ($repair) { Register-CbsRepair $Action.Package $repair }
    Write-Log WARN "$($Action.Package): the components come back at the next restart.$(if ($repair) { ' Restart once more a few minutes later to finish.' })"
}
