<#
.SYNOPSIS
    Engine self-tests. No Pester needed, no elevation needed.
    Writes only to HKCU\Software\RemoraSelfTest and %TEMP%\remora-selftest.flag, and cleans both up.
    Also validates the real catalog/ and profiles/ (structure only; nothing is applied).
.EXAMPLE
    powershell -NoProfile -File tests\Invoke-Tests.ps1
#>
$ErrorActionPreference = 'Stop'
$script:Root = Split-Path $PSScriptRoot -Parent
$script:EngineRoot = Join-Path $script:Root 'engine'
$script:Quiet = $true
. (Join-Path $script:EngineRoot 'Common.ps1')
. (Join-Path $script:EngineRoot 'Hives.ps1')
. (Join-Path $script:EngineRoot 'TrustedInstaller.ps1')
foreach ($f in (Get-ChildItem (Join-Path $script:EngineRoot 'Actions') -Filter '*.ps1' | Sort-Object Name)) { . $f.FullName }
. (Join-Path $script:EngineRoot 'Catalog.ps1')
. (Join-Path $script:EngineRoot 'Snapshot.ps1')
. (Join-Path $script:EngineRoot 'Commands.ps1')
. (Join-Path $script:EngineRoot 'Upkeep.ps1')
. (Join-Path $script:EngineRoot 'Updates.ps1')

$script:Pass = 0; $script:Fail = 0
function Check {
    param([string]$Name, [bool]$Cond, [string]$Info = '')
    if ($Cond) { $script:Pass++; Write-Host "  PASS  $Name" -ForegroundColor Green }
    else { $script:Fail++; Write-Host "  FAIL  $Name  $Info" -ForegroundColor Red }
}

$testKey = 'HKCU:\Software\RemoraSelfTest'
$flag = Join-Path $env:TEMP 'remora-selftest.flag'
function Clean { Remove-Item $testKey -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item $flag -Force -ErrorAction SilentlyContinue }

try {
    Clean
    New-Item $testKey -Force | Out-Null
    New-ItemProperty $testKey -Name 'ToDelete' -Value 7 -PropertyType DWord | Out-Null

    Write-Host '== catalog (fixtures)'
    $env:REMORA_CATALOG = Join-Path $PSScriptRoot 'fixtures\catalog'
    $env:REMORA_PROFILES = Join-Path $PSScriptRoot 'fixtures\profiles'
    $cat = Get-Catalog -Force
    Check 'fixture catalog loads 8 tweaks' ($cat.Count -eq 8) "got $($cat.Count)"
    $sel = Select-Tweaks -Profile 'selftest'
    Check 'profile wildcard selects all' ($sel.Count -eq 8)
    Check 'phase ordering: test.dword first' ($sel[0].Id -eq 'test.dword')
    $skip = Select-Tweaks -Profile 'selftest' -Skip 'test.exec,test.del*'
    Check '-Skip leaves tweaks out' ($skip.Count -gt 0 -and $skip.Count -lt $sel.Count -and @($skip | Where-Object { $_.Id -eq 'test.exec' -or $_.Id -like 'test.del*' }).Count -eq 0)
    $threw = $false; try { [void](Select-Tweaks -Profile 'selftest' -Skip 'test.exce') } catch { $threw = $true }
    Check '-Skip refuses a name that does not exist' $threw
    $only = Select-Tweaks -Profile 'selftest' -Only 'test.exec,test.del*'
    Check '-Only filters with wildcards' ($only.Count -eq 2)

    Write-Host '== registry set / verify / undo'
    $t1 = $cat['test.dword']
    $st = Get-TweakStatus $t1
    Check 'fresh state is Pending' ($st.Status -eq 'Pending') $st.Status
    foreach ($ar in $st.Actions) { & ("Invoke-Action" + $ar.Action.Type) $ar.Action $ar.Result }
    $st2 = Get-TweakStatus $t1
    Check 'after apply is Applied' ($st2.Status -eq 'Applied') $st2.Status
    $p = Get-ItemProperty $testKey
    Check 'DWord value written' ($p.Flag -eq 1)
    $raw = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\RemoraSelfTest').GetValue('BigDword')
    Check 'DWord 4294967295 stored as 0xFFFFFFFF (-1 as Int32)' ($raw -eq -1)
    Check 'String value written' ($p.Text -eq 'hello')
    Check 'MultiString written' ((@($p.Multi) -join ',') -eq 'a,b')
    Check 'Binary written' (($p.Bin -join ',') -eq '0,1,255')
    # drift: change a value then re-test
    Set-ItemProperty $testKey -Name Flag -Value 0
    Check 'drift detected after external change' ((Get-TweakStatus $t1).Status -eq 'Pending')
    # undo using priors captured BEFORE the first apply (state was absent)
    $i = 0
    foreach ($ar in $st.Actions) { Undo-ActionRegistry $ar.Action $ar.Result.Prior; $i++ }
    $p = Get-ItemProperty $testKey
    Check 'undo removes values that did not exist before' ($null -eq $p.Flag -and $null -eq $p.Text -and $null -eq $p.Bin)

    Write-Host '== registry delete value / undo restores'
    $t2 = $cat['test.delete']
    $s2 = Get-TweakStatus $t2
    Check 'delete: Pending while value exists' ($s2.Status -eq 'Pending')
    Invoke-ActionRegistry $s2.Actions[0].Action $s2.Actions[0].Result
    Check 'delete: value gone -> Applied' ((Get-TweakStatus $t2).Status -eq 'Applied')
    Undo-ActionRegistry $s2.Actions[0].Action $s2.Actions[0].Result.Prior
    Check 'delete undo restores value 7' ((Get-ItemProperty $testKey).ToDelete -eq 7)

    Write-Host '== snapshot JSON round trip'
    $run = New-RunRecord 'selftest'
    Add-RunEntry $run 'test.delete' 0 $s2.Actions[0].Action $s2.Actions[0].Result.Prior
    $back = @(Get-RunRecords) | Where-Object { $_.Run -eq $run.Run } | Select-Object -First 1
    Check 'run record readable' ($null -ne $back -and $back.Entries.Count -eq 1)
    $act = ConvertTo-Hashtable $back.Entries[0].Action
    Check 'action converts back to hashtable' ($act -is [hashtable] -and $act.Op -eq 'DeleteValue')
    Remove-Item (Join-Path $script:RunsDir ($run.Run + '.json')) -Force -ErrorAction SilentlyContinue

    Write-Host '== exec / not-applicable / build gate'
    $t3 = $cat['test.exec']
    Check 'exec Pending first' ((Get-TweakStatus $t3).Status -eq 'Pending')
    $s3 = Get-TweakStatus $t3
    Invoke-ActionExec $s3.Actions[0].Action $s3.Actions[0].Result
    Check 'exec Applied after apply' ((Get-TweakStatus $t3).Status -eq 'Applied')
    Undo-ActionExec $s3.Actions[0].Action $null
    Check 'exec revert runs' (-not (Test-Path $flag))
    Check 'missing service is NotApplicable' ((Get-TweakStatus $cat['test.service-na']).Status -eq 'NotApplicable')
    Check 'build gate skips' ((Get-TweakStatus $cat['test.badbuild']).Status -eq 'SkippedBuild')

    Write-Host '== validation catches bad definitions'
    $bad = @(
        (Test-ActionDefinition @{ Type = 'Registry'; Path = 'HKLM\X'; Name = 'a'; Kind = 'DWord' } 'x')
        (Test-ActionDefinition @{ Type = 'Registry'; Path = 'C:\x'; Name = 'a'; Kind = 'DWord'; Value = 1 } 'x')
        (Test-ActionDefinition @{ Type = 'Service'; Name = 'a'; Start = 'Sometimes' } 'x')
        (Test-ActionDefinition @{ Type = 'Nope' } 'x')
        (Test-ActionDefinition @{ Type = 'Exec'; Apply = '1' } 'x')
    )
    Check 'each malformed action reports a problem' (@($bad | Where-Object { $_ }).Count -ge 5) "got $(@($bad | Where-Object { $_ }).Count)"
    Check 'valid action reports none' (@(Test-ActionDefinition @{ Type = 'Registry'; Path = 'HKCU\Software\x'; Name = 'a'; Kind = 'DWord'; Value = 1 } 'x').Count -eq 0)

    Write-Host '== cbs action (throwaway hive, fake DISM)'
    foreach ($n in (Get-CbsManifest).Packages.Keys) { Check "cab matches its pin: $n" (Test-Path (Get-CbsCab $n)) }
    Check 'unknown package is a problem' (@(Test-ActionDefinition @{ Type = 'Cbs'; Package = 'Nope' } 'x').Count -eq 1)
    $manifest = Get-CbsManifest
    $good = $manifest.Packages.AI.Sha256; $manifest.Packages.AI.Sha256 = '0' * 64
    Check 'changed cab is refused' (@(Test-ActionDefinition @{ Type = 'Cbs'; Package = 'AI' } 'x').Count -eq 1)
    $manifest.Packages.AI.Sha256 = $good

    $cbsReal = @($script:CbsHive, $script:CbsPackagesKey, $script:CbsRootSlot)
    $realDism = ${function:Invoke-Dism}; $realRepair = ${function:Register-CbsRepair}
    $script:CbsHive = [Microsoft.Win32.Registry]::CurrentUser
    $script:CbsPackagesKey = 'Software\RemoraSelfTest\Packages'; $script:CbsRootSlot = 'Software\RemoraSelfTest\Slot'
    $manifest.Packages.Defender.KeepKeys = @('Software\RemoraSelfTest\Keep')
    $script:DismCalls = @()
    try {
        function Invoke-Dism { param([string[]]$Arguments) $script:DismCalls += , $Arguments }
        function Register-CbsRepair { param([string]$Package, [string]$Command) $script:Repair = "$Package|$Command" }
        function Set-FakePackage {
            param([string]$Name, [int]$State)
            $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Software\RemoraSelfTest\Packages\$Name")
            $k.SetValue('CurrentState', $State, [Microsoft.Win32.RegistryValueKind]::DWord); $k.Close()
        }
        $a = @{ Type = 'Cbs'; Package = 'Defender' }
        $pkg = 'Revision-ReviOS-Defender-Removal~31bf3856ad364e35~amd64~~2.4.0.0'
        $before = Test-ActionCbs $a
        Check 'cbs: absent is Pending' ($before.Status -eq 'Pending')
        Invoke-ActionCbs $a $before
        Check 'cbs: apply creates the certificate slot' (Test-Path "$testKey\Slot")
        Check 'cbs: apply adds the cab with /IgnoreCheck' ($script:DismCalls.Count -eq 1 -and $script:DismCalls[0] -contains '/IgnoreCheck' -and $script:DismCalls[0][-1] -like '/PackagePath:*Defender*.cab')
        Set-FakePackage 'Revision-ReviOS-Defender-Removal~31bf3856ad364e35~amd64~~2.3.0.0' 0x70
        Check 'cbs: older version is still Pending' ((Test-ActionCbs $a).Status -eq 'Pending')
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\RemoraSelfTest\Packages')
        Set-FakePackage $pkg 0x60
        $wait = Test-ActionCbs $a
        Check 'cbs: waiting for the restart is Applied' ($wait.Status -eq 'Applied' -and $wait.Detail -eq 'restart pending')
        Set-FakePackage $pkg 0x70
        Check 'cbs: installed is Applied' ((Test-ActionCbs $a).Status -eq 'Applied')
        $script:DismCalls = @()
        Undo-ActionCbs $a @{ Installed = @($pkg) }
        Check 'cbs: undo leaves a package it did not install' ($script:DismCalls.Count -eq 0)
        Undo-ActionCbs $a (ConvertTo-Hashtable (ConvertFrom-Json (ConvertTo-StableJson $before.Prior)))
        Check 'cbs: undo removes the package by name' ($script:DismCalls.Count -eq 1 -and $script:DismCalls[0] -contains "/PackageName:$pkg")
        Check 'cbs: undo keeps the policy keys and registers the repair' ((Test-Path "$testKey\Keep") -and $script:Repair -like 'Defender|*wscsvc*')
        # The servicing stack cannot load the Default user's hive while it is mounted here.
        $realDismount = ${function:Dismount-UserHives}; $script:Dismounts = 0
        try {
            function Dismount-UserHives { $script:Dismounts++ }
            function Add-WindowsCapability { [CmdletBinding()] param([switch]$Online, [string]$Name) $script:CapTries++; if ($script:CapTries -eq 1) { throw 'download failed' } }
            function Start-Sleep { param([int]$Seconds) }
            $script:CapTries = 0
            Undo-ActionCapability @{ Type = 'Capability'; Name = 'X' } @('X~~~~1')
            Check 'capability: undo releases the hives and tries a failed download again' ($script:Dismounts -eq 1 -and $script:CapTries -eq 2)
            $body = "$realDism"
            Check 'cbs: DISM only runs after the hives are released' ($body.IndexOf('Dismount-UserHives') -ge 0 -and $body.IndexOf('Dismount-UserHives') -lt $body.IndexOf('dism.exe'))
        }
        finally { ${function:Dismount-UserHives} = $realDismount; Remove-Item Function:\Add-WindowsCapability, Function:\Start-Sleep }
        $threw = $false; try { Undo-ActionService @{ Type = 'Service'; Name = 'NoSuchServiceXyz'; Start = 'Disabled' } @{ Start = 2; Delayed = $null } } catch { $threw = $true }
        Check 'service: undo skips a service that a cab removed' (-not $threw)
        Set-FakePackage $pkg 5
        Check 'cbs: uninstall pending is Pending' ((Test-ActionCbs $a).Status -eq 'Pending')
    }
    finally {
        ${function:Invoke-Dism} = $realDism; ${function:Register-CbsRepair} = $realRepair
        $script:CbsHive, $script:CbsPackagesKey, $script:CbsRootSlot = $cbsReal
        $script:CbsManifest = $null
    }

    Write-Host '== undo finds user hives that were mounted under another name'
    $keepTargets = $script:UserTargets; $me = Get-CurrentUserSid
    try {
        $script:UserTargets = @(@{ Name = 'Default'; Root = 'HKU\Remora_Default'; Kind = 'default' }, @{ Name = $me; Root = "HKU\$me"; Kind = 'user' })
        Check 'default hive maps to its mount' ((Resolve-SavedHivePath 'HKU\Remora_Default\Software\x') -eq 'HKU\Remora_Default\Software\x')
        Check 'user mounted during apply, signed in now' ((Resolve-SavedHivePath ('HKU\Remora_' + ($me -replace '[^0-9]', '_') + '\Software\x')) -eq "HKU\$me\Software\x")
        $script:UserTargets = @(@{ Name = $me; Root = 'HKU\Remora_mounted'; Kind = 'user' })
        Check 'user signed in during apply, mounted now' ((Resolve-SavedHivePath "HKU\$me\Software\x") -eq 'HKU\Remora_mounted\Software\x')
        Check 'unknown user is skipped' ($null -eq (Resolve-SavedHivePath 'HKU\S-1-5-21-1-2-3-4\Software\x'))
        Check 'machine path is unchanged' ((Resolve-SavedHivePath 'HKLM\SOFTWARE\x') -eq 'HKLM\SOFTWARE\x')
        $script:UserTargets = @(@{ Name = 'Default'; Root = "HKU\$me"; Kind = 'default' })
        Undo-ActionRegistry @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Restored'; Op = 'DeleteValue' } @(@{ Target = 'HKU\Remora_Default\Software\RemoraSelfTest'; KeyExists = $true; ValueExists = $true; Kind = 'String'; Data = 'back' })
        Check 'undo restores a value into the mapped hive' ((Get-ItemProperty $testKey).Restored -eq 'back')
        # The first hive does not exist (HKU itself takes no new keys), the second one does.
        $script:UserTargets = @(@{ Name = 'gone'; Root = 'HKU\Remora_NoSuchHive'; Kind = 'user' }, @{ Name = $me; Root = "HKU\$me"; Kind = 'user' })
        $threw = $false
        try { Invoke-ActionRegistry @{ Type = 'Registry'; Path = 'HKCU\Software\RemoraSelfTest'; Name = 'Second'; Kind = 'DWord'; Value = 5 } $null } catch { $threw = $true }
        Check 'a hive that refuses the write does not stop the others, and is reported' ($threw -and (Get-ItemProperty $testKey).Second -eq 5)
    }
    finally { $script:UserTargets = $keepTargets }

    Write-Host '== registry helpers'
    Check 'DWORD 4294967295 -> -1' ((ConvertTo-RegData 'DWord' 4294967295) -eq -1)
    Check 'DWORD 0x7FFFFFFF stays' ((ConvertTo-RegData 'DWord' 2147483647) -eq 2147483647)
    $bin = ConvertTo-RegData 'Binary' '0a-ff'
    Check 'Binary hex parse' ($bin.Length -eq 2 -and $bin[0] -eq 10 -and $bin[1] -eq 255)
    Check 'Binary int-array parse' ((ConvertTo-RegData 'Binary' @(1, 2, 3)).Length -eq 3)
    Check 'HKCU path expands to >=1 target' (@(Resolve-RegPath 'HKCU\Software\x').Count -ge 1)

    Write-Host '== full pipeline: apply -> status -> drift -> apply -DriftOnly -> revert (fake admin, temp state dir)'
    $realRuns = $script:RunsDir; $realState = $script:StateFile; $realTargets = $script:UserTargets
    $tmpData = Join-Path $env:TEMP ('remora-test-' + [guid]::NewGuid().ToString('N'))
    $script:DataDir = $tmpData; $script:RunsDir = Join-Path $tmpData 'runs'; $script:LogDir = Join-Path $tmpData 'logs'
    $script:StateFile = Join-Path $tmpData 'state.json'; $script:LogFile = $null
    Initialize-DataDir
    $sid = Get-CurrentUserSid
    $script:UserTargets = @(@{ Name = $sid; Root = "HKU\$sid"; Kind = 'user' })   # never load other hives in tests
    function Test-IsAdmin { return $true }                                         # shadows the real check for this run only
    Remove-Item $testKey -Recurse -Force -ErrorAction SilentlyContinue
    New-Item $testKey -Force | Out-Null; New-ItemProperty $testKey -Name 'ToDelete' -Value 7 -PropertyType DWord | Out-Null
    $env:REMORA_CATALOG = Join-Path $PSScriptRoot 'fixtures\catalog'
    $env:REMORA_PROFILES = Join-Path $PSScriptRoot 'fixtures\profiles'
    $null = Get-Catalog -Force
    $rc = Invoke-Apply -Profile 'selftest' -Yes -NoExplorerRestart
    Check 'apply returns 0' ($rc -eq 0) "rc=$rc"
    Check 'apply wrote Flag' ((Get-ItemProperty $testKey).Flag -eq 1)
    Check 'apply runs a tweak whose key an earlier tweak of the same run made' ((Get-ItemProperty "$testKey\Made").Child -eq 3)
    Check 'apply runs an action that a later action of the same tweak made necessary' ((Test-Path "$testKey\Ran") -and $null -eq (Get-ItemProperty $testKey).Leftover)
    Check 'apply deleted ToDelete' ($null -eq (Get-ItemProperty $testKey).ToDelete)
    Check 'apply created flag file via Exec' (Test-Path $flag)
    $st = Get-State
    Check 'state records applied tweaks' ($st.Applied.ContainsKey('test.dword') -and $st.Applied.ContainsKey('test.delete') -and $st.Applied.ContainsKey('test.exec'))
    Check 'status clean (no drift)' ((Invoke-Status -Profile 'selftest') -eq 0)
    Remove-ItemProperty "$testKey\New" -Name 'Blocked'
    $said = Invoke-Status -Profile 'selftest' 6>&1
    Check 'status names an optional value that is not set, without calling it drift' ("$said" -match 'test\.optional: .*Blocked' -and @($said)[-1] -eq 0)
    Set-ItemProperty $testKey -Name Flag -Value 0
    Check 'status reports drift (exit 1)' ((Invoke-Status -Profile 'selftest') -eq 1)
    Check 'apply -DriftOnly repairs only drift' ((Invoke-Apply -Profile 'selftest' -Yes -DriftOnly -NoExplorerRestart) -eq 0 -and (Get-ItemProperty $testKey).Flag -eq 1)

    Write-Host '== finishing task: a full pass first, then only the sweep tweaks, then it removes itself'
    $script:Tasks = @()
    function Register-StartupTask { param([string]$Name) $script:Tasks += "+$Name" }     # shadows for this run only
    function Unregister-RemoraTask { param([string]$Name) $script:Tasks += "-$Name" }
    $s = Get-State; Register-Finish $s; $s.Applied.Remove('test.delete'); $s.Retry['test.delete'] = @{}; Save-State $s
    Set-ItemProperty $testKey -Name Flag -Value 0; New-ItemProperty $testKey -Name 'ToDelete' -Value 7 -PropertyType DWord | Out-Null
    [void](Invoke-Finish); $s = Get-State
    Check 'finish: the first run repairs drift and retries what did not work' ((Get-ItemProperty $testKey).Flag -eq 1 -and $null -eq (Get-ItemProperty $testKey).ToDelete -and $s.Finish.Runs -eq 1 -and $s.Finish.Clean -eq 0)
    Check 'finish: a retried tweak becomes an applied one' ($s.Applied.ContainsKey('test.delete') -and -not $s.Retry.ContainsKey('test.delete'))
    Set-ItemProperty $testKey -Name Flag -Value 0; Remove-Item $flag
    [void](Invoke-Finish)
    Check 'finish: later runs only touch sweep tweaks' ((Test-Path $flag) -and (Get-ItemProperty $testKey).Flag -eq 0)
    [void](Invoke-Finish); [void](Invoke-Finish)
    Check 'finish: stays until 3 clean runs in a row' ($script:Tasks -join ',' -eq '+Remora-Finish' -and (Get-State).Finish.Clean -eq 2)
    [void](Invoke-Finish)
    Check 'finish: then the task is removed' ($script:Tasks -join ',' -eq '+Remora-Finish,-Remora-Finish' -and -not (Get-State).ContainsKey('Finish'))

    Write-Host '== updates run (Windows Update, the pause and the restart are replaced)'
    $day = [datetime]'2026-12-10 12:34:56'; $raw = [BitConverter]::GetBytes($day.ToFileTime())
    if ($raw[3] -lt 0x80) { $day = $day.AddSeconds(215); $raw = [BitConverter]::GetBytes($day.ToFileTime()) }     # the low half must be negative as a DWORD
    Check 'a date from two signed registry numbers' ([BitConverter]::ToInt32($raw, 0) -lt 0 -and (ConvertFrom-FileTimeParts ([BitConverter]::ToInt32($raw, 4)) ([BitConverter]::ToInt32($raw, 0))) -eq $day)
    $upgrade = '3689BDC8-B205-4AF4-8D4A-A63924C5E9D5'
    $script:Offer = @(
        @{ Title = 'CU'; Type = 1; Optional = $false; Categories = @('a') }
        @{ Title = 'Driver'; Type = 2; Optional = $false; Categories = @() }
        @{ Title = 'Preview'; Type = 1; Optional = $true; Categories = @('a') }
        @{ Title = 'Version'; Type = 1; Optional = $false; Categories = @('a', $upgrade) }
    )
    Check 'updates: drivers, previews and new versions are left out' ((@($script:Offer | ForEach-Object { Get-UpdateSkipReason $_ }) -join ',') -eq ',driver,optional preview,new Windows version')
    $script:Did = @(); $script:Paused = $true; $script:Answer = @{ RebootRequired = $false; Results = @(@{ Title = 'CU'; Ok = $true; Code = '' }) }
    function Test-UpdateRestartPending { $false }
    function Get-PauseEnd { if ($script:Paused) { [datetimeoffset]::MaxValue } }
    function Test-UpdatePause { $script:Paused }
    function Set-UpdatePause { $script:Paused = $true; $script:Did += 'pause' }
    function Clear-UpdatePause { $script:Paused = $false; $script:Did += 'resume' }
    function Find-Updates { $script:Did += "search paused=$($script:Paused)"; @{ Session = $null; Items = $script:Offer } }
    function Install-Updates { param($Session, $Items) $script:Did += 'install ' + (($Items | ForEach-Object { $_.Title }) -join '+'); if ($script:Answer -is [string]) { throw $script:Answer }; $script:Answer }
    function Start-UpdateRestart { $script:Did += 'restart' }
    $s = Get-State; $s.Applied[$script:PauseTweak] = @{ Run = 'x' }; Save-State $s
    Set-ItemProperty $testKey -Name Flag -Value 0
    $rc = Invoke-Updates -Mode run -Yes
    Check 'updates run: resume, search, install, pause' ($rc -eq 0 -and ($script:Did -join ',') -eq 'resume,search paused=False,install CU,pause')
    Check 'updates run: repairs drift at once when no restart is needed' ((Get-ItemProperty $testKey).Flag -eq 1)
    $script:Did = @(); [void](Invoke-Updates -Mode run -DryRun)
    Check 'updates run -DryRun installs nothing and pauses again' (($script:Did -join ',') -eq 'resume,search paused=False,pause')
    $script:Did = @(); $script:Answer = 'no network'; $threw = $false
    try { [void](Invoke-Updates -Mode run -Yes) } catch { $threw = $true }
    Check 'updates run: paused again after an error' ($threw -and $script:Paused)
    $script:Did = @(); $script:Tasks = @(); $script:Answer = @{ RebootRequired = $true; Results = @(@{ Title = 'CU'; Ok = $true; Code = '' }, @{ Title = 'Other'; Ok = $false; Code = 'result 4' }) }
    $rc = Invoke-Updates -Mode run -Yes; $s = Get-State
    Check 'updates run: a restart leaves the rest to the finishing task' ($rc -eq 1 -and $script:Did[-1] -eq 'restart' -and -not $script:Paused -and $script:Tasks -join ',' -eq '+Remora-Finish' -and $s.Finish.Runs -eq 0 -and $s.Update.Titles -eq 'CU')
    Set-ItemProperty $testKey -Name Flag -Value 0
    [void](Invoke-Finish); $s = Get-State
    Check 'finish after an update: repairs drift and forgets the update' ((Get-ItemProperty $testKey).Flag -eq 1 -and -not $s.ContainsKey('Update') -and $s.Finish.Runs -eq 1)
    $script:Did = @(); [void](Invoke-Updates -Mode run -Yes -NoRestart)
    Check 'updates run -NoRestart does not restart' ($script:Did -notcontains 'restart')
    $s = Get-State; $s.Applied.Remove($script:PauseTweak); $s.Remove('Finish'); $s.Remove('Update'); Save-State $s
    $script:Did = @(); $script:Paused = $false; $script:Offer = @(); [void](Invoke-Updates -Mode run -Yes)
    Check 'updates run: updates that were not paused stay that way' (($script:Did -join ',') -eq 'resume,search paused=False')
    . (Join-Path $script:EngineRoot 'Updates.ps1')                                 # the real functions again

    Remove-ItemProperty "$testKey\New" Blocked
    [void](Invoke-Apply -Only 'test.optional' -DriftOnly -Yes -NoExplorerRestart)
    Check 'an optional value is tried again, but is no work for the finishing task' ($script:LastWork -eq 0 -and (Get-ItemProperty "$testKey\New").Blocked -eq 1)
    . (Join-Path $script:EngineRoot 'Upkeep.ps1')                                  # the real functions again; also forgets the lock
    [gc]::Collect(); [gc]::WaitForPendingFinalizers()
    $hold = [IO.File]::Open((Join-Path $script:DataDir 'lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    $threw = $false; try { Enter-RemoraLock -TimeoutMinutes 0 } catch { $threw = $_.Exception.Message -like '*still active*' }
    $hold.Close(); Enter-RemoraLock -TimeoutMinutes 0
    Check 'a second run waits for the first one' ($threw -and $script:Lock)
    foreach ($f in @(Get-RunRecords | Select-Object -First ((Get-RunRecords).Count - 2))) { Remove-Item (Join-Path $script:RunsDir "$($f.Run).json") }

    Check 'revert last run only undoes that run (Flag back to drifted value 0)' ((Invoke-Revert -Run 'last' -Yes) -eq 0 -and (Get-ItemProperty $testKey).Flag -eq 0)
    Check 'second apply did not overwrite the first snapshot' (@(Get-RunRecords).Count -eq 2)
    $s = Get-State; $s.Applied['test.already'] = @{ Run = 'verified' }; $s.Finish = @{ Runs = 1; Clean = 0 }; Save-State $s     # in place before the first apply, so in no snapshot
    $realUnregister = ${function:Unregister-RemoraTask}; $script:Tasks = @()
    function Unregister-RemoraTask { param([string]$Name) $script:Tasks += $Name }
    Check 'revert -Only restores the ORIGINAL state' ((Invoke-Revert -Only 'test.*' -Yes) -eq 0)
    ${function:Unregister-RemoraTask} = $realUnregister; $s = Get-State
    Check 'revert of everything forgets all tweaks and removes the finishing task' ($s.Applied.Count -eq 0 -and -not $s.ContainsKey('Finish') -and $script:Tasks -join ',' -eq 'Remora-Finish')
    $pp = Get-ItemProperty $testKey
    Check 'revert removed Flag/Text' ($null -eq $pp.Flag -and $null -eq $pp.Text)
    Check 'revert restored ToDelete=7' ($pp.ToDelete -eq 7)
    Check 'revert leaves no empty key that apply made' ((Test-Path $testKey) -and -not (Test-Path "$testKey\New"))
    Check 'revert ran exec Revert (flag file gone)' (-not (Test-Path $flag))
    $realUndo = ${function:Undo-ActionCbs}, ${function:Undo-ActionService}; $script:Order = @()
    function Undo-ActionCbs { param($Action, $Prior) $script:Order += $Action.Package }
    function Undo-ActionService { param($Action, $Prior) $script:Order += $Action.Name }
    $r = New-RunRecord 'order'
    Add-RunEntry $r 'order.a' 0 @{ Type = 'Cbs'; Package = 'cab' } $null
    Add-RunEntry $r 'order.b' 0 @{ Type = 'Service'; Name = 'first' } $null
    Add-RunEntry $r 'order.b' 1 @{ Type = 'Service'; Name = 'second' } $null
    [void](Invoke-Revert -Only 'order.*' -Yes)
    Check 'revert undoes newest first and the cabs last' ($script:Order -join ',' -eq 'second,first,cab')
    function Undo-ActionService { param($Action, $Prior) $script:Order += "$($Action.Name)=$Prior" }
    $script:Order = @()
    $r = New-RunRecord 'older'; Add-RunEntry $r 'grown.a' 0 @{ Type = 'Service'; Name = 'old'; Start = 'Manual' } 'before'
    $r = New-RunRecord 'newer'
    Add-RunEntry $r 'grown.a' 0 @{ Type = 'Service'; Name = 'added'; Start = 'Disabled' } 'before'
    Add-RunEntry $r 'grown.a' 1 @{ Type = 'Service'; Name = 'old'; Start = 'Disabled' } 'after'
    [void](Invoke-Revert -Only 'grown.*' -Yes)
    Check 'revert also undoes an action that a later version added to the tweak' (($script:Order | Sort-Object) -join ',' -eq 'added=before,old=before')
    ${function:Undo-ActionCbs}, ${function:Undo-ActionService} = $realUndo
    Remove-Item Function:\Test-IsAdmin -ErrorAction SilentlyContinue
    . (Join-Path $script:EngineRoot 'Common.ps1')                                  # restore the real Test-IsAdmin
    Exit-RemoraLock
    $keepRoot = $script:Root; $keepStage = $script:StageDir
    $script:StageDir = Join-Path $tmpData 'stage'
    Copy-Remora -IfPresent
    Check 'no copy for the tasks unless one is there' (-not (Test-Path $script:StageDir))
    Copy-Remora
    $script:Root = $script:StageDir; $env:REMORA_CATALOG = $null; $env:REMORA_PROFILES = $null
    Check 'the copy for the tasks is complete (catalog valid, cabs included)' ((Invoke-Validate) -eq 0 -and (Test-Path "$($script:StageDir)\remora.ps1") -and (Test-Path "$($script:StageDir)\apps\Install-Apps.ps1"))
    $script:Root = $keepRoot; $script:StageDir = $keepStage
    Remove-Item $tmpData -Recurse -Force -ErrorAction SilentlyContinue
    $script:RunsDir = $realRuns; $script:StateFile = $realState; $script:UserTargets = $realTargets

    Write-Host '== real catalog + profiles'
    Remove-Item Env:\REMORA_CATALOG, Env:\REMORA_PROFILES -ErrorAction SilentlyContinue
    $real = Get-Catalog -Force -Lenient
    Check ("real catalog loads (" + $real.Count + " tweaks)") ($real.Count -ge 0)
    $probs = Invoke-Validate
    Check 'all profile entries resolve to catalog tweaks' ($probs -eq 0) "$probs unresolved"

    Check 'the sweep covers the apps Windows installs again' (@('ai.remove-copilot-appx', 'appx.start-experiences', 'edge.remove-teams', 'edge.edgeupdate-manual' | Where-Object { (Get-SweepIds) -notcontains $_ }).Count -eq 0)

    Write-Host '== scheduled tasks: folders and wildcards'
    Check 'a task folder works with and without the last backslash' (@(Get-TaskMatches '\Microsoft\Windows\Defrag' 'ScheduledDefrag').Count -eq 1 -and @(Get-TaskMatches '\Microsoft\Windows\Defrag\' 'ScheduledDefrag').Count -eq 1)
    Check 'a folder that ends in * covers the subfolders' (@(Get-TaskMatches '\Microsoft\Windows\*' 'ScheduledDefrag').Count -eq 1)
    Check 'a folder that does not exist is not applicable' ((Test-ActionScheduledTask @{ Type = 'ScheduledTask'; Path = '\No Such Folder\*'; Name = '*' }).Status -eq 'NotApplicable')

    Write-Host '== every script parses, app groups are complete'
    $broken = @(foreach ($f in Get-ChildItem $script:Root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notlike '*\references\*' }) {
            $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e); if ($e) { "$($f.Name): $($e[0].Message)" } })
    Check 'Windows PowerShell 5.1 parses every script' ($broken.Count -eq 0) ($broken -join '; ')
    $groups = @(Get-ChildItem (Join-Path $script:Root 'apps\groups') -Filter *.json)
    $empty = @($groups | Where-Object { @((Get-Content $_.FullName -Raw | ConvertFrom-Json).Sources[0].Packages | Where-Object { $_.PackageIdentifier }).Count -eq 0 })
    Check 'app groups load, base among them' ($groups.BaseName -contains 'base' -and $empty.Count -eq 0)

    Write-Host '== playbook parity'
    . (Join-Path $script:Root 'tools\Parity.ps1')
    $sample = @(
        [pscustomobject]@{ id = 'a'; kind = 'value'; path = 'HKLM\SYSTEM\ControlSet001\X'; name = 'V'; op = 'present'; rtype = 'REG_DWORD'; data = '4294967295' }
        [pscustomobject]@{ id = 'b'; kind = 'value'; path = 'HKU\S-1-5-18\Software\X'; name = ''; op = 'present'; rtype = 'REG_SZ'; data = 'Yes' }
        [pscustomobject]@{ id = 'c'; kind = 'value'; path = 'HKCR\X\Sub'; name = 'V'; op = 'absent'; rtype = $null; data = $null }
        [pscustomobject]@{ id = 'd'; kind = 'key'; path = 'HKCU\Software\Y'; op = 'present' }
        [pscustomobject]@{ id = 'e'; kind = 'service'; name = 'DiagTrack'; op = 'start'; data = '4' }
        [pscustomobject]@{ id = 'f'; kind = 'file'; path = '%WinDir%\x.txt'; op = 'absent' }
    )
    $good = @{ Id = 'good'; Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\X'; Name = 'V'; Kind = 'DWord'; Value = -1 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\X'; Name = ''; Kind = 'String'; Value = 'Yes' }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Classes\X'; Op = 'DeleteKey' }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Y\Deep'; Op = 'EnsureKey' }
            @{ Type = 'Service'; Name = 'diagtrack'; Start = 'Disabled' }
            @{ Type = 'File'; Path = '%SystemRoot%\X.txt' }
        ) }
    Check 'parity: spellings of the same state match' ((@(Compare-ParityState $sample @($good)) | ForEach-Object { $_.Status }) -join ',' -eq 'same,same,same,same,same,same')
    Check 'parity: nothing set is missing' (@(Compare-ParityState $sample @(@{ Id = 'none'; Actions = @() }) | Where-Object { $_.Status -eq 'missing' }).Count -eq 6)
    $bad = @{ Id = 'bad'; Actions = @( @{ Type = 'Registry'; Path = 'HKCU\Software\X'; Name = ''; Kind = 'ExpandString'; Value = 'Yes' } ) }
    Check 'parity: a second tweak with another value is a conflict' (@(Compare-ParityState $sample @($good, $bad))[1].Status -eq 'conflict')
    $expected = Get-ParityExpected (Join-Path $script:Root 'tests\parity\endstate-expected.json')
    $exceptions = Import-PowerShellDataFile (Join-Path $script:Root 'tests\parity\not-ported.psd1')
    $open = @(Compare-ParityState $expected (Select-Tweaks -Profile 'playbook') | Where-Object { $_.Status -ne 'same' -and -not (Get-ParityException $_.Entry $exceptions) })
    Check ("the playbook profile sets all $($expected.Count) expected entries, except the explained ones") ($expected.Count -gt 900 -and $open.Count -eq 0) (($open | Select-Object -First 5 | ForEach-Object { "$($_.Status) $($_.Entry.id)" }) -join '; ')
    foreach ($x in $exceptions.Entries) { Check "exception still needed: $($x.Like)" (@($expected | Where-Object { Get-ParityException $_ @{ Entries = @($x) } }).Count -gt 0) }
}
finally {
    Remove-Item Env:\REMORA_CATALOG, Env:\REMORA_PROFILES -ErrorAction SilentlyContinue
    Clean
    Dismount-UserHives
}
Write-Host ''
Write-Host ("{0} passed, {1} failed" -f $script:Pass, $script:Fail) -ForegroundColor $(if ($script:Fail -eq 0) { 'Green' } else { 'Red' })
exit $(if ($script:Fail -eq 0) { 0 } else { 1 })
