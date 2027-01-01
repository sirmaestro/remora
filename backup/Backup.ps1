# Backup.ps1 (`remora.ps1 backup`) - saves your files and app settings before a reinstall and puts them back afterwards.
#
# It keeps only what cannot simply be downloaded again: installers, caches, logs, temp files, build folders, OneDrive
# online-only placeholders and other re-creatable files are left out, and the plan shows exactly what and why.
# Run it as the user whose data you want to save (not elevated, unless that is the same user). What to keep is in rules.json.
#
# Usage:
#   remora.ps1 backup plan   [-Include Files,Apps] [-ExtraPath <dir>]
#   remora.ps1 backup export -Path <backup folder> [-Include ...] [-ExtraPath ...] [-IncludeSecrets] [-MaxFileMB <n>]
#   remora.ps1 backup import -Path <backup folder> [-DryRun] [-Overwrite]
#
#   Plan     : walks the sources and prints what would be saved and what would be skipped (by reason). Writes nothing.
#   Export   : copies the kept files to <Path>\data, writes <Path>\manifest.json, registry exports, a winget package list
#              (so installers are re-fetched instead of stored) and, with -IncludeSecrets, SSH keys, Firefox logins and
#              Wi-Fi profiles with their keys in clear text. Keep such a backup somewhere private.
#   Import   : puts everything back for the CURRENT user (known folders are resolved on this machine, so a moved
#              Documents folder is fine). A file that already exists is kept when it is the same, or newer unless
#              -Overwrite. -DryRun lists what would happen.
# Never touches anything outside the user's own profile except the backup folder. Keep this file ASCII-only
# (Windows PowerShell 5.1).
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Plan', 'Export', 'Import')][string]$Action,
    [string]$Path,
    [ValidateSet('Files', 'Apps')][string[]]$Include = @('Files', 'Apps'),
    [string[]]$ExtraPath = @(),
    [switch]$IncludeSecrets,
    [switch]$Overwrite,
    [switch]$DryRun,
    [int]$MaxFileMB = 0,
    [string]$RulesFile,
    [string]$PlanFile
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RulesFile) { $RulesFile = Join-Path $scriptDir 'rules.json' }

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

# Runs a native program and returns its exit code. Windows PowerShell 5.1 turns any stderr text (reg.exe prints its
# success message there) into a terminating error under $ErrorActionPreference = 'Stop', so relax it for the call.
function Invoke-Native([string]$Exe, [string[]]$Arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $Exe @Arguments 2>&1 | Out-Null; return $LASTEXITCODE } finally { $ErrorActionPreference = $old }
}

# \\?\ lets .NET handle paths longer than 260 characters.
function Get-LongPath([string]$p) {
    if ($p.Length -ge 240 -and -not $p.StartsWith('\\?\')) { return '\\?\' + $p }
    return $p
}

if (-not (Test-Path -LiteralPath $RulesFile)) { throw "Rules file not found: $RulesFile" }
$rules = Get-Content -LiteralPath $RulesFile -Raw -Encoding UTF8 | ConvertFrom-Json

# --- Locations ---------------------------------------------------------------------------------------------------------
function Get-KnownFolderPath([string]$Name) {
    switch ($Name) {
        'Desktop'   { return [Environment]::GetFolderPath('DesktopDirectory') }
        'Documents' { return [Environment]::GetFolderPath('MyDocuments') }
        'Pictures'  { return [Environment]::GetFolderPath('MyPictures') }
        'Music'     { return [Environment]::GetFolderPath('MyMusic') }
        'Videos'    { return [Environment]::GetFolderPath('MyVideos') }
        'Downloads' {
            $k = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
            $v = (Get-ItemProperty -LiteralPath $k -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
            if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
            return (Join-Path $env:USERPROFILE 'Downloads')
        }
    }
}

function Get-RootPath([string]$Token) {
    if ($Token -like 'Known\*') { return Get-KnownFolderPath ($Token.Substring(6)) }
    switch ($Token) {
        'Home'    { return $env:USERPROFILE }
        'Roaming' { return $env:APPDATA }
        'Local'   { return $env:LOCALAPPDATA }
    }
    return $null
}

# --- Exclusion bookkeeping ---------------------------------------------------------------------------------------------
$script:excluded = @{}
function Add-Excluded([string]$Reason, [string]$Item, [long]$Bytes) {
    if (-not $script:excluded.ContainsKey($Reason)) { $script:excluded[$Reason] = [ordered]@{ Count = 0; Bytes = [long]0; Samples = New-Object System.Collections.ArrayList } }
    $e = $script:excluded[$Reason]
    $e.Count++; $e.Bytes += $Bytes
    if ($e.Samples.Count -lt 15) { [void]$e.Samples.Add($Item) }
}

function Get-DirBytes([string]$Dir) {
    $total = [long]0
    try {
        foreach ($f in ([IO.DirectoryInfo](Get-LongPath $Dir)).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $total += $f.Length }
    } catch { }
    return $total
}

$excludeDirs = @($rules.excludeDirNames | ForEach-Object { $_.ToLowerInvariant() })
$excludeFiles = @($rules.excludeFileNames)
$installerExt = @($rules.installerExtensions | ForEach-Object { $_.ToLowerInvariant() })
$archiveExt = @($rules.downloadedArchiveExtensions | ForEach-Object { $_.ToLowerInvariant() })
$offlineMask = 0x1000 -bor 0x40000 -bor 0x400000   # OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS (OneDrive online-only)
$maxBytes = [long]$MaxFileMB * 1MB
$script:skipRoot = $null
if ($Path) { try { $script:skipRoot = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { } }

function Test-ZoneMarked([string]$File) {
    # The mark is an alternate data stream; [IO.File]::Exists cannot see it, Get-Item -Stream can (5.1 and 7).
    try { return [bool](Get-Item -LiteralPath $File -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue) } catch { return $false }
}

# Decides one file. Returns $null to keep it, or the reason to skip it.
function Get-FileVerdict($fi, [bool]$InDownloads) {
    if (([int]$fi.Attributes -band $offlineMask) -ne 0) { return 'online-only cloud file (OneDrive downloads it again)' }
    foreach ($pat in $excludeFiles) { if ($fi.Name -like $pat) { return 'log / temp / junk file' } }
    $ext = $fi.Extension.ToLowerInvariant()
    if ($installerExt -contains $ext -and ($InDownloads -or (Test-ZoneMarked $fi.FullName))) { return 'installer / disk image (download it again)' }
    if ($InDownloads -and $archiveExt -contains $ext -and (Test-ZoneMarked $fi.FullName)) { return 'downloaded archive (came from the internet)' }
    if ($maxBytes -gt 0 -and $fi.Length -gt $maxBytes) { return "larger than $MaxFileMB MB" }
    return $null
}

# Walks a directory tree, pruning excluded directories. Adds kept files to $list.
function Add-Tree([string]$Dir, [string]$Token, [string]$RootDir, [string]$Kind, [bool]$InDownloads, $list) {
    $stack = New-Object System.Collections.Stack
    $stack.Push($Dir)
    while ($stack.Count -gt 0) {
        $cur = [string]$stack.Pop()
        $di = [IO.DirectoryInfo](Get-LongPath $cur)
        try { $subs = @($di.EnumerateDirectories()) } catch { Add-Excluded 'unreadable folder' $cur 0; continue }
        foreach ($d in $subs) {
            $full = $d.FullName
            if ($full.StartsWith('\\?\')) { $full = $full.Substring(4) }
            if ($script:skipRoot -and $full.TrimEnd('\') -eq $script:skipRoot) { continue }
            if (([int]$d.Attributes -band 0x400) -ne 0) { Add-Excluded 'link / junction (not followed)' $full 0; continue }
            if ($excludeDirs -contains $d.Name.ToLowerInvariant()) { Add-Excluded 'cache / temp / build folder' $full (Get-DirBytes $full); continue }
            $stack.Push($full)
        }
        try { $files = @($di.EnumerateFiles()) } catch { Add-Excluded 'unreadable folder' $cur 0; continue }
        foreach ($fi in $files) {
            $full = $fi.FullName
            if ($full.StartsWith('\\?\')) { $full = $full.Substring(4) }
            $why = Get-FileVerdict $fi $InDownloads
            if ($why) { Add-Excluded $why $full $fi.Length; continue }
            [void]$list.Add([pscustomobject]@{
                Token = $Token; Rel = $full.Substring($RootDir.TrimEnd('\').Length + 1); Src = $full
                Size = $fi.Length; Mtime = $fi.LastWriteTimeUtc.ToString('o'); Kind = $Kind })
        }
    }
}

# Adds one file by its full path (used for app settings that are single files).
function Add-OneFile([string]$Full, [string]$Token, [string]$RootDir, [string]$Kind, $list) {
    $fi = [IO.FileInfo](Get-LongPath $Full)
    $why = Get-FileVerdict $fi $false
    if ($why) { Add-Excluded $why $Full $fi.Length; return }
    [void]$list.Add([pscustomobject]@{
        Token = $Token; Rel = $Full.Substring($RootDir.TrimEnd('\').Length + 1); Src = $Full
        Size = $fi.Length; Mtime = $fi.LastWriteTimeUtc.ToString('o'); Kind = $Kind })
}

# Expands a relative path whose segments may contain * or ? into existing files and folders.
function Expand-RelPattern([string]$Base, [string[]]$Segments) {
    if ($Segments.Count -eq 0) { return @($Base) }
    $head = $Segments[0]; $rest = @($Segments | Select-Object -Skip 1)
    $found = @()
    if ($head -match '[\*\?]') {
        try { $hits = @([IO.Directory]::GetFileSystemEntries($Base, $head)) } catch { $hits = @() }
    } else {
        $p = Join-Path $Base $head
        $hits = @($(if (Test-Path -LiteralPath $p) { $p }))
    }
    foreach ($h in $hits) { $found += Expand-RelPattern $h $rest }
    return $found
}

# --- Build the list of what to keep ------------------------------------------------------------------------------------
$items = New-Object System.Collections.ArrayList
$sources = New-Object System.Collections.ArrayList   # name, path, kept count/bytes filled in later
$extraRoots = @{}

function Build-List {
    if ($Include -contains 'Files') {
        foreach ($k in $rules.knownFolders) {
            $dir = Get-KnownFolderPath $k
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
            Add-Tree $dir "Known\$k" $dir "Files:$k" ($k -eq 'Downloads') $items
        }
        $n = 0
        foreach ($x in $ExtraPath) {
            if (-not (Test-Path -LiteralPath $x -PathType Container)) { Write-Warning "ExtraPath not found, skipped: $x"; continue }
            $full = [IO.Path]::GetFullPath($x).TrimEnd('\')
            $n++; $token = "Extra\$n"
            $extraRoots[$token] = $full
            Add-Tree $full $token $full "Files:Extra $n" $false $items
        }
    }
    if ($Include -contains 'Apps') {
        foreach ($app in $rules.apps) {
            if ($app.secret -and -not $IncludeSecrets) { Add-Excluded 'secret (use -IncludeSecrets)' $app.name 0; continue }
            $token = $app.base
            $root = Get-RootPath $token
            foreach ($rel in $app.paths) {
                foreach ($hit in (Expand-RelPattern $root @($rel -split '\\'))) {
                    if (Test-Path -LiteralPath $hit -PathType Container) { Add-Tree $hit $token $root "App:$($app.name)" $false $items }
                    elseif (Test-Path -LiteralPath $hit -PathType Leaf) { Add-OneFile $hit $token $root "App:$($app.name)" $items }
                }
            }
        }
    }
}

function Write-Summary {
    $byKind = $items | Group-Object Kind
    Write-Host ''
    Write-Host 'WILL BE SAVED' -ForegroundColor Cyan
    foreach ($g in ($byKind | Sort-Object Name)) {
        $sum = ($g.Group | Measure-Object Size -Sum).Sum
        Write-Host ('  {0,-34} {1,8:N0} files  {2,10}' -f $g.Name, $g.Count, (Format-Size $sum))
    }
    $total = ($items | Measure-Object Size -Sum).Sum
    Write-Host ('  {0,-34} {1,8:N0} files  {2,10}' -f 'TOTAL', $items.Count, (Format-Size $total)) -ForegroundColor Green
    Write-Host ''
    Write-Host 'LEFT OUT (can be downloaded or re-created)' -ForegroundColor Cyan
    if ($script:excluded.Count -eq 0) { Write-Host '  nothing' }
    foreach ($r in ($script:excluded.Keys | Sort-Object)) {
        $e = $script:excluded[$r]
        Write-Host ('  {0,-52} {1,8:N0} items  {2,10}' -f $r, $e.Count, (Format-Size $e.Bytes))
        foreach ($s in ($e.Samples | Select-Object -First 3)) { Write-Host "      e.g. $s" -ForegroundColor DarkGray }
    }
    $big = $items | Sort-Object Size -Descending | Select-Object -First 5
    if ($big) {
        Write-Host ''
        Write-Host 'LARGEST KEPT FILES (check these are worth keeping; -MaxFileMB drops big ones)' -ForegroundColor Cyan
        foreach ($b in $big) { Write-Host ('  {0,10}  {1}' -f (Format-Size $b.Size), $b.Src) }
    }
}

# --- Copy helpers ------------------------------------------------------------------------------------------------------
# Opens the source with FileShare.ReadWrite so a file another program has open can still be read.
function Copy-FileShared([string]$Src, [string]$Dst) {
    $dir = Split-Path -Parent $Dst
    if (-not [IO.Directory]::Exists((Get-LongPath $dir))) { [void][IO.Directory]::CreateDirectory((Get-LongPath $dir)) }
    $in = New-Object IO.FileStream((Get-LongPath $Src), [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        $out = New-Object IO.FileStream((Get-LongPath $Dst), [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $in.CopyTo($out) } finally { $out.Close() }
    } finally { $in.Close() }
}

function Get-DataPath([string]$Token, [string]$Rel) { Join-Path (Join-Path (Join-Path $Path 'data') $Token) $Rel }

# --- Plan / Export -----------------------------------------------------------------------------------------------------
if ($Action -in 'Plan', 'Export') {
    if ($Action -eq 'Export') {
        if (-not $Path) { throw '-Path is required for Export' }
        if (Test-Path -LiteralPath (Join-Path $Path 'manifest.json')) { throw "$Path already holds a profile; choose an empty folder" }
    }
    Write-Host 'Scanning...' -ForegroundColor DarkGray
    Build-List
    Write-Summary

    if ($PlanFile) {
        [ordered]@{ created = (Get-Date -Format 's'); kept = @($items | Select-Object Kind, Src, Size)
            excluded = @($script:excluded.Keys | ForEach-Object { [ordered]@{ reason = $_; count = $script:excluded[$_].Count; bytes = $script:excluded[$_].Bytes; samples = $script:excluded[$_].Samples } }) } |
            ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $PlanFile -Encoding UTF8
        Write-Host "Plan written to $PlanFile"
    }
    if ($Action -eq 'Plan') { Write-Host "`nPlan only: nothing was copied." ; exit 0 }

    New-Item -ItemType Directory -Force -Path $Path | Out-Null
    $failed = New-Object System.Collections.ArrayList
    $done = 0; $i = 0
    foreach ($it in $items) {
        $i++
        if ($i % 500 -eq 0) { Write-Host ("  copied {0} / {1}" -f $i, $items.Count) -ForegroundColor DarkGray }
        try { Copy-FileShared $it.Src (Get-DataPath $it.Token $it.Rel); $done++ }
        catch { [void]$failed.Add([ordered]@{ file = $it.Src; error = ($_.Exception.Message -split "`n")[0].Trim() }) }
    }

    $extras = @()
    if ($Include -contains 'Apps') {
        $regDir = Join-Path $Path 'registry'
        foreach ($r in $rules.registry) {
            $file = Join-Path $regDir ($r.name + '.reg')
            New-Item -ItemType Directory -Force -Path $regDir | Out-Null
            if ((Invoke-Native 'reg.exe' @('export', $r.key, $file, '/y')) -eq 0) { $extras += "registry:$($r.name)" }
        }
        $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($winget) {
            [void](Invoke-Native $winget.Source @('export', '-o', (Join-Path $Path 'winget-apps.json'), '--accept-source-agreements'))
            if (Test-Path -LiteralPath (Join-Path $Path 'winget-apps.json')) { $extras += 'winget-apps.json' }
        }
        if ($IncludeSecrets) {
            $wifi = Join-Path $Path 'wifi'
            New-Item -ItemType Directory -Force -Path $wifi | Out-Null
            [void](Invoke-Native 'netsh.exe' @('wlan', 'export', 'profile', 'key=clear', "folder=$wifi"))
            $nw = @(Get-ChildItem -LiteralPath $wifi -Filter *.xml -ErrorAction SilentlyContinue).Count
            if ($nw -gt 0) { $extras += "wifi:$nw profiles" } else { Remove-Item -LiteralPath $wifi -Force -ErrorAction SilentlyContinue }
        }
    }

    $manifest = [ordered]@{
        version = 1; created = (Get-Date -Format 's'); computer = $env:COMPUTERNAME; user = $env:USERNAME
        secrets = [bool]$IncludeSecrets; extraRoots = $extraRoots; extras = $extras
        files = @($items | ForEach-Object { [ordered]@{ token = $_.Token; rel = $_.Rel; size = $_.Size; mtime = $_.Mtime; kind = $_.Kind } })
        copyFailures = @($failed)
        excluded = @($script:excluded.Keys | ForEach-Object { [ordered]@{ reason = $_; count = $script:excluded[$_].Count; bytes = $script:excluded[$_].Bytes; samples = $script:excluded[$_].Samples } })
    }
    $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Path 'manifest.json') -Encoding UTF8
    Write-Host ''
    Write-Host ("Export finished: {0} files copied, {1} failed. Extras: {2}" -f $done, $failed.Count, $(if ($extras) { $extras -join ', ' } else { 'none' })) -ForegroundColor Green
    if ($failed.Count -gt 0) { Write-Warning 'Some files could not be read (see copyFailures in manifest.json).'; exit 2 }
    exit 0
}

# --- Import ------------------------------------------------------------------------------------------------------------
if ($Action -eq 'Import') {
    if (-not $Path) { throw '-Path is required for Import' }
    $mf = Join-Path $Path 'manifest.json'
    if (-not (Test-Path -LiteralPath $mf)) { throw "No manifest.json in $Path" }
    $m = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json
    $counts = [ordered]@{ restored = 0; same = 0; keptNewer = 0; missingInBackup = 0; failed = 0 }
    $i = 0
    foreach ($f in $m.files) {
        $i++
        if ($i % 500 -eq 0) { Write-Host ("  {0} / {1}" -f $i, $m.files.Count) -ForegroundColor DarkGray }
        $root = Get-RootPath $f.token
        if (-not $root -and $f.token -like 'Extra\*') { $root = $m.extraRoots.($f.token) }
        if (-not $root) { $counts.failed++; Write-Warning "No location for token $($f.token)"; continue }
        $src = Get-DataPath $f.token $f.rel
        $dst = Join-Path $root $f.rel
        if (-not [IO.File]::Exists((Get-LongPath $src))) { $counts.missingInBackup++; continue }
        $want = ([datetime]::Parse($f.mtime, $null, [Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime()
        if ([IO.File]::Exists((Get-LongPath $dst))) {
            $have = [IO.FileInfo](Get-LongPath $dst)
            if ($have.Length -eq [long]$f.size -and [math]::Abs(($have.LastWriteTimeUtc - $want).TotalSeconds) -le 2) { $counts.same++; continue }
            if ($have.LastWriteTimeUtc -gt $want -and -not $Overwrite) { $counts.keptNewer++; continue }
        }
        if ($DryRun) { Write-Host "  would restore $dst"; $counts.restored++; continue }
        try {
            Copy-FileShared $src $dst
            if ((Get-Item -LiteralPath (Get-LongPath $dst)).Length -ne [long]$f.size) { throw 'size differs after copy' }
            [IO.File]::SetLastWriteTimeUtc((Get-LongPath $dst), $want)
            $counts.restored++
        } catch { $counts.failed++; Write-Warning "Failed: $dst ($(($_.Exception.Message -split "`n")[0].Trim()))" }
    }
    $regDir = Join-Path $Path 'registry'
    if (Test-Path -LiteralPath $regDir) {
        foreach ($r in Get-ChildItem -LiteralPath $regDir -Filter *.reg) {
            if ($DryRun) { Write-Host "  would import registry $($r.Name)"; continue }
            if ((Invoke-Native 'reg.exe' @('import', $r.FullName)) -ne 0) { Write-Warning "reg import failed for $($r.Name)" }
        }
    }
    $wifiDir = Join-Path $Path 'wifi'
    if (Test-Path -LiteralPath $wifiDir) {
        foreach ($w in Get-ChildItem -LiteralPath $wifiDir -Filter *.xml) {
            if ($DryRun) { Write-Host "  would add Wi-Fi profile $($w.Name)"; continue }
            [void](Invoke-Native 'netsh.exe' @('wlan', 'add', 'profile', "filename=$($w.FullName)", 'user=current'))
        }
    }
    Write-Host ''
    Write-Host ("Import{0}: restored {1}, already the same {2}, kept newer local copy {3}, missing in backup {4}, failed {5}" -f $(if ($DryRun) { ' (dry run)' } else { '' }), $counts.restored, $counts.same, $counts.keptNewer, $counts.missingInBackup, $counts.failed) -ForegroundColor Green
    if (Test-Path -LiteralPath (Join-Path $Path 'winget-apps.json')) {
        Write-Host "Apps: the list of installed programs is in $(Join-Path $Path 'winget-apps.json'). Reinstall them with: winget import -i `"$(Join-Path $Path 'winget-apps.json')`" --accept-package-agreements" -ForegroundColor Yellow
    }
    if ($counts.failed -gt 0) { exit 2 }
    exit 0
}
