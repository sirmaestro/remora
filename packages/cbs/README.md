# CBS removal cabs

Unmodified copies from [meetrevision/packages 2.4.0.0](https://github.com/meetrevision/packages/releases/tag/2.4.0.0)
(amd64), copyright MeetRevision, licensed
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). That licence covers the files in this folder, not
the rest of the repo.

Each cab is a component update with a very high version number and no files, so Windows replaces the real component with
an empty one. The component lists are the `*-removal-amd64.yaml` files in the upstream repo.

[manifest.psd1](manifest.psd1) pins every file by SHA-256. The `Cbs` action
([engine/Actions/Cbs.ps1](../../engine/Actions/Cbs.ps1)) refuses a file that does not match.
