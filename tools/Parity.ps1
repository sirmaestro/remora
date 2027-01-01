# Compares tweaks with the playbook's expected end state (tests\parity\endstate-expected.json) without touching the machine.
# Dot-sourced by tools\New-ParityCatalog.ps1 and tests\Invoke-Tests.ps1; needs engine\Common.ps1 and engine\Actions\*.ps1.

$script:ParityKinds = @{ REG_SZ = 'String'; REG_EXPAND_SZ = 'ExpandString'; REG_DWORD = 'DWord'; REG_QWORD = 'QWord'; REG_BINARY = 'Binary'; REG_MULTI_SZ = 'MultiString' }

function Get-ParityPath {
    # One spelling per registry key: lower case, HKCR as HKLM\SOFTWARE\Classes, S-1-5-18 as .DEFAULT, ControlSet001 as CurrentControlSet.
    param([string]$Path)
    $p = $Path.TrimEnd('\').ToLowerInvariant()
    $p = $p -replace '^hkey_local_machine', 'hklm' -replace '^hkey_current_user', 'hkcu' -replace '^hkey_users', 'hku' -replace '^hkey_classes_root', 'hkcr'
    $p = $p -replace '^(hk\w+):\\?', '$1\'
    $p = $p -replace '^hkcr\\', 'hklm\software\classes\' -replace '^hku\\s-1-5-18(\\|$)', 'hku\.default$1'
    return ($p -replace '^hklm\\system\\controlset001\\', 'hklm\system\currentcontrolset\')
}

function Get-ParityData {
    # 'Kind:data' in one spelling, so that a catalog value and an expected value compare as text.
    param([string]$Kind, $Value)
    switch ($Kind) {
        'Binary' {
            if ($Value -is [string]) { return 'Binary:' + ($Value -replace '[^0-9a-fA-F]', '').ToLowerInvariant() }
            return 'Binary:' + ((@($Value) | ForEach-Object { '{0:x2}' -f [int]$_ }) -join '')
        }
        'MultiString' { return 'MultiString:' + ((@($Value) -join ' ') -replace '[|\x00]', ' ') }
        { $_ -in @('DWord', 'QWord') } {
            $n = [int64]$Value
            if ($Kind -eq 'DWord' -and $n -lt 0) { $n += 4294967296 }
            return "${Kind}:$n"
        }
        default { return "${Kind}:$Value" }
    }
}

function Get-ParityIndex {
    # What the tweaks leave behind: values, keys, services and files. HKCU entries also count for HKU\.DEFAULT (see engine\Hives.ps1).
    param([object[]]$Tweaks)
    $ix = @{ Values = @{}; Keys = @{}; DeletedKeys = @{}; Services = @{}; Files = @{} }
    function Add-Hit { param($Table, [string]$Key, [string]$Id, $Want) if (-not $Table.ContainsKey($Key)) { $Table[$Key] = @() }; $Table[$Key] += , @{ Id = $Id; Want = $Want } }
    foreach ($t in $Tweaks) {
        foreach ($a in @($t.Actions)) {
            switch ($a.Type) {
                'Registry' {
                    $op = Get-Prop $a 'Op' 'Set'
                    $paths = @(Get-ParityPath $a.Path)
                    if ($paths[0] -like 'hkcu\*') { $paths += 'hku\.default\' + $paths[0].Substring(5) }
                    foreach ($p in $paths) {
                        switch ($op) {
                            'Set' { Add-Hit $ix.Values "$p|$($a.Name)" $t.Id (Get-ParityData $a.Kind $a.Value); Add-Hit $ix.Keys $p $t.Id 'present' }
                            'DeleteValue' { Add-Hit $ix.Values "$p|$($a.Name)" $t.Id 'absent' }
                            'DeleteKey' { Add-Hit $ix.DeletedKeys $p $t.Id 'absent' }
                            'EnsureKey' { Add-Hit $ix.Keys $p $t.Id 'present' }
                        }
                    }
                }
                'Service' { Add-Hit $ix.Services $a.Name $t.Id ([string]$script:ServiceStartMap[$a.Start]) }
                'File' { if ((Get-Prop $a 'Op' 'Delete') -eq 'Delete') { Add-Hit $ix.Files (Expand-EnvPath $a.Path) $t.Id 'absent' } }
            }
        }
    }
    return $ix
}

function Compare-ParityState {
    # One result per expected entry: @{ Entry; Status = 'same'|'missing'|'conflict'; By = <tweak ids>; Have = <what the tweaks set> }
    param([object[]]$Expected, [object[]]$Tweaks)
    $ix = Get-ParityIndex $Tweaks
    foreach ($e in $Expected) {
        $hits = @(); $want = 'absent'
        switch ($e.kind) {
            'value' {
                $p = Get-ParityPath $e.path
                $hits = @($ix.Values["$p|$($e.name)"] | Where-Object { $_ })
                if ($e.op -ne 'absent') { $want = Get-ParityData $script:ParityKinds[$e.rtype] $e.data }
                elseif ($hits.Count -eq 0) { $hits = @($ix.DeletedKeys.Keys | Where-Object { $p -eq $_ -or $p.StartsWith("$_\") } | ForEach-Object { $ix.DeletedKeys[$_] }) }
            }
            'key' {
                $p = Get-ParityPath $e.path
                if ($e.op -eq 'absent') { $hits = @($ix.DeletedKeys.Keys | Where-Object { $p -eq $_ -or $p.StartsWith("$_\") } | ForEach-Object { $ix.DeletedKeys[$_] }) }
                else { $want = 'present'; $hits = @($ix.Keys.Keys | Where-Object { $p -eq $_ -or $_.StartsWith("$p\") } | Select-Object -First 1 | ForEach-Object { $ix.Keys[$_] }) }
            }
            'service' { $want = [string]$e.data; $hits = @($ix.Services[$e.name] | Where-Object { $_ }) }
            'file' { $hits = @($ix.Files[(Expand-EnvPath $e.path)] | Where-Object { $_ }) }
            default { throw "Unknown kind '$($e.kind)' in the expected end state ($($e.id))" }
        }
        $status = if ($hits.Count -eq 0) { 'missing' } elseif (@($hits | Where-Object { $_.Want -cne $want }).Count -gt 0) { 'conflict' } else { 'same' }
        @{ Entry = $e; Status = $status; By = @($hits | ForEach-Object { $_.Id } | Select-Object -Unique); Have = @($hits | ForEach-Object { $_.Want } | Select-Object -Unique) }
    }
}

function Get-ParityExpected {
    param([string]$File)
    return @((Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json).entries)
}

function Get-ParityException {
    # The reason why an entry is deliberately not ported, or $null.
    param($Entry, [hashtable]$Exceptions)
    $text = '{0}|{1}|{2}' -f $Entry.kind, $Entry.path, (Get-Prop $Entry 'name' '')
    foreach ($x in @($Exceptions.Entries)) { if ($text -like $x.Like) { return $x.Reason } }
    return $null
}
