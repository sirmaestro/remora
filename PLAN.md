# Implementation Plan — Windows 11 Debloat CLI

Personal-use, CLI-only, standalone debloat/optimize/tweak tool for **Windows 11 24H2 and later**, run on an existing install (no ISO building). Settings preferences come from the ReviOS playbook; engine design is our own.

Status (2026-10-17): **M0-M3 implemented, M4-M7 code written but untested outside unit tests.** See "Implementation status" at the end. The tweak pick-list is [TWEAKS.md](TWEAKS.md) (user ticks what to include); usage is in [README.md](README.md).

---

## Revision 2 (2026-12-30) — the AME-free pivot

The goal is now explicit: a standalone, lightweight reproduction of the **sirmaestro/playbook** end state with **no AME Wizard and no compiled wdtool** — a PowerShell tool plus bundled cabs. A VM spike (Hyper-V, Win11 26300.9974) settled the one assumption this plan got wrong (§7).

**Spike result** (clean image → playbook end state, no AME, no exe; scripts in the playbook session scratchpad under `vm/spike/`):
- **TrustedInstaller impersonation reaches everything.** Of 505 distinct target keys, it was denied 0 (admin-elevated was denied 7, SYSTEM 4). One TI pass covers the lot.
- **The CBS cabs install from plain PowerShell.** All 5 removal cabs (Defender, Telemetry, AI, OneDrive, SystemPackages) go in with one `dism /Add-Package /IgnoreCheck` once the empty key `HKLM\SOFTWARE\Microsoft\SystemCertificates\ROOT\Certificates\8A334AA8052DD244A647306A76B8178FA215F344` exists (exit 3010, 25 s). After a reboot: all `Installed`, **zero Defender processes** (MsMpEng / MpDefenderCoreService / NisSrv / SecurityHealthService), `WinDefend` gone. **This disproves §7** — the cabs are self-signed and `/IgnoreCheck` + that slot is all they need; no EKU chain, no AME.
- **The registry is trivially fast.** 918 values/keys/service-starts applied as TrustedInstaller in **0.89 s**, 0 failed, 0 slow.
- **End state vs the playbook's own 924-point check: 919/924.** The 5 remaining are pure file deletes (the OneDrive `ProgramData` dir + 4 `InboxApps` bundles), which the registry-only spike didn't do.

So the whole playbook reduces to: **impersonate TI → plant the slot + `dism` the cabs + reboot → ~900 registry writes (~1 s) → a few file/appx deletions.** Everything that needs is already in this repo *except the cab step*.

### What changes

1. **New `Cbs` action type** (`engine/Actions/Cbs.ps1`). *Apply:* ensure the `8A334AA8` slot, `dism /Add-Package /IgnoreCheck` the bundled cab, treat `3010` as success-pending-reboot. *Revert:* `/Remove-Package`; for Defender, restore the two policy keys the removal needs at next boot and the `wscsvc` repair — both learned and VM-verified in `wdtool-lite` (see `F:\Dev\playbook\wdtool-lite\README.md`, "Restoring Defender"). Bundle the 5 amd64 cabs from `F:\Dev\playbook\debloat-tool\src\additionals\packages\winsxs`, pinned by SHA-256.
2. **Parity target = the playbook's VM-proven end state, not the winutil-derived catalog.** Add a generator that ingests the playbook's `tools/vmtest/amelog.py expected` output (the 924-entry `endstate-expected.json`) and reconciles it against the hand catalog, so `apply` reaches ≥919/924 like the spike. Keep the catalog's pick / risk / revert metadata; let the expected-state file be the correctness oracle.
3. **File-delete coverage** for the 5 leftovers (OneDrive dir + InboxApps bundles) → aim for 924/924.
4. **Reuse the playbook's hard-won scripts** rather than re-derive them: `PROFILE.ps1` (settings/user-file save & restore across a reinstall — the "port settings over" goal), the weekly `winget upgrade --all` task, and the `POSTCLEAN.ps1` sweeps for apps Windows reinstalls (Teams, Copilot, StartExperiences, Edge Update). A one-shot registry pass does not cover these; the playbook already solved them.
5. **Verification = the playbook's own harness.** Point a vmtest-style runner at this tool instead of AME and diff against `endstate-expected.json`. **Done** = from the clean checkpoint, apply → reboot → ≥919/924 and 0 Defender processes reproduced, then revert restores.

6. **App installation is part of Remora** (decided 2026-12-30; a separate repo was considered and rejected, one project is easier to manage). Port the playbook's `INSTALL-APPS.ps1`, `Apps\*.json` and the weekly update into their own folder with their own command, so that debloating never depends on them.

### Non-goals (firmed)

No AME, no `wdtool.exe`, no Flutter/Dart/Inno Setup, no GUI, no ISO. Runtime = Windows PowerShell 5.1 (in-box) + bundled cabs. ARM64 and Windows 10 stay out of scope for v1.

### Milestones to the first VM run

| # | Milestone | Done when |
|---|---|---|
| R2-M1 | `Cbs` action + bundle/pin the 5 cabs + a `component-removal` profile | Unit test for the slot/compose logic; VM: cabs Installed after reboot, 0 Defender processes (spike already proved the mechanism) |
| R2-M2 | Expected-state generator + catalog reconciliation | VM apply reaches ≥919/924 against `endstate-expected.json` |
| R2-M3 | File/appx leftover deletes | VM apply reaches 924/924 |
| R2-M4 | Port the app installer, `PROFILE.ps1`, weekly-update, `POSTCLEAN` sweeps | An app group installs from Remora in the VM; revert re-enables Defender across a restart (policy-key + `wscsvc` repair), reappearing apps stay gone |
| R2-M5 | Harness integration + drift | apply-then-endstate-check runs in a harness; after a CU, `status` reports drift and `apply -DriftOnly` repairs it |

**R2-M1 status (2026-12-30): done, except the OneDrive leftovers below.** Verified on the clean `windowstest-2612-hv` (Win11 26300.10251):
- *Apply + restart:* all five cabs Installed, no Defender processes, `WinDefend` / `MDCoreSvc` / `DiagTrack` / `OneDriveSetup.exe` gone, the five
  AI feature overrides active from the policy key alone. A cab takes 4-12 s, the whole profile 173 s (about 2 min of it the OneDrive uninstaller).
- *Revert + two restarts:* all components back, Defender running with real-time protection, Security Center startable again.
- *Found by the revert test and fixed:* Security Center's `Start` value can only be written by SYSTEM or TrustedInstaller, so the repair is a
  self-deleting SYSTEM startup task (`Register-CbsRepair`), not RunOnce. `revert` did not load the Default user's or signed-out users' hives
  (`Resolve-SavedHivePath`).
- *Left for R2-M3:* `edge.remove-onedrive` leaves `%LocalAppData%\Microsoft\OneDrive` and `%ProgramData%\Microsoft OneDrive` behind and stays Pending,
  so `apply` exits 1.

**R2-M2 status (2026-12-30): done; the ≥919 mark is reached after the drift pass, not directly after the restart.** `apply -Profile playbook`
from the clean checkpoint of `windowstest-2612-hv`, compared with the playbook's 924-entry end state:

| | Remora | Playbook baseline (`h2612-base1`, same VM) |
|---|---|---|
| After apply, before the restart | 916 | not measured |
| After the restart | 914 | 911 |
| After `apply -DriftOnly` (79 s) | **921** | has no such step |
| Apply time | 356 s | 417 s |

- *Apply:* 223 tweaks applied, 1 not verified (OneDrive, whose leftovers go at the restart), so `apply` exits 1. No Defender, OneDrive, Edge or Widgets processes
  after the restart.
- *The 3 that remain:* the `EditionSubVersion` marker (deliberately not ported), the `Weekly Update` value (comes with R2-M4), and
  `GameDVR_Enabled`, which Windows sets back to 1 on a playbook machine too.
- *The 7 that the drift pass fixes:* four values that Windows blocks until the first restart (`TaskbarDa` and `ShellFeedsTaskbarViewMode`, for the user and
  `.DEFAULT`) and three Autologger values that it removes at the start. R2-M4 could run the drift pass once by itself after the restart.
- *Revert:* tested for the generated `parity.*` tweaks (exit 0, sampled values back). Deleted `InboxApps` files are not restored. Reverting the whole
  `playbook` profile is not tested.
- *R2-M3 is mostly covered by this:* the `InboxApps` files and the OneDrive folders are gone after the restart.

**R2-M3 status (2026-12-30): done.** 922/924 after the restart. The two that remain are not ported on purpose (`tests/parity/not-ported.psd1`):
the `EditionSubVersion` marker and the playbook's `Weekly Update` value, whose job `weekly` does itself.

**R2-M4 status (2026-12-30): done.** Verified on `windowstest-2612-hv` from the clean checkpoint:
- *Apply:* 224 tweaks applied, 1 waiting for the restart (OneDrive), 423 s. The task `Remora-Finish` ran by itself after the restart: 922/924, no drift
  (R2-M2 needed a manual `apply -DriftOnly` for 921).
- *Apps:* `apps -Group base` installed its 4 apps and set 36 of 36 default file types in 108 s. The other groups are not installed in the VM; a dry run
  found all winget ids of `base` and `internet`.
- *Weekly:* the scheduled task updated apps, removed a planted Copilot folder and switched Edge's updater off again. WebView2 was updated from an
  older version (159.0.4402.70 to .72) with that updater off.
- *Backup:* export and import put planted files back and left out `node_modules`.
- *Reappearing apps:* the finishing task removed a planted Copilot folder and removed itself after 3 clean runs.
- *Revert of the whole profile + two restarts:* all five cabs gone, Defender running with real-time protection, Security Center running, component store
  healthy. 835 s, about 12 minutes of it capability downloads. Compared with a Windows that Remora never touched, of the 924 entries only the four
  `InboxApps` files, `VerifiedAndReputablePolicyState` and `GameDVR_FSEBehaviorMode` (Windows sets both at the restart) and `CEIPEnabled` differ, plus some
  empty keys. Exit code 1, because Windows Update does not deliver the Internet Explorer capability; it fails the same way without Remora.
- *Found by the revert test and fixed:* a mounted Default user hive made a cab removal fail, and that blocked all component changes; see AGENTS.md.
- *Not tested:* a real PC, app groups other than `base`, and an app that Windows itself brings back (only planted leftovers).

**R2-M5 status (2026-12-31): done.** `tests\vm\Invoke-VmTest.ps1` runs the phases Apply, Update and Revert in a Hyper-V VM; exit code 0 = all checks passed.
- *Apply:* passes on 26300.9457 (October ISO) and 26300.10251 (December ISO), 922/924 on both, nothing left to retry after the restart.
- *Update:* Remora on 26300.9457, then KB5143579 to 26300.10251. Windows undid one setting for good (`RegisterWithAU`); the update pause had been lifted for
  the test. `status` listed both, `apply -DriftOnly` (31 s) repaired both, and they were still right after another restart. The removed components and
  apps stayed away, and all five cabs were still installed.
- *Not held:* Windows sets `GameDVR_Enabled` to 1 at every restart, also without Remora. After a restart without a drift pass the count is therefore
  921/924. It is Optional now.
- *Revert:* 5 of 5 checks passed; run before the last catalog change (two actions became Optional).
- *Not tested:* a feature update, the .NET update, a component cleanup after the cumulative update (see AGENTS.md), and a real PC.

**After R2 (2027-01-01):** the goal is now a clean Windows that is fast, private and easy to use. Parity with the playbook is no longer required where something
else is better. First step: the leftover scheduled tasks (`task.soft-landing` and others), measured in [docs/measurements.md](docs/measurements.md). Apply 10 of 10
and Revert 5 of 5 checks passed.

**Second round of leftovers (2027-01-02):** 11 more tweaks and one extended (`svc.whesvc`, `net.llmnr-off`, `feat.workfolders-client`, `task.speech-models` and others), and
`revert` now works per action. Apply 11 of 11 and Revert 5 of 5 checks passed. What was left on, and why, is in AGENTS.md. After that the Xbox services and the Connected Devices Platform went off too, both optional (`-Skip`).

§7 below and the 2026-10-17 CBS lines are **superseded** by this section; they are kept for history.

---

Decisions added after the first draft:
- **Target:** fresh stock Windows 11 installs (not this PC, which already runs ReviOS), but it must also work after the user updates Windows manually and wants settings re-applied (`status` / `apply -DriftOnly` / `schedule`).
- **Updates:** manual. Windows Update is paused to 2038 by a tweak; `updates run` resumes, installs, restarts, repairs drift and pauses again.
- **Defender:** the user does not care about it; kept as a separate opt-in profile (`defender`) that never blocks the rest.
- **Spectre/Meltdown mitigations:** left at Windows defaults (`sec.cpu-mitigations-off` not selected).
- **Tests:** a dependency-free runner (`tests/Invoke-Tests.ps1`) instead of Pester (the machine only has Pester 3.4).

## 1. Goals / non-goals

**Goals**
- One CLI (`remora.ps1`) that applies a chosen set of tweaks idempotently.
- Every change is reversible (previous value snapshotted) and previewable (`plan`).
- Detects drift after Windows updates and re-applies only what was undone.
- Edge removal and Defender disable included (as separate, opt-in profiles).
- No third-party runtime dependencies (no AME Wizard, no `revitool.exe`, no downloaded CABs).

**Non-goals**
- GUI, ISO/WIM customization — out of scope. (The app installer was listed here too; since 2026-12-30 it is in scope, see R2-M4.)
- WinSxS/CBS package removal (Revision's signed `.cab` packages cannot be reproduced; see §7).
- Supporting Windows 10 or Windows 11 before 24H2 (build < 26100).

## 2. Decisions made so far

| Topic | Decision |
|---|---|
| Base | Own engine; references are used as *data and technique sources* only |
| Language | Windows PowerShell 5.1-compatible (ships with 24H2; no install). Run from `powershell.exe`; also works in pwsh 7 |
| Catalog format | `.psd1` data files (native to PS 5.1, supports comments; 5.1 has no YAML parser) |
| Target | Build ≥ 26100 (24H2, 25H2, 26H1+). Region: New Zealand (non-EEA) — Edge uninstall technique depends on this |
| Defender | Reimplement Revision's *registry/service/policy* disable; skip the CAB package. Reversible. Tamper Protection must be turned off manually first |
| Edge | Port the `EDGE.ps1` technique; keep WebView2 |
| Browser | None installed by the tool |
| Testing | Hyper-V VM with checkpoints before touching the real machine |
| Licensing | Personal use. Reuse winutil (MIT) / trusted-uninstaller-cli (MIT) code freely; for GPL (optimizerDuck, revision-tool), CC BY-SA (playbook) and PolyForm (Winhance) sources, use them as *references* and write our own implementation + attribute in the catalog's `src` field |

## 3. Repository layout (planned)

```
remora.ps1                 CLI entry point: list | plan | apply | status | revert | schedule
engine/
  Context.ps1               build/region/edition checks, logging, elevation check
  Snapshot.ps1              read/store/restore prior state (JSON)
  Actions/
    Registry.ps1            value/key set+delete, hive handling (HKLM, HKCU, default user, per-user)
    Service.ps1             start type, stop
    Appx.ps1                Remove-AppxPackage -AllUsers + deprovision
    Capability.ps1          Windows capabilities / optional features (DISM cmdlets)
    ScheduledTask.ps1       disable / delete tasks
    File.ps1                delete/create files
    Exec.ps1                run command, with test/revert hooks
  TrustedInstaller.ps1      token impersonation helper (C# via Add-Type; technique from trusted-uninstaller-cli, MIT)
catalog/
  *.psd1                    one file per category; each tweak = id, name, risk, builds, actions[]
profiles/
  safe.psd1                 list of tweak ids (+ options)
  edge.psd1
  defender.psd1
tests/                      Pester tests (catalog schema, action test/apply/revert on a throwaway key)
docs/                       generated tweak list, usage
```

## 4. Catalog schema (per tweak)

```powershell
@{
  Id      = 'privacy.disable-telemetry'
  Name    = 'Disable telemetry'
  Risk    = 'low'                      # low | med | high
  Builds  = @{ Min = 26100 }
  Scope   = 'machine'                  # machine | user
  Source  = 'playbook:privacy/telemetry.yml'
  Actions = @(
    @{ Type='Registry'; Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='AllowTelemetry'; Kind='DWord'; Value=0 }
  )
  # Optional: Requires = @('tamper-protection-off'); RebootRequired = $true; RestartExplorer = $true
}
```

Every action type implements three operations:
- `Test`   — is the desired state already present? (drives `status`, `plan`, `--drift-only`)
- `Apply`  — make the change (after `Snapshot` captured the previous state)
- `Revert` — restore the snapshotted state (or documented default if the value did not exist)

## 5. CLI behaviour

| Command | Behaviour |
|---|---|
| `list [--category X] [--profile P]` | Show tweaks, current state (applied / not applied / n/a for this build) |
| `plan --profile P` | Dry run: what would change, with old → new values. Never writes |
| `apply --profile P [--only id,id] [--yes]` | Snapshot, apply, report. Creates a restore point first (optional flag) |
| `status [--profile P]` | Drift report: which applied tweaks were undone |
| `revert [--run <id> \| --only id,id]` | Restore from snapshots |
| `schedule [--remove]` | Register a startup/logon scheduled task running `apply --drift-only` |

Exit codes: 0 ok, 1 partial failure, 2 precondition failed (not admin, wrong build, Tamper Protection on).

## 6. Cross-cutting design points

1. **Per-user vs machine scope.** Dark mode, legacy context menu, transparency etc. live in HKCU. When elevated we must write to the *interactive user's* hive (load `NTUSER.DAT` or resolve their SID) and to the Default user hive so new accounts inherit them.
2. **Snapshots.** `C:\ProgramData\<tool>\snapshots\<timestamp>.json`: for each action, previous value (or "absent"). `revert` replays in reverse order.
3. **TrustedInstaller.** Needed for some protected keys (Defender), file removal, and some services. Implement token impersonation via the TrustedInstaller service (technique visible in `trusted-uninstaller-cli/Core/Win32` and `revision-tool/lib/core/trusted_installer`).
4. **Ordering.** Follow ReviOS constraints (documented in `playbook/docs` and `main.yml` comments): Edge/OneDrive/Teams removal before WinSxS-style changes; kill Explorer only after Defender changes; Appx removal before shell restart.
5. **Windows Update resilience.** Prefer *policy* keys over direct settings where both exist; `status` detects reverts; Edge/Appx reprovisioning and the Defender policy key (removed by `gpupdate` after Jan-2026 updates, per Revision's source comment) are expected drift cases.
6. **Safety gates.** Refuse to run if: not elevated, build < 26100, pending reboot (warn), Tamper Protection on when `defender` profile selected. `--force` to override warnings only.

## 7. Defender and Edge (the fragile parts)

### Defender — "disable", not "remove"
Revision's `disableDefender` does: policy keys (`DisableAntiSpyware`, `DisableAntiVirus`, `DisableRealtimeMonitoring`) → `gpupdate` → TrustedInstaller writes to `HKLM\SOFTWARE\Microsoft\Windows Defender` (`DisableAntiSpyware`, `DisableAntiVirus`) → policies again (workaround for Jan-2026 updates) → `MDCoreSvc` start=4 → **install signed CAB that removes components**. We reimplement everything except the CAB:
- The CAB is a signed CBS servicing package that Revision builds; installing one requires a specific signing EKU, so we cannot produce our own.  **[SUPERSEDED by Revision 2: the cabs are self-signed and install with `dism /IgnoreCheck` once the `8A334AA8` slot exists — no EKU chain needed. The `Cbs` action installs the bundled cabs; Defender is removed, not just policy-disabled.]**
- Without it the Defender files remain on disk; services/policies are disabled and reversible.
- To verify in VM: which service start values are writable (as TrustedInstaller) with Tamper Protection off on 24H2/25H2.

### Edge — uninstall technique
Port `playbook/src/Executables/EDGE.ps1`: remove `NoRemove`, set `EdgeUpdateDev\AllowUninstall`, create a stub `SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe\MicrosoftEdge.exe`, run Edge's `setup.exe --uninstall --force-uninstall` with a spoofed allowed parent process (`sihost.exe` copy of cmd.exe in `ImmersiveControlPanel`), clean shortcuts; uninstall Edge Update. Requires non-EEA region (NZ ✓). Add policies to block reinstall (`EdgeUpdate` `InstallDefault=0`, etc.). **Keep WebView2.** Cross-check against `Registry-Tweaks-Scripts/Remove-Edge-ISO.ps1`.

## 8. Milestones

| # | Milestone | Done when |
|---|---|---|
| M0 | Scaffold repo layout + schema validation (Pester) | `Invoke-Pester` validates all catalog files |
| M1 | Engine core: Context, Snapshot, Registry action (machine+user), `plan/apply/revert/status` | Round-trip one tweak in VM: apply → status ok → revert → state restored |
| M2 | Remaining actions: Service, Appx, Capability, ScheduledTask, File, Exec | Each has Pester test for Test/Apply/Revert |
| M3 | **Safe profile** (§9) ported from the user's picks in TWEAKS.md | `plan` matches picks; `apply` + `revert` clean on VM 24H2 |
| M4 | TrustedInstaller helper | Can write a TI-protected key and revert it |
| M5 | Edge profile | Edge gone on VM (NZ region), WebView2 intact, `status` detects reinstall |
| M6 | Defender disable profile | Defender off after reboot on VM, survives a cumulative update test; revert re-enables |
| M7 | `schedule` + drift re-apply | After simulated drift, startup task restores only drifted tweaks |
| M8 | Docs + generated tweak list | README, usage, TWEAKS list generated from catalog |

## 9. Safe profile (initial scope — pending user picks)

Baseline taken from the user's previous ReviOS selections:
- Disable Defender *(profile `defender`, separate)*, disable hibernate
- Remove Edge *(profile `edge`)*, OneDrive, AI (Copilot + Recall), Teams, Photos, Dev Home, Your Phone
- Dark mode, legacy context menu, disable transparency effects, remove pinned Start items
- No browser installed; Xbox apps, wallpaper, automatic-maintenance: not selected

Everything else in the profile comes from the user's choices in [TWEAKS.md](TWEAKS.md).

## 10. Open items / to verify in the VM

- Does `ConfigureStartPins` policy take effect on Windows 11 Pro 24H2? (Revision writes it under `PolicyManager\current\device\Start`.)
- Which Defender service start values are writable with Tamper Protection off, and does the disable survive Defender platform updates?
- Recall as optional feature: present on non-Copilot+ hardware? (Needs `Get-WindowsOptionalFeature -Online -FeatureName Recall`.)
- Default-user-hive handling for per-user tweaks.
- Whether `powercfg /h off` interacts with anything else in the chosen profile.

## 11. Source map (where each piece comes from)

| Area | Primary reference |
|---|---|
| Tweak breadth + presets | `winutil/config/*.json` (MIT) |
| ReviOS-preferred settings & ordering | `playbook/src/Configuration/**`, `playbook/docs` |
| Edge removal | `playbook/src/Executables/EDGE.ps1`, `Registry-Tweaks-Scripts/Remove-Edge-ISO.ps1` |
| Defender disable | `revision-tool/src/lib/features/tweaks/security/security_service.dart` |
| TrustedInstaller | `trusted-uninstaller-cli/Core/Win32`, `revision-tool/src/lib/core/trusted_installer` |
| Revert / history design | `optimizerDuck/optimizerDuck/Services/Revert`, `Domain/Revert/Steps` |
| Setting definitions / re-apply idea | `Winhance/src/Winhance.Core/Features/**` |
| Services list | `Registry-Tweaks-Scripts/services.json` |

## Implementation status (2026-10-17)

| # | Milestone | State |
|---|---|---|
| M0 | Scaffold, schema validation | Done: `validate`, `Test-ActionDefinition`, 242 tweaks load and validate |
| M1 | Engine core: Context, Snapshot, Registry (machine + every user + Default template), plan/apply/revert/status | Done and unit-tested (46 checks incl. full apply -> drift -> `-DriftOnly` -> revert pipeline with a faked admin check) |
| M2 | Service, Appx, Capability, Feature, ScheduledTask, File, Hosts, Env, Bcdedit, Exec, Script actions | Code complete; only Registry/Exec/Service-N/A paths are exercised by tests. Others need an elevated VM run |
| M3 | Selected tweaks as catalog entries + profiles | Done: 242 tweaks (user's 246 ticks minus 4 deferred), profiles `all/base/edge/defender/updates` |
| M4 | TrustedInstaller helper | Written (C# via Add-Type compiles); **never executed elevated** |
| M5 | Edge removal | Script written (port of EDGE.ps1); not run |
| M6 | Defender disable | Script written (revision-tool flow without the CAB); not run |
| M7 | `schedule` + drift re-apply | Written; not run |
| M8 | Docs | README, this plan, selection review |

### Deferred / not implemented (ticked or discussed, but left out on purpose)
- `edge.protocol-redirect`: needs the `ie_to_edge_stub.exe` helper from Winhance (not in references).
- `perf.explorer-downloads-no-groupby`, `perf.ngen-powershell`: mechanism not specified well enough to implement safely.
- Revision's signed CBS packages (Defender/AI/OneDrive/system components removal): not reproducible.  **[SUPERSEDED by Revision 2 — reproducible via the `Cbs` action; VM-proven 2026-12-30.]**
- ReviOS `DefaultLayouts.xml` for Start: purpose unverified, skipped.

### Next steps
1. Create a Hyper-V VM (Windows 11 Pro 24H2, region New Zealand), checkpoint, run `plan -Profile all`, then `apply -Profile base` and compare with `plan` again.
2. Verify the unverified items (section 10) and fix what the VM shows: TI impersonation, Defender keys with Tamper Protection off, `ConfigureStartPins` on Pro, Edge removal, feature/capability names on 24H2.
3. Run an actual cumulative update in the VM and confirm `status` reports the drift and `apply -DriftOnly` repairs it.
