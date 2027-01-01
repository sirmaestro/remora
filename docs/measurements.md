# Measurements: clean Windows, the playbook and Remora

Measured on 2027-01-01 in one Hyper-V VM (4 vCPU, 8 GB, Windows 11 Pro 26300.10251, local account), not on a real PC.

- **Clean:** a new installation. Tamper Protection and UAC prompts are off, because the other two need that.
- **Playbook:** `sirmaestro/playbook` at `a894971`, 21 options, no extra apps.
- **Remora:** `apply -Profile playbook`, no extra apps.

Measured before Game Bar and background apps were switched off. Since then Remora matches 917 of the 924 points: five more differ on purpose (`tests/parity/not-ported.psd1`).

## Result

- Remora and the playbook leave Windows about equally light: roughly 40% less memory and 9 GB less disk space in use than a clean installation.
- Neither contacted a telemetry, advertising or news server in an hour. Clean Windows made 107 telemetry connections.
- After the first 20 minutes both opened no new internet connection, also not with five apps open.
- Remora has 25 more processes than the playbook, because it does not group services. It does not use more memory.

## Idle footprint

Medians of 12 samples, about 8 minutes after one restart. One restart per system, so small differences mean nothing.

| | Clean | Playbook | Remora |
|---|---|---|---|
| Memory in use | 2,376 MB | 1,469 MB | 1,375 MB |
| Processes | 140 | 75 | 100 |
| of which `svchost` | 83 | 44 | 67 |
| Services running | 103 of 271 | 81 of 255 | 79 of 255 |
| CPU, average | 5.5% | 2.8% | 0.4% |
| Disk space used on C: | 21.0 GB | 11.8 GB | 11.8 GB |
| Store apps (without frameworks) | 89 | 59 | 57 |
| Scheduled tasks not disabled | 222 | 183 | 164 |
| Restart to desktop | 44 s | 36 s | 40 s |

The playbook's disk space is without 124 MB of test files. Before the task changes below, Remora had 176 tasks, 1,368 MB and 100 processes.

## Apply, drift and revert

| | Playbook | Remora |
|---|---|---|
| Matches the playbook's 924-point end state after the restart | 911 | 922 (921 after a later restart, see `GameDVR_Enabled` in the README) |
| Time to apply | 417 s (one run) | 333 to 423 s (six runs) |
| Removal cabs installed | 5 of 5 | 5 of 5 |
| After a cumulative update | no such step | `apply -DriftOnly`, 31 s |
| Revert of everything | none | 865 s and two restarts |
| Download | 32.8 MB, plus AME Wizard | about 2 MB |

**The 924 points do not cover everything.** They come from the playbook's task files, so a setting that the playbook changes with a command is not in them.
Remora leaves these out:

| Playbook step | Why Remora does without |
|---|---|
| Service grouping (`svc.svchost-split`) | 23 fewer `svchost` processes, but no memory saved. One crashing service takes the others in its group with it. |
| Memory compression off | Saves a little CPU, needs more memory when it runs low. |
| NTFS 8.3 names off | Hardly measurable, can break old installers. |
| Intel TSX on, PowerShell precompiled, Visual C++ runtime | Not needed for the goal; `apps` installs runtimes. |

## Network traffic

Two rounds of one hour, all three systems at the same time in copies of the VM. Recorded inside Windows with `pktmon` from the start of Windows:
45 minutes untouched, then 15 minutes with Explorer, Settings, Notepad, Paint and Calculator open.

Round 2, connections and data sent:

| Purpose | Clean | Playbook | Remora |
|---|---|---|---|
| Telemetry (`*.events.data.*`) | 107 (294 KB) | 0 | 0 |
| Advertising, news, tips (`iris`, `msn`) | 32 (54 KB) | 0 | 0 |
| Remote settings (`settings-win`, `ecs`, `adl` and similar) | 97 (156 KB) | 32 (51 KB) | 10 (15 KB) |
| OneDrive, Office, Edge, push messages | 24 (1,206 KB) | 0 | 0 |
| Store, licences, sign-in, certificates, clock | 34 (32 KB) | 17 (19 KB) | 9 (12 KB) |
| **Total without updates** | **292 (1,726 KB)** | **49 (70 KB)** | **19 (27 KB)** |
| Servers contacted without updates | 36 | 11 | 7 |
| Updates, downloaded | 2.1 GB | 1.2 GB | 1.0 GB |

Round 1 gave the same picture for the playbook (47 connections) and Remora (10). Its clean Windows is not usable, see "Limits".

- **What still talks.** `settings-win.data.microsoft.com` is the only data collection related server left. Windows fetches remote settings there. The number of
  connections differs per round (Remora 1 and 10), so the difference with the playbook is not certain. It is not in the hosts list.
- **The updates** are the remaining Store apps, whose versions on the ISO are old. It happened once, 10 to 20 minutes after the start. Windows Update itself
  is paused in both. This is meant to be so: `AutoDownload=4` in `upd.store-autodownload-off` keeps app updates **on**, whatever its id says.
- **Clean Windows** also fetched OneDrive (149 MB) and sent the compatibility check (`CompatTelRunner`), error reports (`wermgr`) and Defender's reports.

## Scheduled tasks: what changed

Found by listing what was still active on a Remora system. Verified in the VM: off during `apply`, still off after the restart, and back on after `revert`.

| Tweak | Tasks |
|---|---|
| `task.soft-landing` | tips and suggestions, one folder per user |
| `task.usage-insights` | `UsageAndQualityInsights`, `SustainabilityTelemetry` |
| `task.device-census` | `Device Information` (`devicecensus.exe`) |
| `task.cloud-backup` | app list and settings backup of Windows Backup |
| `task.push-to-install` | app installs started from the Store website |
| `task.click-to-do-models` | AI models for Click to Do |
| `task.windows-ai-recall` | now also `WindowsAI\Recall` |
| `edge.remove-onedrive` | now also the two dead `OneDriveSetup` autostarts of the service accounts |

- The policies `DisableAgentConnectors`, `DisableAgentWorkspaces`, `DisableRemoteAgentConnectors` and `AllowCopilotRuntime` are not added: build 26300.10251 does not
  know them. The ones it does know (Notepad, Paint and Settings agent) were already set.
- These changes make Windows cleaner, not faster. Idle CPU use was already below 1%.

## Limits

- Only the first hour or so of a new installation, without a Microsoft account. Daily tasks may not have run.
- The content is encrypted. The purpose of a connection is derived from the server name and the program.
- Names in the hosts file never reach the network, so blocked attempts are not counted.
- **Hyper-V's DNS answers with the hosts file of the host.** The host blocks telemetry names itself, so in round 1 six of them were dead for clean Windows too. In
  round 2 the VMs asked a public DNS server.
- On the playbook and Remora copies the clock was wrong until Windows synchronised it, about 11 minutes after the start: both set `RealTimeIsUniversal`, and Hyper-V
  passes on local time. A real PC only has that once, at the first restart.
- Not measured: a real PC, app start times, games.
