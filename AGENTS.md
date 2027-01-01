# AGENTS.md — notes for future agents working on this repo

Working notes from verifying real `apply` runs in a VM. Keep this current; it is the fast path
to not re-deriving things.

## How to verify a run in the VM

- Hyper-V VM `windowstest-2612-hv`, shared with the playbook repo (`F:\Dev\playbook\docs\vmtest.md`, "Base VM", has its spec and
  build recipe). User `admin`, password `1`. Start from the checkpoint `clean-defender-off-UAC-off`; run one project at a time.
- Drive it only through PowerShell Direct: `Invoke-Command -VMName`, and `Copy-Item -ToSession` for files (compare the SHA256 in the
  guest). No keyboard injection. Copy scripts in and run them with `powershell.exe -NoProfile -ExecutionPolicy Bypass -File`.
- Use `tests\vm\Invoke-VmTest.ps1` (phases Apply, Update, Revert), not ad-hoc scripts. `-Phase Update` or `-Phase Revert` alone starts from the
  checkpoint `remora-applied` that the last passing Apply saved, so it does not repeat the apply. The current working tree is copied in every time.
- **The Update phase needs an older Windows.** A VM from the newest ISO has no cumulative update pending. Build one from an older ISO (recipe in
  the playbook's `docs/vmtest.md`), disconnect its network until the clean checkpoint is taken, or Windows installs the update first. Turning
  Tamper Protection off in it is a manual step. Update titles end in the new build, `(26300.10251)`; the words "Cumulative Update" are gone.
- Pass `-Yes` to `apply` and `revert`: there is no stdin to answer the prompt.
- Logs: `C:\ProgramData\Remora\logs\*.log`; run records: `C:\ProgramData\Remora\runs\*.json`.
  Read the final `Run NNN: X applied/verified, Y failed` line.
- The runs from 2026-10 described below used an older VirtualBox VM, which no longer exists.

## What the `playbook` profile runs taught us (2026-12-30, build 26300.10251)

- **Cabs go before registry writes.** A cab removes the registry keys of its components at the restart, but only the keys that
  existed when it was added. Keys written afterwards survive. So Defender disable is Phase 4, the cabs Phase 5, the rest later.
- **UCPD blocks two values until the first restart:** `TaskbarDa` and `Feeds\ShellFeedsTaskbarViewMode`. The writes are denied even to
  TrustedInstaller; after the restart they succeed. `apply -DriftOnly` after the restart sets them.
- **Windows resets some values at every start:** `Memory Management\FeatureSettings` (recreated as 0, so the catalog no longer deletes
  it), `GameDVR_Enabled` (back to 1, on a playbook machine too) and three Autologger `Start` values.
- **The parity reference is `tests/parity/endstate-expected.json`** (924 entries, a copy from the playbook). After changing the catalog
  or the reference, run `tools\New-ParityCatalog.ps1`; it exits 1 when a hand-written tweak contradicts the reference.
- **When the two disagree, the playbook's value wins** (maintainer decision 2026-10-19, `F:\Dev\playbook\docs\windebloat-conflicts.md`), unless something else is
  better for a clean, fast, private and easy to use Windows (2027-01-01). Explain such a case in `tests/parity/not-ported.psd1`.
- **powercfg hides some settings:** check them with `/qh`, not `/query`.

## What the full revert taught us (2026-12-30)

- **Release the user hives before every DISM change** (`Dismount-UserHives`; `Invoke-Dism` and the Capability and Feature actions do it). The servicing
  stack loads the Default user's hive itself. In the first full revert that hive was mounted, the SystemPackages removal failed with 0x80070020, and
  every later component change failed with 0x8000FFFF, even after the restart. With the hives released (and the cabs last, see below) the full revert works.
- **Revert does the cabs last.** Undoing the Defender cab creates policy keys that must exist at the restart; a registry undo after it can delete them.
- **A service can be missing during a revert** (DiagTrack, WerSvc) because its component only returns at the restart. That is not an error.
- **The Internet Explorer capability cannot be installed again** on build 26300 (0x8000FFFF from Windows Update), on an untouched Windows too. Other
  capabilities take 3 to 4 minutes each, also without Remora.
- **After a revert Windows sets `VerifiedAndReputablePolicyState` and `GameDVR_FSEBehaviorMode` itself** at the restart. The snapshot is right.
- **The guest's clock jumps by the time zone offset** when `RealTimeIsUniversal` changes. Recognise a restart by the uptime, not by the boot time.
- **WebView2:** its installer refuses to go back to an older version (0x8004090D), and its uninstaller exits 93 once Edge is removed.

## What the update test taught us (2026-12-31, 26300.9457 -> 26300.10251)

- **What must wait for the restart differs per build.** On 26300.9457 UCPD also blocks the policies `AllowNewsAndInterests` and `EnableFeeds`. So the
  test does not look at which tweaks `apply` could not verify, only that nothing is left in `Retry` after the finishing task.
- **`Microsoft.MicrosoftEdgeDevToolsClient` cannot be removed on 26300.9457** (0x80070032, part of Windows). An install from the December ISO (26300.10251) no longer has it. It is Optional.
- **An Optional action that never succeeds is not work** (`$script:LastWork`); otherwise the finishing task would run its full 20 times.
- **`status` exits 0 for a tweak that was never applied** ("not applied", not "drifted"). Look at `Retry` in `state.json` too.
- **`GameDVR_Enabled` is 1 again after every restart**, on an untouched Windows too. It is Optional.
- **From the playbook, not tested here:** with the cabs on and a cumulative update installed, a component cleanup (`DISM /StartComponentCleanup`, Disk
  Cleanup "Windows Update Cleanup") makes `DISM /ScanHealth` report a repairable store (`F:\Dev\playbook\docs\references-learnings.md`). `RestoreHealth` made it worse there.
  Never clean up by hand, and do not add a cleanup to Remora. The VM test runs `/ScanHealth` after every apply and update.

## What the measurements taught us (2027-01-01, [docs/measurements.md](docs/measurements.md))

- **The 924 points miss what the playbook does with commands** (`!run`, `!powerShell`). Compare those by hand.
- **Some tasks refuse administrators** (`WindowsAI`, `UsageAndQualityInsights`). Under TrustedInstaller impersonation only the COM interface works: the cmdlets cannot reach
  CIM, and `schtasks.exe` runs with the process token. Its error output also stops a script with `$ErrorActionPreference = 'Stop'`.
- **SoftLanding tasks are in `\SoftLanding\<SID>`** on build 26300, no longer under `\Microsoft\Windows`.
- **Hyper-V's Default Switch answers DNS with the host's hosts file.** Set a public DNS server in the guest before measuring traffic.
- **A checkpoint's `.avhdx` cannot be the parent of a new disk.** Use `Export-VMSnapshot` to get a copy of the VM; the base `.vhdx` can have a differencing disk.

## What `updates run` and the background test taught us (2027-01-01)

- **While updates are paused, the Windows Update API finds nothing at all.** `updates run` has to lift the pause before it searches.
- **A search alone changes `RegisterWithAU`** (`upd.register-au-off`), so `updates run` repairs `upd.*` after a dry run or an empty search too.
- **The API refuses to install in a PowerShell Direct session.** Use `Invoke-Remora` (a scheduled task in the desktop session).
- **What an app may do in the background can be asked:** `Invoke-CommandInDesktopPackage` with `BackgroundExecutionManager.GetAccessStatus()`. It is better
  evidence than names in DLLs: `GlobalUserDisabled` works, although the Settings DLLs do not mention it.
- **With `GlobalUserDisabled=1` the per-app switch in Settings is ignored.** Only the policy list `LetAppsRunInBackground_ForceAllowTheseApps` lets an app through.
- **The restart path was tested with a fake update** (search and install replaced; the pause, restart and finishing task were real). With a real cumulative
  update it is untested, because no VM with one pending was left. The next monthly update makes the December VM suitable for `-Phase Update`.
- **Paint 11.2601.440.0 does not know `DisableGenerativeErase` and `DisableRemoveBackground`** (not in its files, nor in System32), so they are not in the catalog.
- **`Invoke-GuestTask` deletes `C:\remora-test\<tag>.*` first.** Do not give a script the same name as the tag.

## What the second round of leftovers taught us (2027-01-02, 26300.10251)

- **`revert` picks the oldest snapshot per action** (`Get-EntryKey`: tweak, type, path, name), not per tweak. It used to skip actions that a newer catalog
  added to a tweak that was already applied.
- **`EnableMulticast=0` only counts after a restart.** Test name lookup with `[Net.Dns]::GetHostAddresses`: `Resolve-DnsName` does not use mDNS here.
- **`MSRDC-Infrastructure` is Remote Differential Compression,** not Remote Desktop.
- **Left on, with a reason:** `Flighting\OneSettings\RefreshCache` and `Diagnosis\UnexpectedCodepath` (Microsoft's remote settings; they may also deliver the
  rollback of a broken update, which we could not confirm), everything in `UpdateOrchestrator` (`updates run` has not been tested with a cumulative update yet),
  `InstallService` (Store app updates), `Setup\PITRTask` (restore points), `WlanSvc\CDSSync` (the VM has no Wi-Fi to test with), Internet Printing (may break
  network printers), KB890830 (the only malware scan left).
- **Off by default but optional** (user decision 2027-01-02): `svc.xbox-services` and `svc.cdp-connected-devices`; `apply -Skip <ids>` keeps them. The Xbox sign-in apps
  stay installed, so that undoing the tweak is enough.
- **Night Light does not need `CDPSvc`** on this build, although AtlasOS keeps it for that. A page in Settings can be tested without keyboard input: UI Automation in the
  desktop session (`Invoke-GuestTask`), then read `CloudStore\...bluelightreductionstate`.

## Scheduled tasks and the staged copy

- Tasks with admin rights run `C:\Program Files\Remora\remora.ps1`, never the working copy, because a normal user can change that one. `Copy-Remora`
  updates it at the end of every `apply`.
- `Sweep = $true` in the catalog marks tweaks for things that Windows brings back. Only these run in later `finish` runs and in `weekly -Sweep`.
- A file lock (`C:\ProgramData\Remora\lock`) makes a second run wait up to 15 minutes, so a task and a manual `apply` do not mix.

## Defender is still running after `apply -Profile all` — this is EXPECTED, not a bug

Verified 2026-10-19 against the `after-debloat` snapshot (run `20261018-150141`). Defender fully
alive: `MsMpEng`, `MpDefenderCoreService`, `NisSrv`, `SecurityHealthService`, `smartscreen` running;
`WinDefend`/`MDCoreSvc` `Start=2`; `TamperProtection=1`, `IsTamperProtected=True`.

Two independent reasons, both by design:

1. **`sec.defender-disable` never ran.** The log shows
   `[ERROR] sec.defender-disable: requirement not met: Tamper Protection is ON.`
   The tweak has `Requires = @('admin','tamper-off')` ([catalog/heavy.psd1](catalog/heavy.psd1)); the
   `tamper-off` gate in [engine/Commands.ps1:14](engine/Commands.ps1#L14) blocks it whenever
   `Features\TamperProtection` is 1 or 5. **Tamper Protection cannot be disabled by script** — Microsoft
   gates it behind the Windows Security UI. The reference tool (revision-tool `disableDefenderCLI`) also
   refuses and just opens the UI and waits for the user. So the gate is correct.

   To actually run it: in the VM, Windows Security → Virus & threat protection → Manage settings →
   turn **Tamper Protection** off, then `.\remora.ps1 apply -Only sec.defender-disable`. Take a fresh
   snapshot with tamper already off before testing, since the UI step is manual.

   **Interactive helper (added 2026-10-19):** `Wait-TamperProtectionOff` in
   [engine/Commands.ps1](engine/Commands.ps1). When `sec.defender-disable` is pending and the
   `tamper-off` gate is unmet, an *interactive* apply now auto-opens
   `windowsdefender://threatsettings` (verified to launch `SecHealthUI` on build 26300) and loops on
   `Read-Host` until the user has switched Tamper Protection off (or types `SKIP`). It re-checks
   `Test-Requirement 'tamper-off'` each Enter, so it only proceeds once the value actually reads off.
   It is gated on `-not $Yes` **and** `[Environment]::UserInteractive`: under `-Yes` (automation /
   scheduled SYSTEM task) it falls through to the old "requirement not met → skip" behaviour. Note
   `UserInteractive` is `True` under VirtualBox `guestcontrol`, so to test from the host without
   hanging on the prompt you MUST pass `-Yes` (there is no stdin to answer `Read-Host`). The `-Yes`
   gate path was verified in the VM: logs the ERROR and returns `0 applied / 1 failed` with no hang.

2. **Even when it runs, processes persist until reboot — and `MsMpEng` may persist regardless.**
   [engine/scripts/DefenderDisable.ps1](engine/scripts/DefenderDisable.ps1) reproduces only the
   *reproducible* half of revision-tool's `disableDefender`: policy keys
   (`DisableAntiSpyware/DisableAntiVirus/DisableRealtimeMonitoring`), the TrustedInstaller core-key
   writes, the Jan-2026 double-`gpupdate` re-sync, and `MDCoreSvc\Start=4`. revision-tool additionally
   calls `DefenderRemovalService.installPackage()` — a **signed Revision CBS package** that physically
   removes components and sets `WinDefend\Start=4`. The project deliberately does **not** ship that
   package (see PLAN.md §7 and the script header), so the clean-machine result is a *policy-disabled*
   Defender that takes effect after reboot, not a removed one. Do not "fix" this by force-writing
   `WinDefend\Start=4` while Tamper Protection is on — the write is reverted by Defender.

   Note: `DefenderDisable.ps1` sets only `MDCoreSvc\Start=4`, not `WinDefend\Start=4`. That mirrors
   revision-tool's non-package path. If a future goal is "maximally stop the AV service without the CBS
   package," the reproducible lever is `WinDefend\Start=4` via TrustedInstaller — but only attempt it
   with Tamper Protection off, and expect it to need a reboot and possibly still be reverted. Discuss
   before adding; it is risky and was intentionally left out.

## Removing Defender *components* (zero processes)

**Superseded 2026-12-30.** The 2026-10-19 findings below concluded that the ReviOS cabs cannot be installed from a script. That
is wrong. They install with `dism /Online /Add-Package /IgnoreCheck` once the *empty* key
`HKLM\SOFTWARE\Microsoft\SystemCertificates\ROOT\Certificates\8A334AA8052DD244A647306A76B8178FA215F344` exists; nothing has to
be imported or signed. The `Cbs` action ([engine/Actions/Cbs.ps1](engine/Actions/Cbs.ps1)) does this, see the
`component-removal` profile. The findings are kept for history. One more is out of date: `MDCoreSvc\Start=4` can be
written as TrustedInstaller with Tamper Protection off, but Windows may refuse it for a moment after `gpupdate`, so
`DefenderDisable.ps1` retries.

Goal some users want: **no Defender processes at all** (`MsMpEng`/`MpDefenderCoreService` gone), not just AV disabled. Findings from a full investigation (2026-10-19):

- **Registry/policy disable (our `sec.defender-disable`) can never reach zero processes.** It makes Defender *inert* (`Get-MpComputerStatus` → `AntivirusEnabled:False`, `AMRunningMode:Not running`) but `MsMpEng` (service `WinDefend`) and `MpDefenderCoreService` (`MDCoreSvc`) still launch. After a reboot the platform **self-heals** `WinDefend`/`MDCoreSvc` `Start` back to `2` (observed: a platform update bumped `SecurityHealthHost` to `10.0.29628` and re-armed them). Our script also only ever set `MDCoreSvc\Start=4`, never `WinDefend`.
- **You cannot force the Start values, even as TrustedInstaller.** Setting `Start=4` on `WinDefend`, `MDCoreSvc`, `WdFilter`, `WdBoot`, `WdNisDrv/Svc` fails with *"Attempted to perform an unauthorized operation"* — these run as PPL (protected anti-malware) and self-protect their own service keys against everything, **independent of Tamper Protection**. Only non-core `Sense`/`webthreatdefsvc`/`wscsvc` were writable. So the "force Start=4 + deny-ACL" idea is a dead end for the core processes.
- **The only thing that removes the processes is removing the components — a signed CBS package** (what ReviOS/AME do). CBS = Component-Based Servicing; the packages register a max-version supersede of each Defender component (see the `references\packages` decode in [docs/inventory/playbook.md](docs/inventory/playbook.md)).
- **Why it can't be installed live from a plain script:** `Add-WindowsPackage`/DISM require the package's signing cert to chain to a root on **Code Integrity's internal allowlist** (e.g. thumbprint `8A334AA8052DD244A647306A76B8178FA215F344`, which CI trusts internally; not present in the local Root store). Trusting a self-signed cert in `LocalMachine\Root` is **not** enough → DISM returns `0x800b0110 CERT_E_WRONG_USAGE`.
- **AME's bypass** ([trusted-uninstaller-cli `Defender.cs`](../../references/trusted-uninstaller-cli/TrustedUninstaller.Shared/Defender.cs)): disable UCPD, `Import-Certificate` the cab's signer to `Root`, then `Copy-Item` its registry blob into the allowlisted slot `HKLM\...\SystemCertificates\ROOT\Certificates\8A334AA8...`, `DISM /Online /Add-Package /IgnoreCheck`, then delete the cert+slot. Fallback on failure: reboot to Safe Boot and apply there.
- **AME's trick does NOT transfer to the downloaded ReviOS cab.** The ReviOS `Defender-Removal` cab is **self-signed** (issuer==subject, no AKI, thumbprint `183E66…`). CI builds its chain to *itself* (`183E66`, not allowlisted) and never consults the `8A334AA8` slot, so planting a cert there is useless → `CERT_E_WRONG_USAGE` regardless. AME's slot works only because AME's *own* cab's leaf chains (via AKI) to the `8A334AA8` root. Verified: both an in-session attempt and a user run failed identically.
- **Net / boundary:** a reproducible tool that refuses to ship-and-trust its own signing root **cannot** strip Defender components on stock Windows — this is Microsoft's CI component-signing allowlist working as designed, not a script gap. The only self-contained route would be to *become* AME: generate a root+leaf cert pair, plant the root at the allowlisted slot, and sign a self-built CBS cab (from the component list in `references\packages`). That reintroduces exactly the third-party-trust/signed-payload posture PLAN.md §7 rules out, so it stays out of the shipped profiles. For a VM, the supported path is AME Wizard / the ReviOS playbook, or AME's own `Z-AME-NoDefender` cab.
- **Classifier note:** guest commands that mass-disable AV services, or that import a spoofed `CN=Microsoft Windows` root + plant the CI slot, are blocked by the auto-mode safety classifier (`[TLS/Auth Weaken]`). Expect to hand the user a script to run themselves for those steps.

## Other failures in that run (4 failed total) — all known / benign

- `edge.remove-edge` → **Pending**. Appx `Microsoft.MicrosoftEdgeDevToolsClient` returns
  `0x80070032 ... part of Windows and cannot be uninstalled on a per-user basis`. The Edge script and
  other components still apply; this one sub-package is a SystemApps component. Re-check after reboot.
- `edge.remove-onedrive` → **Pending**, "reboot required". Expected; verifies after reboot.
- `appx.secure-assessment-browser` → **Pending**, same `0x80070032` SystemApps error as above. The
  package is a protected Windows component; per-user removal is not possible. Dropped from the profiles
  on 2026-12-30 (unticked in TWEAKS.md).
- `start.widgets-off` → 2 registry writes **skipped** (`unauthorized operation`), even after the
  TrustedInstaller retry, because Windows protects those keys on this build. The tweak is still marked
  OK because the other writes land. Known Windows-side protection, not a tool bug.

## Takeaway for "did the run fully succeed?"

No — 196 applied/verified, **4 failed**. None of the four is a defect in the engine: one manual
prerequisite (Tamper Protection), two reboot-pending, and protected Windows components. The user's
observation (Defender still present) is fully explained by reason #1 above.
