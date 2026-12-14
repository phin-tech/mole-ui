# Mole UI

A native Mac app over the [Mole](https://github.com/tw93/Mole) command line tool (`mo`), with Swift Charts.

This is an **unofficial** front end. It is not affiliated with or endorsed by the Mole project.

## Install

1. `brew install mole`
2. Download the zip from [Releases](https://github.com/phin-tech/mole-ui/releases), unzip it, and move **Mole UI** to Applications.

Needs macOS 14 or later. Built and tried against Mole 1.61.0.

## What it does

| Screen | What you get | Deletes |
| --- | --- | --- |
| Status | Live CPU, memory, network and per-core charts, disks, top processes | nothing |
| Clean | Preview, biggest items, then confirm | permanently |
| Optimize | Preview, then confirm | — |
| Uninstall | Pick apps, review the file list | to the Trash |
| Purge | Pick build folders one by one | permanently |
| Docker | Containers, images and volumes (OrbStack, Colima, Docker), build cache | permanently |
| Installers | Pick `.dmg`, `.pkg` and `.zip` files | to the Trash |
| Disk | Drill into what is using space | nothing |
| History | What Mole has freed, by day | nothing |

## This is an early beta

It removes files. Read every confirmation.

- Purge and installer selection work by driving Mole's own menus. The app compares Mole's final list with your
  selection and cancels if they differ. A new Mole version could change those menus.
- Removal has been tested against dry runs and stand-ins, not by deleting real files.
- Docker removals never use `--force`, so Docker refuses anything running or in use.

## Develop

```sh
just test                  # parser and protocol tests
MOLE_UI_LIVE=1 just test   # also dry runs against your installed mo and docker
just run                   # build and launch (needs xcodegen)
```
