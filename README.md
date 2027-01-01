# Remora

Personal CLI to debloat and tune Windows 11 (24H2 and later). Declarative catalog of tweaks, dry-run planning, snapshots with revert, and drift detection so settings can be re-applied after Windows updates. No GUI, no installer, no third-party runtime: Windows PowerShell 5.1 (ships with Windows).

Status: **the `playbook` profile is verified in a Hyper-V VM (Windows 11 build 26300), not yet on a real PC.** After `apply` and one restart it reaches 917 of the 924 checked settings of the playbook's end state (the other seven differ on purpose, see `tests/parity/not-ported.psd1`), and `revert` brings Defender and the removed components back; see the R2-M4 status in [PLAN.md](PLAN.md). Memory, processes and network traffic compared with clean Windows and the playbook: [docs/measurements.md](docs/measurements.md). Try it in a VM with a checkpoint first.

## Usage

Run from an elevated PowerShell (`plan`, `list`, `validate`, `status` also work unelevated, with reduced accuracy):

```powershell
.\remora.ps1 validate                      # catalog + profiles consistent?
.\remora.ps1 list -Profile base            # what is in a profile
.\remora.ps1 plan -Profile base -Detail    # dry run: old -> new values, never writes
.\remora.ps1 apply -Profile base           # snapshots first; asks you to type YES
.\remora.ps1 status -Profile all           # which applied tweaks did Windows undo (drift)?
.\remora.ps1 apply -DriftOnly              # re-apply only what drifted
.\remora.ps1 revert -Only 'priv.*'         # restore the state from before the tool changed it
.\remora.ps1 revert -Run last              # undo the most recent run
.\remora.ps1 schedule -Profile all         # re-apply drift at startup/logon (SYSTEM task)
.\remora.ps1 updates run                  # once a month: install the Windows updates (see Windows updates)
.\remora.ps1 updates status               # paused? how old is the last cumulative update?
.\remora.ps1 apps                          # install the base apps with winget, then pick more groups from a menu
.\remora.ps1 apps -Group development,gaming
.\remora.ps1 weekly on -Sweep              # update all apps every Sunday, and remove apps that Windows brought back
.\remora.ps1 backup export -Path D:\backup # before a reinstall: save files and app settings
.\remora.ps1 backup import -Path D:\backup # after it: put them back
```

`-Only` takes comma-separated ids with wildcards (`'priv.*,svc.diagtrack'`), `-Category` takes id prefixes (`priv`, `svc`, `appx` ...), and `-Skip` leaves ids out.

### Off by default, easy to keep

| Tweak | What stops working |
|---|---|
| `svc.xbox-services` | Xbox sign-in and cloud saves: Game Pass, Store games, and Steam games that ask for an Xbox account. The controller service stays on. |
| `svc.cdp-connected-devices` | Phone Link, Nearby Sharing and Dynamic Lock |

```powershell
.\remora.ps1 apply -Profile playbook -Skip svc.xbox-services      # keep it from the start
.\remora.ps1 revert -Only svc.xbox-services                       # get it back later; then restart
```

Use `-Skip` again every time you apply a whole profile, or untick the tweak in `TWEAKS.md` and run `tools\New-Profiles.ps1` to keep it for good. Phone Link itself is an app that Remora removes: for that one, install it again from the Store too.

### Profiles (generated from the `[x]` ticks in TWEAKS.md by `tools\New-Profiles.ps1`)

| Profile | Contents |
|---|---|
| `base` | everything ticked except Edge, Defender and the update pause |
| `edge` | Edge removal + reinstall protection (non-EEA region required) |
| `defender` | Defender disable (turn Tamper Protection off first) |
| `updates` | Windows Update pause etc. |
| `all` | all of the above, ordered by phase |
| `component-removal` | written by hand, not part of `all`: removes Defender, AI, OneDrive, telemetry and system components with the CBS cabs in `packages/cbs` (turn Tamper Protection off first; restart after) |
| `playbook` | the end state of the WinDebloat playbook in one run: `all` + `component-removal` + the generated `parity.*` tweaks (Tamper Protection off first; restart after) |

Suggested order on a fresh install: fully update Windows -> install a browser (Edge is removed) -> `apply -Profile base` -> `edge` -> turn Tamper Protection off -> `defender` -> reboot -> `updates`.
For the playbook's end state instead: turn Tamper Protection off -> `apply -Profile playbook` -> restart. The first apply exits 1 because OneDrive is only fully gone after the restart.

### Windows updates

Updates are paused until 2038, so **nothing installs security updates until you do**. Defender is removed as well, so do this once a month:

```powershell
.\remora.ps1 updates run
```

It lifts the pause, shows what it found, and installs it after you type YES. If an update needs a restart, Windows restarts one minute later (`-NoRestart`: you do it yourself). About 3 minutes after that restart, the finishing task repairs what the update changed and pauses updates again. Without a restart, both happen at once.

- It leaves out drivers, optional previews and new Windows versions (25H2 to 26H2, for example), and names them. Install those in Settings after `updates resume`, then run `apply -DriftOnly`, which also pauses again.
- `-DryRun` only shows what it would install.
- `status` and `updates status` show how old the last cumulative update is, and warn after 35 days.
- Run it on the PC itself. Windows refuses to install updates from a remote PowerShell session.

### What keeps running after an apply

| Task | When | What it does |
|---|---|---|
| `Remora-Finish` | 3 min after a start, 5 min after a sign-in; registered by an `apply` (`-NoFinish` skips it) or `updates run` that needs a restart | First run: sets what Windows blocks until the restart; after `updates run`, repairs what the update changed and pauses updates again. Later runs: only removes apps that Windows installs again (Teams, Copilot, Widgets, Start Experiences, Edge). Removes itself after 3 runs in a row with nothing to do, or 20 runs. |
| `Remora-Autologgers` | 1 min after a start | Part of `priv.autologgers-off`: Windows switches these telemetry sessions on again at every start. |
| `Remora-Weekly` | Sundays 12:00, only after `weekly on` | `winget upgrade --all`, and WebView2, which nothing else updates once Edge is gone. |
| `Remora-Reapply` | at start and sign-in, only after `schedule` | A full drift pass every time. |

These tasks run with admin rights, so all except `Remora-Autologgers` use a copy of Remora in `C:\Program Files\Remora`, which only an administrator can change. Every `apply` updates that copy. After a change to the catalog, run `apply` once so the tasks get it too.

## Layout

```
remora.ps1             CLI
engine/                 Common, Hives (HKCU expansion to every user, the Default user and LocalSystem), TrustedInstaller, Catalog, Snapshot, Commands, Upkeep (scheduled tasks, weekly update), Updates (Windows updates)
engine/Actions/         Registry, Service, Appx/Capability/Feature, ScheduledTask/File/Hosts/Env/Bcdedit, Exec/Script, Cbs
engine/scripts/         complex tweaks (Edge, OneDrive, Defender, Start pins, update pause, power plan ...)
catalog/*.psd1          the tweaks (data only)
profiles/*.psd1         id lists (generated by New-Profiles.ps1, except component-removal)
apps/                   app installer; one file per group in groups/ (winget export format plus extras, see Install-Apps.ps1); SFTA/ sets default apps (MIT, see its README)
backup/                 save and restore files and app settings; what to keep is in rules.json
packages/cbs/           component-removal cabs, pinned by SHA-256 (CC BY-NC-SA 4.0, see its README)
tests/Invoke-Tests.ps1  self-tests (no Pester, no elevation; throwaway HKCU key)
tests/vm/               the VM test: apply, cumulative update, revert (see Testing)
tests/parity/           the playbook's expected end state (the reference for the playbook profile) and what is deliberately not ported
tools/New-Profiles.ps1  regenerate profiles from TWEAKS.md
tools/New-ParityCatalog.ps1  regenerate catalog/parity.psd1: the expected end state minus what the hand-written tweaks cover
TWEAKS.md               the pick-list: tick [x] what you want, then run tools\New-Profiles.ps1
docs/                   plan, selection review, per-tweak mechanism notes (docs/tweaks/*.mech.md), raw inventories
references/            the upstream projects this was derived from (read-only)
```

State and logs live in `C:\ProgramData\Remora\` (`runs\` snapshots, `state.json`, `logs\`).

## Testing

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
```
Covers: catalog loading/validation, registry set/delete/undo incl. DWORD/Binary/MultiString, drift detection, snapshot JSON round trip, and the full apply -> status -> drift -> `-DriftOnly` -> revert pipeline against a throwaway HKCU key (admin is faked inside the test and state goes to a temp directory).

**Not covered by the self-tests**: TrustedInstaller impersonation, Appx/capability/feature removal, cabs, services, scheduled tasks, Edge/OneDrive/Defender scripts. For these there is a run in a Hyper-V VM (PowerShell 7; how to build the VM is in [AGENTS.md](AGENTS.md)):

```powershell
pwsh -File tests\vm\Invoke-VmTest.ps1 -Phase Apply,Revert     # about 30 min
pwsh -File tests\vm\Invoke-VmTest.ps1 -Phase Update           # needs a VM with a pending cumulative update
```
`Apply` checks the end state after a restart and saves the VM as checkpoint `remora-applied`. `Update` and `Revert` start from that checkpoint. Exit code 0 means that every check passed; logs and `summary.json` are in `out\vm\`.

## Safety notes

- **Do not clean up the component store once the removal cabs are on** (`component-removal`, `playbook`): no `DISM /StartComponentCleanup`, no `/ResetBase`, no "Windows Update Cleanup" in Disk Cleanup. In the playbook's tests, a cleanup after a later cumulative update left the store damaged, and `DISM /RestoreHealth` made it worse. Windows kept working and updating, but a repair install or a new Windows version may fail. Remora never runs a cleanup. This was not tested with Remora itself, which uses the same kind of cabs.
- Game Bar is removed, so screen recording with Win+Alt+R is gone too.
- Store apps do not run in the background: a closed one no longer updates or notifies. Desktop programs are not affected. The switch per app in Settings does not override this. To let one app through (its family name comes from `Get-AppxPackage *name*`; separate several with `\0`):
  ```powershell
  reg add HKLM\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy /v LetAppsRunInBackground_ForceAllowTheseApps /t REG_MULTI_SZ /d <family name> /f
  ```
- Family Safety tasks are off. If a child account uses this PC, untick `task.family-safety` in `TWEAKS.md`.
- Other PCs on your network are still found by name (`\\PCNAME`), through mDNS. Old devices that only know NetBIOS or LLMNR are not: use their IP address.
- High-risk items (Defender, Edge, VBS/HVCI) ask for explicit confirmation and are listed before apply.
- Appx, Edge and OneDrive removals are **not reversible by the tool** (reinstall via winget/Store). The same goes for the Widgets and Start Experiences installers in `C:\Windows\InboxApps`.
- `GameDVR_Enabled` does not last: Windows sets it to 1 again at every restart, also without Remora. `status` lists it as an optional setting. Background recording has its own setting and stays off.
- Smart App Control stays off after `revert`: the old value is restored, but Windows sets it to off again at the restart.
- Reverting the whole `playbook` profile takes about 14 minutes, because Windows downloads Notepad, PowerShell ISE and Steps Recorder again. Restart twice afterwards, a few minutes apart. `revert` exits 1 because the Internet Explorer component cannot be downloaded (on build 26300 that also fails without Remora).
- Defender "disable" (`defender` profile) is policy + service based and leaves the processes in place. `component-removal` removes the components.
- `sec.refresh-root-certs` imports Microsoft root certificates into the machine Root store and is not undone by `revert`.
