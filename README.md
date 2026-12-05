<!-- markdownlint-disable MD007 -- Unordered list indentation -->
<!-- markdownlint-disable MD010 -- No hard tabs -->
<!-- markdownlint-disable MD033 -- No inline html -->
<!-- markdownlint-disable MD055 -- Table pipe style [Expected: leading_and_trailing; Actual: leading_only; Missing trailing pipe] -->
<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->

<!-- TOC ignore:true -->
# tukzmon

![Release](https://img.shields.io/github/v/release/tukzedo/tukzmon?include_prereleases) ![Rust 1.96](https://img.shields.io/badge/rust-1.96-orange)

Tukzmon is a system monitor for your desktop panel. It shows graphs for CPU, memory, GPU, network, disk, and more, with the last few seconds and the last few weeks in one graph.

![tukzmon in an XFCE panel: a fresh start, days of history on the log time axis, and the settings window](assets/demo.gif)

<!-- Video: [Watch the demo on YouTube](https://www.youtube.com/watch?v=VIDEO_ID) -->

The time axis is logarithmic by default. The last minute gets the most room, and older history is squeezed to the left, so one small graph shows the last few seconds and the last few weeks at once. By default, history is kept across restarts and reboots, with gaps where the computer was off.

Height can go up on a straight, log, or squared scale, for every graph or one at a time. Log lets a trickle show up next to a large burst, while squared exaggerates differences.

<!-- TOC ignore:true -->
## Table of contents

<!-- TOC -->

- [Status](#status)
- [Graphs](#graphs)
- [Features](#features)
- [Installation](#installation)
	- [Debian, Ubuntu, Fedora](#debian-ubuntu-fedora)
	- [Direct stable and dev install script](#direct-stable-and-dev-install-script)
	- [NixOS](#nixos)
	- [DIY](#diy)
- [Set up development environment](#set-up-development-environment)
- [Related projects](#related-projects)
- [Background](#background)
- [Support](#support)
- [Copyright and license](#copyright-and-license)

<!-- /TOC -->

## Status

The first version is an XFCE panel plugin. Other desktops will follow, and after that Windows, macOS, and the BSDs.

Tukzmon doesn't need any of the [related projects](#related-projects). It works on any distro with a supported panel, which for now means the XFCE 4.20 panel. If you're on another desktop, it won't run there yet.

The newest release is 1.0.0-beta.2. It's a beta, but it's very solid. Packages for Debian, Ubuntu, and Fedora are on the [releases page](https://github.com/tukzedo/tukzmon/releases).

## Graphs

- CPU use is split into I/O wait, system, user, and nice.

- Memory is split the same way into programs, buffers, and cache.

- GPU use and GPU memory each have a graph, for an NVIDIA or AMD card. Intel graphics get the GPU use graph only.

- The network graph shows local, sent, and received traffic.

- Swap use has a graph, and so does zswap or zram use, with its compression ratio in the tip.

- There's a load average graph.

- Processes are counted and split into the system's, other users', and yours.

- Disk reads and writes are shown for all disks, or for the ones you pick.

- CPU temperature has the critical range drawn on top.

- Battery charge and discharge are shown with the critical level.

- tukzmon graphs its own CPU use, so you can see what it costs. It's a boring graph, since that's usually a tiny fraction of a percent of one CPU, and it mostly shows nothing.

## Features

- Hover over a graph to see its values at that point, and how long ago that was.

- The network, disk, load, processes, and temperature graphs also give the highest each value reached in the history in their tip.

- Graphs slide along smoothly between samples, rather than jumping a step at a time. It's on by default with 8 or more CPUs.

- In a remote desktop session, such as RDP or a NoMachine virtual desktop, graphs read less often and don't slide, so less goes over the network. The same goes while a viewer such as x11vnc, RustDesk, or NoMachine is connected to your own desktop. Your own settings are kept for a local session, and come back once the viewer leaves.

- While the screen is locked, graphs keep reading but don't draw. They catch up as soon as you unlock.

- There are 9 built-in color themes, plus any you save yourself. Randomize rolls a new set of colors that stay easy to tell apart.

- The settings window draws live graphs, and they follow your changes before you apply them.

- Each graph has its own width, sample rate, time axis, and height scale, or follows the shared ones. Drag graphs into any order.

- The network graph can split LAN traffic from internet traffic, without root. It's off by default.

- It works on vertical panels and deskbars too.

- Each panel item has its own settings, so 2 items on one panel can show different graphs.

- A graph's colors are stacked with one per series, or drawn as one gradient that goes by the graph's height.

- It works under X11 and Wayland on XFCE 4.20.

## Installation

### Debian, Ubuntu, Fedora

Get the `.deb` or `.rpm` from the [releases page](https://github.com/tukzedo/tukzmon/releases). It needs XFCE 4.20, which is in Debian 13, Ubuntu 25.04, and Fedora 42 or later. There are `linux-x86_64` and `linux-arm64` builds.

~~~bash
sudo apt install ./tukzmon-1.0.0-beta.2-linux-x86_64.deb    ## Debian, Ubuntu
sudo dnf install ./tukzmon-1.0.0-beta.2-linux-x86_64.rpm    ## Fedora
sudo apt install ./tukzmon-1.0.0-beta.2-linux-arm64.deb     ## Debian, Ubuntu on arm64
sudo dnf install ./tukzmon-1.0.0-beta.2-linux-arm64.rpm     ## Fedora on arm64
xfce4-panel -r
~~~

After the panel restarts, tukzmon is in its Add New Items list.

### Direct stable and dev install script

This finds the newest release, checks its sha256, and installs it:

~~~bash
bash <(curl -fsSL https://raw.githubusercontent.com/tukzedo/tukzmon/main/install.bash)
~~~

It uses sane defaults, and says what it's going to do and asks before it changes anything. Add `--release dev` to include prereleases, or `--help` for the other options. Running it again on an install that's current changes nothing.

| Install           | Library and `tukzmon-settings`                         | Panel entry
| :---              | :---                                                   | :---
| User (no sudo)    | `~/.local/<lib>/xfce4/panel/plugins/`                  | `~/.local/share/xfce4/panel/plugins/tukzmon.desktop`
| System (.deb)     | `/usr/lib/<multiarch>/xfce4/panel/plugins/`            | `/usr/share/xfce4/panel/plugins/tukzmon.desktop`
| System (.rpm)     | `/usr/lib64/xfce4/panel/plugins/`                      | `/usr/share/xfce4/panel/plugins/tukzmon.desktop`

`<multiarch>` is `x86_64-linux-gnu` or `aarch64-linux-gnu`. `<lib>` follows the panel's own library folder, so it's `lib/<multiarch>` on Debian and Ubuntu, and `lib64` on Fedora. A user install goes ahead of a system one for that user.

### NixOS

On NixOS, add `tukzmon.url = "github:tukzedo/tukzmon";` to your flake's inputs, put `tukzmon.nixosModules.default` in the system's modules, and set `programs.tukzmon.enable = true;`. After a rebuild, tukzmon is in the panel's Add New Items list. There's also `tukzmon.packages.x86_64-linux.default` and `tukzmon.overlays.default` if you'd rather add the package yourself, but then `environment.pathsToLink` needs `/share/xfce4` and `/lib/xfce4` unless the XFCE desktop is on.

### DIY

To try it from a checkout you need Rust, XFCE 4.20, Qt 6, a C++ compiler, and pkg-config (`qt6-base-dev`, `g++`, and `pkg-config` on Debian). Run `utility/dev-install.bash`. It installs to `~/.local` without sudo, and restarts the panel to load the new build.

## Set up development environment

- Rust through rustup. `rust-toolchain.toml` pins the version, and rustup fetches it on the first build. A distro's own `cargo` ignores the pin, so put `~/.cargo/bin` first in `PATH`.

- Qt 6 and a C++ compiler for the settings window (`qt6-base-dev`, `g++`, and `pkg-config` on Debian).

- The XFCE 4.20 panel, GTK 3 and cairo. The plugin links their runtime libraries directly, so their `-dev` packages aren't needed.

- Docker, for the pipeline. `cicd/cicd.bash` builds its own image from `cicd/container/` and runs the format, build, lint, and test steps in it, with the other tools pinned there. Without docker it runs on the host, and then it needs those tools installed. `cicd/config.bash` lists them and their versions.

- `cicd/cicd.bash --help` lists the steps and options. The packages step builds a `.deb` and an `.rpm`.

- Release builds are reproducible. A release build of one commit gives the same bytes from any checkout folder, target folder, or home, and the pipeline checks it by building a second time from a copy of the tree in another folder. A plain `cargo build --release` needs the path maps from `utility/path-maps.bash` for that, which `utility/dev-install.bash` uses too.

- `git config core.hooksPath cicd/hooks` turns on the pre-push hook, which runs the full merge gate before a push to `main`.

Work is done on `dev`, and releases are merged into `main`.

## Related projects

- [Tukzedo Linux](https://github.com/tukzedo/tukzedo-linux), an ultra-secure distro with similar design principles.

- [LXQtukz](https://github.com/tukzedo/lxqtukz), a highly configurable desktop with multiple "personas" out of the box. An LXQt panel version of tukzmon is in the works for it.

## Background

Tukzmon was inspired by the "Non-linear time" scale option in XFCE's CPU Graph plugin, and by the now abandoned Multiload-ng project. Multiload-ng was a revival fork of the defunct Multiload, which reimplemented the monitors from the original GNOME desktop panel, also found in MATE.

## Support

If tukzmon is useful to you, you can support its development through [GitHub Sponsors](https://github.com/sponsors/t00mietum).

## Copyright and license

> Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)<br>
> Licensed under [GNU LGPL v2.1 or later](https://spdx.org/licenses/LGPL-2.1-or-later.html) license. No warranty. See `license.txt`.
