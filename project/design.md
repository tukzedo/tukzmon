<!-- markdownlint-disable MD007 -- Unordered list indentation -->
<!-- markdownlint-disable MD010 -- No hard tabs -->
<!-- markdownlint-disable MD033 -- No inline html -->
<!-- markdownlint-disable MD055 -- Table pipe style [Expected: leading_and_trailing; Actual: leading_only; Missing trailing pipe] -->
<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->
<!-- TOC ignore:true -->
# Design

This is a draft. The XFCE plugin and its settings window are built, but the other panels are still to come. The [backlog](backlog.md) has what's left.

<!-- TOC ignore:true -->
## Table of contents

<!-- TOC -->

- [Summary](#summary)
- [Code layout](#code-layout)
	- [XFCE plugin](#xfce-plugin)
	- [Settings window](#settings-window)
	- [Theme](#theme)
- [Panels and trays](#panels-and-trays)
- [Data sources on Linux](#data-sources-on-linux)
- [History](#history)
- [Time axis](#time-axis)
- [Drawing](#drawing)
- [Fuzzing](#fuzzing)

<!-- /TOC -->

## Summary

tukzmon draws small system graphs in a desktop panel. Most of the work is the same on every panel, so it's all in one Rust library. That library reads the numbers, keeps years of history in a small file, maps time onto a log axis, and draws. Each panel gets a thin front end that hands the library a place to draw.

XFCE comes first. The other panels and platforms are in the backlog.

## Code layout

A Rust core was chosen over C or C++, with C only where a panel's API needed it. The XFCE plugin later dropped its C file, as below, so the only code that isn't Rust is the settings window's Qt part in C++.

- `tukzmon-core` is a Rust library without any GUI toolkit in it.
	- It has collectors for each platform, behind one trait.
	- It has the history store.
	- It does the time axis mapping.
	- It draws into a plain pixel buffer. Stacked columns are filled by hand, and the top pixel of each series is shaded by how much of it the series fills. [tiny-skia](https://crates.io/crates/tiny-skia) is the plan for when there are lines or curves to draw.
	- It has the settings spec in `core/src/settings.shcl`, which the plugin and the settings window both compile in.

- `knobs` is SilkTerm's settings model. Settings are declared in shcl, and knobs works out what a change to one does to the others. It's MIT, copyright Bubbles. A knobs fix is made in the shared copy first, then copied to SilkTerm and tukzmon.

- `toolkit` is a crate of small helpers that other projects copy too, for things such as environment variables, paths, locks, replacing a file, time, and the build number. It's MIT, copyright Bubbles. A fix is made in the shared copy first, then copied out to each repo that has it.

- `tukzmon-settings` is the settings window, a program of its own. See [Settings window](#settings-window).

- Each front end is as small as it can be. It creates the panel widget, runs a timer, and copies the library's pixel buffer onto the screen. A pixel buffer is the one thing every host can show, as a cairo image surface on GTK, a `QImage` on Qt, a DIB on Windows, and a `CGImage` on macOS.

### XFCE plugin

- XFCE 4.20 is still GTK3, and its plugin API is C macros around `libxfce4panel-2.0`.

- The plugin is a Rust `cdylib`. The GLib, GTK, cairo, and panel calls it makes are declared by hand in `xfce/src/sys.rs`, and it links the runtime libraries by soname. So one `cargo build` gives the `.so`, without any `-dev` packages.
	- The gtk3-rs bindings were archived in 2024.
	- Every widget is an opaque pointer, so no C struct layouts are copied, and a header change can't break it quietly.
	- Hand declarations were chosen over a short C file built against the headers, because that needs `libxfce4panel-2.0-dev`. On a box whose panel is newer than the distro's, that package would pull the panel library back to the distro's version.
	- The panel runs external plugins in a separate wrapper process, so a crash takes down the plugin adn not the panel.
	- That's on X11. On Wayland, XFCE 4.20 loads the plugin into the panel's own process, since XEmbed is X11 only. So an abort in the plugin takes down the whole panel, and every instance shares that process. Instances share only a few caches, and the plugin doesn't start any threads.
	- So the release build unwinds, and every handler the panel calls catches a panic and stops only that item. A stopped item stops drawing and saving history, and its tip says it stopped and why. The panic is logged as one line.
		- Cargo can't set `panic` per package, so tukzmon-settings unwinds too. Unwinding made each of them about 7% bigger.
	- The plugin's messages go through one function, since `eprintln!` panics when stderr can't be written, such as on a full disk or a closed terminal.
	- A panel started by `xfce4-panel --restart` has stderr on `/dev/null`, so each message also goes to syslog, unless stderr is the journal already.
	- A failed history read, save, or delete also shows in the tip, under the graphs, up until a save works.
	- A settings file that's there but can't be read is logged once, and the item keeps the look it has, or the defaults at its start. The tip says so until the file reads again, which each tick tries. A missing file means the defaults.
	- These errors, and the settings window's message boxes, say what's wrong in plain words, such as "it's cut short" or "it isn't text", rather than the file reader's own terms. `plain_error` in core gives the words for the usual system errors.
	- Nothing else in the plugin assumes X11. The drawing, the tip, the hover line, the right-click menu, and Properties work the same on Wayland, and tukzmon-settings opens as a Wayland window.

- The plugin draws its graphs side by side in one drawing area, in the saved order. `core/src/graphs.rs` has the layout.
	- Each graph has clear margins around it, in logical pixels, so the panel shows through. They're Top and bottom px and Left and right px on the Outline sub-tab, 2 px each by default, so 2 graphs side by side are 4 px apart. The item's 2 ends along the panel don't get any, since the panel spaces its items.
	- On a vertical panel or a deskbar the graphs are stacked. They're still drawn upright, so top and bottom are between graphs there. A graph's width setting is its height there, as multiload-ng's Size is, and it's as wide as the panel. Time still runs from left to right.
	- The graph under the pointer gets the hover line and the tip. The margins at the panel's edges count as the graph beside them, so a pointer pushed against the screen's edge still finds it. A pointer in the gap between 2 graphs finds neither.
	- The Graphs tab is the graph list, a row per graph in the saved order. Each row has a checkbox at `<graph>.show`, the live graph, a width at `<graph>.width`, a sample rate, a time axis, a vertical scale, a revert arrow, and a gripper. `<graph>` stands for the graph's name in `graph.order`, below, so the ids are `cpu.show`, `mem.width`, and so on. A width is a percentage of the Width px default setting, so one setting still resizes them all. The defaults are 100% for CPU, memory, and battery, 50% for GPU, GPU memory, network, disk, temperature, and processes, 25% for swap, zswap, and load, and 12% for tukzmon. Widths come out in the panel's own pixels, so they scale with it.
		- A hidden graph's width, sample rate, time axis, and vertical scale aren't grayed, so a graph can be set up before it's turned on.
	- Each row draws its graph live, at its own width, with the window's settings, so a change shows there before Apply. The window reads the graphs itself from when it opens, so a row starts empty. A hidden graph is drawn too. The widest graph sets the column, so the boxes after it line up, and one wider than 512 px is squeezed to that.
	- The row under the pointer gets the hover line and the tip, through the same code as the panel's. On a squeezed row the line goes at the pointer's place in the whole graph. A tip left up follows each sample.
	- The sample rate is at `<graph>.sample`, as a percentage of Sample ms default at `graph.sample_ms`, the way a width is a percentage of Width px default. It's how long between reads, so 200% reads half as often. Sample ms default is 1000. CPU and memory default to 50%, so they read twice a second. Swap, zswap, and load default to 200%, processes to 500%, tukzmon to 400%, and the rest to 100%. Anything under 50 ms counts as 50 ms, which is the finest history tier's bucket.
		- An earlier build kept a graph's own rate in ms at `<name>.sample_ms`. No release had it, so that line is ignored and the graph reads at 100%.
	- The time axis is at `<graph>.time`. See [Time axis](#time-axis).
	- A graph gets a row once `core/src/settings.shcl` has its `<name>.show`, `.width`, `.sample`, `.time`, and `.vertical` settings.
	- A box where `/proc/meminfo` can't be read never shows the memory graph.
	- CPU, memory, GPU memory, disk, temperature, and swap are on by default, and the rest are off. A graph is never shown on a box that doesn't have what it reads, such as swap, zswap or zram, a disk, a CPU sensor tukzmon knows, a GPU it can read, or a battery.
	- LAN and internet, at `net.split` under Misc on the General tab, splits network traffic into LAN and internet. It's `off` by default, or `sockets`. See [Data sources on Linux](#data-sources-on-linux). It grays out while the network graph is off, as the disk rows do.
	- Disk drives, at `disk.drives` under Misc too, sets which drives the disk graph counts. It's `all` by default, or `/proc/diskstats` names such as `sda nvme0n1`, split the same way as `graph.order`. A new pick takes effect at Apply and keeps the graph's history.
	- Scale default, at `graph.vertical` under Vertical axis on the General tab, sets how a value maps to a height on every graph. It's `linear` by default, or `log10` or `squared`. The window labels the last 2 with log and chi symbols. Each graph's row on the Graphs tab has its own Vertical scale, at `cpu.vertical`, `mem.vertical`, and so on, to the right of its time axis. Its Global default, `same`, follows Scale default. Every graph's is `same` by default except processes', which is `squared`, since the count stays near its top. It isn't part of the theme, so picking a theme leaves it alone. See [Drawing](#drawing).
		- Disk log scale, at `disk.log`, was the disk graph's alone. A file with it on loads with the disk graph's own Vertical scale at `log10`, and the next save drops the old line.
	- With every other graph off, CPU shows anyway, so the item always has some width, and its right-click menu can still be opened.
	- A hidden graph isn't read. Its history is kept, and shows a gap for the time it was hidden.
	- Dragging a row's gripper, or Up and Down on it, sets the order. It's saved at `graph.order`, which names the graphs first to last, left to right or top to bottom. The names are `cpu`, `mem`, `gpu`, `vram`, `net`, `swap`, `zswap`, `load`, `procs`, `disk`, `temp`, `battery`, and `self`, the same as their history section names. The default is `cpu mem procs gpu vram net disk temp swap zswap load self battery`, so the busiest graphs come first, processes follows memory, the GPU's 2 come next, zswap is beside swap, and the battery is last. A saved order from before a graph was added puts it last.
		- Spaces, commas, or a list such as `[mem, cpu]` all work. shcl 3 refuses a comma with a space after it outside quotes or brackets, so a hand edit of `order: mem, cpu` is dropped.
		- A name tukzmon doesn't know is skipped, but it stays at the end of `graph.order` after a drag, so a file from a newer tukzmon keeps it. A graph the order doesn't name goes at the end, in the order tukzmon lists its graphs, so that way a graph added later, such as network, shows up last in a saved order.
		- A hidden graph keeps its place for when it's shown again.
		- Tab follows the order, through the graph list's rows and the Colors sections, from the moment a graph is moved.
	- The row's revert arrow puts its checkbox, width, sample rate, time axis, and vertical scale back. The order doesn't have an arrow, since dragging a graph back undoes a move.

- The drawing area has a window of its own, so it has to take button events and be an action widget, or a right-click never opens the panel's menu.

- The plugin watches the settings file, and reads it again when its modified time or size changes. That's how a save in the settings window shows up, at once rather than at the next graph's read, which can be a minute away. Each timer tick checks it too, in case the watch couldn't be set up. When the settings file is a link, as stow or home-manager make, the file at the end of the link is watched too, since a save writes there. A link pointed somewhere else later shows at once, but saves to its new file wait for the next graph read until the item starts again.

- Each graph reads at its own rate, on one timer. A graph reads on whole multiples of its rate, counted on one clock every graph shares, so graphs whose rates divide each other read on the same tick and the panel draws once for them. The timer is one-shot, set again each tick for the next graph due, so a mix of rates doesn't wake the panel any more than it has to. `Graph::tick` in `core/src/lib.rs` has the beats.
	- A read that would come less than half its rate after the one before is skipped, such as right after the rate changes. A very short span is mostly noise.
	- The settings window's graph list reads its graphs the same way.

- The tip belongs to the drawing area, through `query-tooltip`, so it can say what's under the pointer. GTK shows a tip once the pointer has been still for 500 ms, and asking again restarts that wait. So the timer asks again only after the pointer has been still for a second, which keeps a still pointer's time current.

- A `.desktop` file tells the panel where the plugin is.
	- XFCE 4.20 pairs each data dir with a lib dir under the same prefix. It pairs `/usr/share` with the system lib dir, each `XDG_DATA_DIRS` entry `<p>/share` with `<p>/lib`, and `~/.local/share` with `~/.local/lib/<multiarch>`, such as `~/.local/lib/x86_64-linux-gnu` on Debian. It reads the `.desktop` file from `xfce4/panel/plugins` under the data dir, and the library from `xfce4/panel/plugins` under the lib dir.
	- So a build for one user doesn't need root. Debian's panel 4.20.7 finds, loads, and embeds the plugin with only `~/.local/share/xfce4/panel/plugins/tukzmon.desktop` and `~/.local/lib/x86_64-linux-gnu/xfce4/panel/plugins/libtukzmon.so`.
	- `utility/dev-install.bash` copies the `.desktop` file to `~/.local/share/xfce4/panel/plugins`, and the library and `tukzmon-settings` to `~/.local/lib/<multiarch>/xfce4/panel/plugins`, and then restarts the panel when the library or the `.desktop` file changed. The plugin looks up `tukzmon-settings` each time Properties opens, so a new `tukzmon-settings` alone doesn't need a restart. The script takes `<multiarch>` from the panel library's own lib dir.
	- The pipeline's Dogfood step also copies the library, `tukzmon-settings`, and the `.desktop` file to `app/linux/tukzmon/` in the synced exec folder. `build.txt` goes beside them, with the version line and a sha256 sum per file. The step copies `utility/dogfood_tukzmon.bash` to `util/linux/bash/` there as `dogfood_tukzmon`, which installs that copy to the same user folders and restarts the panel by the same rule. `dogfood_tukzmon` does nothing when the installed files are already the same. It refuses a copy whose sums don't match yet, since the sync can bring the files in any order.
	- A user folder is read before the system ones, so a user copy wins over a system one of the same module.
	- `install.bash` puts a release in the same user folders, from the release's own `.deb` or `.rpm`, and hands a system install to apt-get, dnf, zypper, or yum.
		- A user install refuses a panel older than 4.20, since the user folders came in 4.19.4, and 4.18 doesn't read them. It also refuses when `ldd` says the system lacks a symbol version the build needs, such as `GLIBC_2.39` on Debian 12, since the panel can't load the plugin then. A missing library is only noted, since it can be installed after. A system install checks neither. The packages' depends name a glibc version, but not a panel version.

- The plugin runs `tukzmon-settings` from beside its own library when there's one, else from PATH. The `.deb` and `.rpm` put the program in `/usr/bin`, with a link to it beside the library, so the plugin runs the package's own build rather than an older one earlier on PATH. `cicd/packaging/nfpm.yaml` has the paths, and the Packages step checks where the link goes.
	- There's a `.deb` and an `.rpm` for each of x86_64 and arm64, named with `linux-x86_64` and `linux-arm64`, and one sha256 sums file for all 4. The arm64 build is cross-compiled in the build image, against Debian's arm64 Qt and GTK. In the image, the arm64 panel library is unpacked rather than installed, since its package isn't multiarch and apt would remove the amd64 one to install it.
	- The arm64 box step installs the arm64 `.deb` on an arm64 Debian test box with apt. There a panel on a private Xvfb has to load the plugin and keep running, and `tukzmon-settings --snapshot` has to save its pictures. Then the step purges every package the install added, and the box's package list has to match the one from before. `cicd/utility/arm64-box.bash` does the checks. It runs under the wrap of the script that `VM_STATE` names, which takes the box in the host lock and puts a VM back the way it found it. With no `VM_STATE`, or a box that doesn't answer, the step is a SKIP. `cicd/config.bash` names the box.

- The Nix package is for tukzedo-linux's NixOS edition. `flake.nix` has it, an overlay, and a NixOS module, `programs.tukzmon.enable`. `nix/package.nix` builds it.
	- XFCE 4.20 built with its own prefix, as Nix builds it, pairs each `XDG_DATA_DIRS` entry `<p>/share` with `<p>/lib`. It reads `.desktop` files from `<p>/share/xfce4/panel/plugins`, and the library from `<p>/lib/xfce4/panel/plugins`. So the package puts them there, and NixOS links both into `/run/current-system/sw`. Its XFCE desktop module does that already, and the tukzmon module does it too, for a panel run under some other desktop.
	- The plugin links its libraries by soname, which Nix's linker wrapper doesn't add an rpath for, so the package passes the rpath itself.
	- A link to `tukzmon-settings` is beside the library, so the plugin runs the one from its own package rather than whatever is first on PATH.
	- The build number is the flake's commit time, since Nix's default `SOURCE_DATE_EPOCH` is 1980.
	- `cicd/cicd.bash --long`, or its `nix` area, builds the package in a nixos/nix container, then has nixpkgs' xfce4-panel load and embed the plugin from a NixOS system with the module. `cicd/nix/check.bash` is the check. Its store is a docker volume kept between runs, since the first build fetches about 5 GB. The check is left out of the other runs for that reason.

- If Rust can't be used for some reason, the fallback is the whole plugin in C, built against the panel's headers.

### Settings window

- Settings are a separate program, `tukzmon-settings`, so every panel and platform shares one window. A panel only has to start it with `--config FILE`.

- Qt 6 Widgets was chosen over Qt Quick, because Widgets is the lightest Qt that's cross-platform and maintained, and Qt Quick would add QML and a scene graph to what's still a form. Rust calls it through the [cxx](https://cxx.rs) crate, and `settings/src/qt.cpp` only builds widgets and copies state onto them. The model, the rules, and the file are all in Rust.

- Qt doesn't need a file format of its own for this, so settings stay in shcl, under `~/.config/tukzmon/`.
	- Each panel item has its own file, `plugin-<id>.shcl` by the panel's unique id, named like its history file. Its Properties opens that file, so 2 items on a panel can show different graphs.
	- `tukzmon.shcl` is the shared file. An item without a file of its own yet starts from a copy of it, so a panel set up before items had their own keeps its look. An item never changes the shared file. `tukzmon-settings` without `--config` edits it, which sets what a new item starts from.
	- Without a shared file either, a new item starts at the defaults, and it doesn't write a file until a save.
	- A file that's there but can't be read, such as one without read permission, isn't taken for a missing one. `tukzmon-settings` says so in a message box and on stderr, and quits without changing anything, rather than opening at the defaults for a save to write over it.
	- With no display for Qt to open, `tukzmon-settings` prints Qt's message and quits with 1 rather than aborting with a core dump, whether it was opening the window or a message box.
	- Removing an item from the panel deletes its file and its history file, as the panel's Remove dialog warns. It also closes the item's Properties window, even one opened before a panel restart, which is found by its `--config` in `/proc`. So a later item that's given the same id starts from the shared file, without any history.
		- The panel can also drop an item without telling it, such as Remove after the item crashed twice, or yes to "could not be loaded". Then its files stay. But the panel deletes its own `xfce4/panel/tukzmon-<id>.rc` when it makes a new item on an id. So each item writes that file at start, and then a `plugin-<id>.mark` beside its settings file. An item that finds the mark but not the panel's file deletes the old settings and history files before it starts. An item from before the marks has neither, and keeps its files.
	- Properties doesn't start a second window when the item's window is open already. It sends that window SIGUSR1, and the window un-minimizes, raises, and activates itself.
		- On X11 the window also asks the window manager to bring it up, the way a task list does, so one on another workspace comes up too.
		- A window from an older build doesn't catch SIGUSR1, so it's left alone, since the signal would end it. The tip says it's open instead. The tip says so on Wayland too, where the compositor may not let the window come forward.
		- A window that can't start, or quits with an error, is named in the tip and in the journal until the next window opens or one closes cleanly. Cancel, Esc, and the close button quit with 0, as OK does, since closing without saving isn't a failure.

- The window follows SilkTerm's settings dialog, on top of knobs:
	- There are tabs down the left, groups with a rule under the title, and a sub-group stepped in under the switch it depends on. A row is grayed while that switch is off, but its revert arrow still works.
		- A grayed row's tip starts with the reason, then a blank line, then its usual tip, as "Turn on Keep across restarts to use this." The switch is named by its label, with its tab when it's on another one, as "Turn on Disk, on the Graphs tab, to use this." When 2 switches in a chain are off, the tip names the top one, since it has to go on first. A row grayed by a remote session gives that reason in the same place. The tip goes back to the usual one once the switch is on.
	- Every row has a revert arrow, which is live when the value isn't its default.
		- On General, Outline, and the theme's Name line, a control that doesn't span the width has its arrow right after it. That's a checkbox, dropdown, number box, or color. A slider or text box has its arrow at the right edge, lined up with the others. The theme's arrow follows the Name dropdown, since it resets only the theme pick, and Tab goes from the dropdown to it before the buttons. The graph list keeps a column of arrows, since every row has the same cells.
	- The buttons are Cancel, Apply, and OK, with Cancel set a little apart. Enter is OK and Esc is Cancel, even from inside a field. Enter on a focused button presses that button. Alt+C is Cancel, Alt+A is Apply, and Alt+O is OK. The color picker has Alt+C and Alt+O for its own Cancel and OK. No other control in the window or the picker uses those keys.
		- Apply turns on as soon as a box is typed in, before it's left. Apply and OK take what's typed, and so does Alt+A, which leaves the focus where it was.
		- A value put back to its default is no change, so Apply goes off again, and the file gets no line for it. A line that only names a default, as builds before 2026-11-09 wrote one, is left out at the next save, so the setting follows a later change to the default. Theme colors and the theme pick are the exception, since Custom's colors are a set and the file is read by its pick.
		- When a theme color is put back to the theme's own value, by its revert arrow, by typing, or in the picker, it isn't a change on the theme either. Its "*" goes away, and Apply goes off when nothing else was changed.
	- A question that can't be undone, such as Delete theme or Reset history, starts on No, so Enter on it doesn't change anything.
	- An empty checkbox or radio button gets an edge in the text color, a little faded, over what the style draws. Some dark themes draw that edge so close to the window color that it almost vanishes.
	- Every button with text has at least 12 px across and 8 px over and under, from its text to the inside of its frame, in the window and in its message boxes. The style may give more. So every button is one height, the bottom ones included.
	- A slider's range can be shorter than what its number box takes. The box takes any sane value, and `slider_range` in `core/src/settings.shcl` sets how far the slider goes.
		- A click anywhere on a slider but its handle puts the handle there, and holding the button down drags it from there. A press on the handle drags it from where it was taken, so a grab doesn't nudge it onto the next detent.
		- A slider is as tall as the number box beside it, and its handle is as tall as the slider.
	- The selected tab is a tint of the theme's highlight under the normal text color, so it reads in a dark theme too.
	- Themes has rows of its own and sub-tabs under it, and its rows stay on top of whichever sub-tab is picked. The sub-tabs are listed under it in the tab list, stepped in, and picking Themes itself shows the sub-tab it last showed in this window, or the first one the first time. The sub-tab shown and Themes over it are both lit, the one picked in the full tint and the other dimmer, so Themes stays lit while any of its sub-tabs is picked. Ctrl+Tab and Ctrl+Shift+Tab go page by page, as a tab bar does, and so do Ctrl+PgDn and Ctrl+PgUp. Themes itself isn't a stop, since it only shows one of its sub-tabs.
		- Themes has the Name dropdown with Save, Save as, Rename, Delete, and Randomize, over 2 sub-tabs. Colors has every graph's colors, and Outline has the margins and the colors that graphs share. Like every other change, the theme buttons take effect at Apply.
		- Colors has a section per graph, under the graph's name, in the graph order. A section moves when its graph is moved in the graph list, before Apply. Its mode and main colors are on the left, and its Background on the right. The mode is on its own line, and Background starts level with what the mode shows under it, such as From the bottom up or By height. Each revert arrow is right after the box it resets, and the mode's after its last choice. The page scrolls in the height the other tabs set, so it never makes the window taller.
		- `graph: name` on a heading in `core/src/settings.shcl` starts that graph's section, and `beside: true` on a heading puts it and the rest of its section on the right. Both keys are tukzmon's own, and knobs ignores them.
	- `shown_as` and `shown_when` in `core/src/settings.shcl` are tukzmon's keys too. `shown_as: radio` draws a dropdown as radio buttons, and `shown_when: "id = key"` shows a row only while that dropdown is on that key. knobs' gates only take a checkbox.
		- `same_line: true` is tukzmon's too. It puts a row to the right of the row above it, on that row's line, as Hours and Minutes beside Days. A row after it with `same_line: true` too goes on the same line. `line_label: text` on the first row of such a line puts that text in the label column, such as "Max age in". The row's own label, such as Days, then goes next to its box. The line's label grays and hides with the first row. A screen reader gets both, as "Max age in Days".
	- Tab goes the way the window reads, left to right and then down. It starts at the search box and its results while they show, then goes to the tab list, the page, Reset history, Cancel, Apply, and OK. Each revert arrow comes right after its box, on a line of several boxes too, and it's a stop only while it's live. On Colors each section goes in the graph order, with its mode first, then its left column down, then its right column, since the 2 columns are separate lists. The order is set from the layout once the window is built, and again after a section or a graph list row moves. The page itself isn't a stop.
	- A click that puts the focus in a text or number box selects all its text, as Tab does, so what's typed next replaces it. The text is selected when the button is released, so a click that drags over part of the text keeps that part selected. A click in a box that has the focus already places the caret. The search box, the hex boxes, and the color picker's boxes do this too.
	- The wheel over a slider, a number box, or a dropdown scrolls the page and never changes the value, whether it has the focus or not. The wheel doesn't give these the focus either. The color picker's boxes are left as Qt has them, since the picker has no page to scroll and the wheel is a quick way to nudge a color there.
	- A window opened within 1 minute of the last one's close goes back to the same tab, the sub-tab it showed, and its page's scroll. The window is a program of its own, so its place is kept in `$XDG_STATE_HOME/tukzmon/settings-window.shcl`, by default `~/.local/state/tukzmon/`, with the tab paths, the scroll, and the close time. A relative `XDG_STATE_HOME` is ignored, as the XDG spec says, and with no absolute `HOME` either the file isn't kept. Search results showing at the close don't count, and the tab under them is kept. A file over a minute old, from a later time, or one that can't be read is ignored. `--snapshot` neither reads nor writes it. The code is in `settings/src/reopen.rs`.
	- The window opens as wide as its widest tab needs, so the graph list's dropdowns aren't squeezed.
	- The window opens as tall as its tallest tab needs, Colors left out, and never taller than the screen less its panels, with the title bar and border included. The window manager's frame isn't known until the window is up, so the window's size is cut by the frame at its first move after that, and the window is kept on screen.
	- The tabs are General, Graphs, and Themes. Graphs is a list with a row per graph rather than a row per setting. See [XFCE plugin](#xfce-plugin). General has what every graph shares. Its groups are Size, with Width px default and Border px, then Time axis, Vertical axis, Timespan, and Misc. Max age in days is under Keep across restarts, shown as "Max age in" with Days, Hours, and Minutes boxes after it, on one line.
	- A search box is above the page, beside the tab list, and stays put as the page scrolls. It has the focus when the window opens, and Ctrl+F goes back to it with its text selected. While it has text, a list of results takes the page's place, and the window keeps its size.
		- It finds tab titles, headings, labels, the label of a line of boxes, and the words in a row's `aliases:`. A label find comes first, then an alias find, then a loose one. Within each, a whole match comes before a match at the start, then one at a word's start, then a match inside a word. Then tabs come before headings, and headings before rows. A loose find is the letters in order, or a word a typo or 2 off, and it needs at least 3 letters.
		- A row that isn't shown, by `shown_when` or by this build, isn't found. A heading that only repeats its tab's title isn't listed, and its aliases count for the tab.
		- Each result is its path from the tab down, as Themes, Colors, CPU, Low, with a small triangle between the parts. The matched letters are bold, a bit bigger, and in the selection color. An alias that found a row follows its label in parentheses. With nothing found, the list says "No setting matches".
		- Up and Down in the box move through the results, and the pointer picks the one under it. Enter or a click opens the result's tab, scrolls its row into view, puts the keyboard on its control, and tints the row in the selection color, which fades out over 1.5 s. The box is emptied too.
		- Esc empties the box, and only an Esc in an empty box cancels. Picking a tab in the tab list empties it too.
		- `aliases: "a, b"` on a row in `core/src/settings.shcl` is tukzmon's key. It's quoted, since shcl reads a bare value with a comma as a list. The matching is in `settings/src/search.rs`, which doesn't need Qt.
	- The page that scrolls and the tab list are set in, a shade darker than the rest of the window. So the page reads apart from what stays put, which is the theme's Name row over the Themes sub-tabs and the buttons at the bottom. No rule is drawn between them, since the shade marks the edge. Both shades are worked out from the theme's window and text colors.
	- A color chip opens a picker, and the hex value can be typed beside it. The picker is SilkTerm's rather than the toolkit's. It has a saturation and brightness square, a hue strip, and boxes for red, green, blue, brightness, saturation, and hex. The row behind it follows every change, and Cancel puts back all of it, the theme's "*" included. The color model is in `settings/src/pick.rs`.
	- A screen reader names each control by its row's label, with the graph's name in front on Colors, as "CPU Low". A revert arrow is "Revert" and that name, a color chip "Pick a color for" it, and the color picker's title is the name too. In the graph list each control names its graph. A row's label is its control's buddy, since Qt on Linux names a dropdown by its text and finds its label that way. The search box is "Search", and its list "Search results".
	- A tip is broken into lines of at most 70 characters, the width GTK wraps its own tips at, so the panel's and the window's read alike. Qt would show a plain tip as one line.
	- The file gets only what was changed in the window, applied to the file as it is at save time, so a hand edit that was made meanwhile isn't lost.
	- A line the window can't read, or a setting it doesn't know, such as one an older build wrote, is dropped at the next save rather than refused, since most users never edit the file by hand.
	- Every file is read by shcl 3 rules, with or without a Format line. tukzmon doesn't read or convert a file written for shcl 2, since there aren't any in use. Every save writes the Format line under the header, so a later format change can tell the version.
	- Comments a hand edit put in the file stay, as long as the line or section they're on does. A changed value keeps its line's comment. The new values are set on the file as shcl loaded it, and if that wouldn't read back as the values meant, the file is written plain, without the comments.
	- The table below shows what Apply does with a change made elsewhere, in another window or by hand, while the window was open. The theme pick and the "*" colors changed on top of it go together, since a "*" color means nothing on another theme.

	| Made elsewhere                        | Changed here                                       | At Apply
	| :---                                  | :---                                               | :---
	| Anything                              | Something else, outside the theme                  | The file's stays, and this window's goes on top.
	| A setting                             | The same setting                                   | This window's.
	| The theme pick, or a "*" color        | Nothing on the theme                               | The file's pick and its "*" colors stay.
	| A "*" color on the theme picked here  | Another "*" color, on the same theme               | Both.
	| A "*" color on the theme picked here  | A "*" color put back, on the same theme            | The other's stays, and this window's goes back.
	| The theme pick                        | The pick, a "*" color, or a Custom color on Custom | This window's pick, with its own "*" colors. The other's "*" colors go, as a pick drops them.
	| A Custom color                        | Another Custom color                               | Both, whichever theme is picked.
	| A saved theme's name or a color in it | Another of its name and colors                     | Both. Each name and color is the last save's.
	| A new saved theme                     | A new one with the same name or key                | Both. This window's moves to "Name 2".
	| A saved theme deleted                 | Changed, or picked here and changed on             | It comes back as this window has it.
	| A saved theme deleted                 | Nothing on it                                      | It stays deleted.

- Reset history is on the left of the bottom strip, under the pages, and starts every graph over at once, in the window and in every panel item. It also deletes every panel item's saved history, whether its Keep across restarts is on or off. When any saved history file exists, it asks first. It's an action rather than a setting, so it doesn't wait for Apply, and Cancel doesn't take it back.
	- It deletes every `plugin-<id>.hist` in the history folder, so an item that isn't running doesn't bring old history back. Then it writes a file named `reset` there.
	- A running item watches that file, as it does the settings file, and checks its modified time at each sample too. It drops what it has in memory. When history is kept, the item deletes its own file again, since it may have saved in between.
	- A running item with Keep across restarts off leaves its file alone, as Off always does, since it hasn't saved anything in between.

### Theme

- Graph colors are meant to start from the panel theme, which is the GTK style context on XFCE and the Qt palette on LXQt. That's how the graphs pick up a tukzedo personality's theme. For now the defaults are a hand-picked set instead, which started as a customized multiload-ng setup.

- Each color can be overridden in the settings window.

- Every color and each graph's mode are in one knobs preset group named `theme`. It's picked with the Name dropdown on the Themes tab, at `theme.name`. The built-in themes in `core/src/settings.shcl` are Default, Primary, Pastel, Neon, Earth, Fire, Terminal, Vintage, and Frost.
	- Every graph is colored by one theme, so a graph doesn't pick its own. A theme has a value for every graph's colors and mode, and picking one changes every section.
	- A theme's name sets a mood rather than one color for every graph. Each graph has a lead color of its own in every theme but the one-color ones, so graphs side by side are told apart. A graph's quiet series and its gradient's Low are its hue, muted. Each graph's border and background are neutral, or lean to the theme's mood.
	- A graph's lead is the color it reads as from across the room. That's its main series in Detailed, such as user for CPU or received for the network, or its Medium in Gradient.
		- In every built-in but the one-color ones, any 2 graphs' leads are 10 or more apart as CIEDE2000, except for one pair in Default, below. In every built-in, every lead is 10 or more from I/O wait and system, and the 2 are 10 or more apart. At 10 or more, 2 colors read apart at a glance.
		- Hue angle alone doesn't do it. An equal step in hue looks far smaller among the greens than among the blues, and 13 graphs share what's left of the circle off red and orange. So leads also differ by lightness and saturation.
		- The measure is in `core/src/color.rs`, checked against the test pairs Sharma, Wu, and Dalal published with the formula. Randomize uses the same one.
	- I/O wait and system stay red and orange in every theme but Default, so trouble reads the same whichever is picked. No graph's own hue is red or orange, except in Fire, Earth, and Vintage, where they're warm but not the alarms', and in Default.
	- Default is that hand-picked set, which is the earlier multiload-ng colors with the changes made to them since. Where those break a rule the other built-ins keep, Default follows the colors picked.
		- System is purple, `#693d91`, and the battery's on battery is copper, `#c46e43`, rather than system's color.
		- GPU, GPU memory, swap, zswap, load, and temperature are drawn as gradients. Load's is dark red, and temperature's runs from light teal through a dull yellow to red.
		- Swap's and zswap's gradients run through the colors picked for them in Detailed, amber `#a45f00` and green `#4a8e54`, and temperature's normal is its Medium. So a graph switched to the other mode keeps its color.
		- The network's local and sent, and the disk's written, are colors of their own rather than shades of the lead.
		- The border and the top are gray, `#595959` and `#313131`, and the hover line is blue, `#000fff`.
		- The network's LAN sent and LAN received are pink and green, `#ff6bf1` and `#84ff7b`, rather than steps between its Low, Medium, and High.
		- Programs on the memory graph moved from `#ffff80` to `#ffffb8`, the least change that reads apart from temperature's yellow and processes' yellow.
		- Temperature's Medium and processes' Yours are both picked, and under 10 apart. They stay as picked, the one pair of leads under 10 in Default.
	- Terminal, Vintage, and Frost are one-color themes, like a green phosphor screen, an amber one, and pale ice. Every graph has the same colors in them, so graphs are told apart by place and by the gap between them, as on a one-color multiload-ng setup.
		- There's no way to space 13 graphs 10 apart by lightness alone, so these themes are let off the check on leads. A theme whose graphs all lead with one color is one of them, and only that lets a theme off.
		- I/O wait and system stay red and orange, 10 or more from the lead and from each other, so trouble still reads. Each graph's own colors are 10 or more apart, and from the top.
	- Each color row's default is Default's color, so Custom starts from it. A test checks they match.
	- A color changed on a theme is kept apart from it, and the dropdown says "Name *", the way SilkTerm's does. Picking another theme drops those changes.
	- knobs reads a color line at its own path as the Custom set. A file with colors and no theme line reads as Custom, so a hand edit or an older file isn't hidden under Default. A save names the theme whenever Custom colors are stored, even Default, or the file would read back as Custom.

- Each graph's section starts with its mode, Detailed or Gradient, at `<graph>.mode`, such as `cpu.mode`.
	- Detailed stacks a color per series.
	- Gradient draws the column in one blend of Low, Medium, and High. A pixel takes the blend at its height in the plot, Low at the bottom, Medium halfway, and High at the top, so a busier column goes further up the ramp and the colors stay put as it grows. The column's height is the same as the stack's.
	- Only the rows for the mode picked are shown. A mode changed by hand is a change on the theme, like a color.
	- Fire is a Gradient theme, and each graph burns a flame of its own. CPU is dim red, yellow-white, then light blue, like a hot flame. Memory is a violet flame, swap a blue gas flame, the network a pink lithium one, zswap a cyan one, load a yellow-green barium one, the disk an indigo one, temperature a lilac potassium one, the battery a green copper one, tukzmon a bright green boron one, the GPU a sky blue one, GPU memory a cornflower one, and processes a pale salmon calcium one. The other built-ins are Detailed, except for Default's gradients above. In them each graph's gradient runs from its muted color through its own lead to a pale tint of it.

- Each graph's section on Colors has a color per series, plus its own Low, Medium, and High for Gradient. The ids are under `<graph>.colors.`, such as `mem.colors.user` and `mem.colors.low`.

	| Section     | Series, by id                                                                                     | Default's
	| :---        | :---                                                                                              | :---
	| CPU         | I/O wait `iowait`, System `system`, User `user`, Nice `nice`                                      | System purple `#693d91`
	| Memory      | Programs `user`, Buffers `buffers`, Cache `cache`                                                 | Programs `#ffffb8`, and multiload-ng's buffers `#804080` and cache `#408060`
	| Swap        | In use `used`                                                                                     | Amber `#a45f00`, as a gradient
	| Network     | Local `local`, LAN sent `lan_sent`, LAN received `lan_received`, Sent `sent`, Received `received` | Received light blue `#6ad4ff`, local yellow `#ffed00`, sent light red `#ff7777`
	| Load        | Load `load`                                                                                       | Dark red, `#553030`, `#924444`, and `#eb4a4a`, as a gradient
	| Disk        | Written `write`, Read `read`                                                                      | Read light blue `#6bb3ff`, written red `#c60000`
	| Temperature | Normal `normal`, Critical `critical`                                                              | Teal `#60dae2` through yellow `#d9da62` to red, as a gradient
	| Zswap       | In use `used`                                                                                     | Green `#4a8e54`, as a gradient
	| Battery     | Plugged in `charging`, On battery `discharging`, Critical `critical`                              | Plugged in lavender `#b080ff`
	| tukzmon     | CPU use `used`                                                                                    | `#00ccb8`
	| Processes   | System `system`, Other users `users`, Yours `me`                                                  | Gray `#707070`, blue `#6bc9ff`, and yellow `#fff02a`
	| GPU         | Busy `busy`                                                                                       | Blue `#3b6fd9`, as a gradient
	| GPU memory  | In use `used`                                                                                     | Violet `#843bd9`, as a gradient

	- In the built-ins other than Default, memory's programs take its own hue, cache is that hue muted, and buffers are a muted color a step round from it.
	- multiload-ng's memory border and background aren't Default's, so every graph keeps one look there. They can be set in the Memory section.
	- Every built-in gives swap and zswap each a hue and gradient of its own.
	- The network's received is its own hue, local is that hue muted, the same as Low, and sent is a pale tint of it, the same as High. With the split on, sent and received are the internet's. In the built-ins other than Default, LAN received is between Low and Medium, and LAN sent between Medium and High. Each is moved as little as it takes to read 10 or more from the other 4.
	- The disk's read is its own hue, and written is a pale tint of it, the same as High.
	- Temperature's normal is a hue of its own, and critical is the theme's I/O wait color, so going over reads as an alarm.
	- In every built-in, the battery's plugged in is a hue of its own, and critical is the theme's I/O wait color. On battery is the theme's system color, except in Default, so it reads as a warning. The gradient is the battery's own.
	- Processes stack System, Other users, and Yours from the bottom. Yours is the lead, and System is its Low, as memory's cache is.
	- The one-color themes give GPU and GPU memory tukzmon's color, as they give every graph.

- Each graph's section has its Background on the right, with Border, Top, and Bottom, at `cpu.colors.border`, `.top`, and `.bottom` for the CPU graph, and the same under each graph's own section. They're in the `theme` group, so each theme gives every graph its own. The plot blends from Top down to Bottom, inside the border.
	- In every built-in, every graph has the border and background the theme used to give all of them, so a built-in looks as it did.
	- The Outline sub-tab has one Border, Top, and Bottom too, at `graph.overrides.colors.border`, `.top`, and `.bottom`. The One border for every graph checkbox, at `graph.overrides.border`, puts its Border over every graph's own. The One background for every graph checkbox, at `graph.overrides.background`, does the same for Top and Bottom. Both are on in Default and off in the other built-ins, and in the `theme` group, so a theme sets them and a saved one keeps them.
		- Their colors are grayed while the box over them is off, since they draw nothing then. Picking one of them ticks its box.
		- Randomize rolls the colors and leaves the 2 boxes as they were.
	- A file or a saved theme from before each graph had its own colors may have set the shared ones. Then every graph that doesn't have its own gets the shared ones, so the file keeps its look. The next save writes them per graph.
		- A file from then is recognized by the old paths, `graph.colors.border`, `.top`, and `.bottom`, and a load moves them to the new ones. A save leaves out a graph's colors when they're its theme's, so a missing one can't tell an old file from a new one. A saved theme is written whole, so a missing one there does.

- Saved themes are kept whole in the config file, under `themes.<key>`, with a `name` and every color and mode by its setting id, laid out the same way as a built-in in settings.shcl. The dropdown lists them after the built-ins, and before Custom.
	- They join the `theme` group as presets on a copy of the spec, through knobs' `Spec::finish`. The plugin reads them the same way, so knobs is unchanged.
	- The key comes from the name when the theme is made, and stays through a rename. A key that is a built-in's is left out, and a color line that can't be read is dropped at the next save, like any other. A missing color is Default's.
	- Save puts the "*" changes into the saved theme in force. Save as makes a new theme from the colors showing and picks it. Delete picks Default. Built-in themes can't be saved over, renamed or deleted, and themes never share a name.
	- A save writes every saved theme. A theme this window didn't touch is written as the file has it, so a theme added by hand meanwhile isn't lost. One it changed gets only the name and colors changed here, so another window's edits to it stay.
	- A theme made in this window whose key or name another window saved meanwhile moves to a free one at save, such as "Mine 2" at `mine_2`, and stays picked. So both are kept.

- The margins, on the Outline sub-tab at `graph.margins.top_bottom` and `.left_right`, are in the `theme` group, so a theme sets them, and a saved one keeps them. Every built-in has 2 and 2. Randomize leaves them as they are, since a roll only changes colors. In a saved theme they're written as numbers, the override boxes as `true` or `false`, and the rest as text.

- Transparent, on the Outline sub-tab at `graph.transparent`, leaves out every graph's Top and Bottom colors so the panel shows through, overrides or not. It's one setting for every theme, outside the `theme` group, so a theme pick, a roll, or Save as doesn't touch it. The border, the series, and the hover line stay opaque. Pixels are premultiplied, so a row a column only half fills is half clear.

- Randomize rolls colors for every graph and sets them as changes on the theme in force, so the dropdown says "Name *". Save as keeps a roll, and picking a theme drops it. The rules are in `settings/src/dice.rs`.
	- Each graph leads with a hue of its own, the user share for CPU, at any hue from yellow-green round to magenta, which keeps it off red and orange. The 13 lead hues are at least 15 degrees apart, in a random order. A graph's quiet colors and its gradient's Low are its hue muted, or one up to 30 degrees from it. Each graph's border and background are its lead hue or its quiet one, darker and grayer, and the Outline sub-tab's are CPU's. The top is dark, at about 15% brightness, so a quiet color shows on a background of its own hue.
	- I/O wait stays red and system orange, as in the built-ins, since those are the ones to watch. The 2 are 10 or more apart, and a roll where they aren't is drawn again. Every color softens together, from as bright as Primary to as pale as Pastel.
	- Every graph leads at one saturation and brightness, so a roll reads as one set.
		- Where 2 leads would still look alike, or a lead would look like I/O wait or system, one of them steps darker or paler until every 2 are 10 or more apart, as in the built-ins. When a set of hues can't get there, another set is drawn. CPU's lead never steps, since the rest fit round it.
		- The draws come from the seed, so one seed always gives the same roll.
	- The network's LAN received is between its quiet color and its lead, and LAN sent between its lead and tint, both on the buffers' side of the lead. Each steps in hue, saturation, and brightness till it's 11 or more from the network's other colors. Without that, about a third of rolls had a pair under 10.
	- A roll is always Detailed. Each graph's gradient runs from its quiet color through its lead to a pale tint, like the built-ins', so it's ready if Gradient is picked. A roll sets the hover line black.
	- Buffers has a role of its own. It's muted like cache, but on the other side of the lead hue and at least 30 degrees from cache, so that way the 2 are told apart.

## Panels and trays

A tray icon mostly can't be wide, but a panel plugin can.

| Host                        | Wide graph | How
| :---                        | :---       | :---
| XFCE panel                  | Yes        | Native plugin, any width.
| LXQt panel                  | Yes        | Native plugin in C++ and Qt.
| KDE Plasma                  | Yes        | A plasmoid in QML, with a C++ part that calls the library.
| GNOME Shell                 | Yes        | An extension in JavaScript. It can't load the library, so it reads from a small helper process.
| Cinnamon                    | Yes        | An applet in JavaScript, with the same helper as GNOME.
| MATE                        | Yes        | An applet in C.
| Budgie                      | Yes        | An applet in C or Vala.
| Wayfire panel               | Yes        | A widget in C++.
| Waybar                      | Yes        | A CFFI module in C.
| Tray icons on Linux and BSD | Mostly no  | StatusNotifierItem hosts put each icon in a square slot. Some show a short text label beside it, which fits a number but not a graph.
| Windows 11 tray             | No         | Small square icons only. Windows 11 dropped taskbar toolbars, so a wide graph has to be a small window placed over the taskbar.
| macOS menu bar              | Yes        | A status item can be any length.

On panels without a native plugin, the plan is a tray icon with one small graph, where a click opens a full window.

## Data sources on Linux

| Graph       | Source
| :---        | :---
| CPU         | `/proc/stat`. The I/O wait, system, user, and nice columns.
| Memory      | `/proc/meminfo`. User is total minus free, buffers, and cache. Cache is `Cached` plus `SReclaimable`, as `free` counts it and as multiload-ng does with `graph-mem-procps-compliant` on. Slab that can't be reclaimed is in user. Where ZFS is loaded, cache also takes in the ARC's `size` over its `c_min` from `/proc/spl/kstat/zfs/arcstats`, as htop counts it, since `Cached` leaves the ARC out and the ARC won't shrink below `c_min`.
| Network     | `/proc/net/dev`, in bytes per second. Local is what the loopback device, `lo`, received, since it receives all it sends. Sent and received add up the interfaces on hardware, the ones with a `device` link in `/sys/class/net`. Bridges, VPN tunnels, and VM and container links are left out, since their traffic either crosses a hardware one too or never leaves the box. Counting them made a VM's download show about 80 times over. A box with no hardware interface, such as a container, counts every one but `lo`. A counted interface coming or going, or a counter that went down, makes that sample a gap.
| Swap        | `/proc/meminfo`. Used is `SwapTotal` less `SwapFree`, against `SwapTotal`. A box without swap at start doesn't get a Swap graph, and swap turned off later is a gap.
| Zswap       | `Zswap` and `Zswapped` in `/proc/meminfo`, on kernels new enough to have them. Used is the pool, `Zswap`, against the cap zswap stops taking pages at, `max_pool_percent` of `MemTotal`. The ratio is `Zswapped / Zswap`. `/sys/kernel/debug/zswap` needs root, so it isn't used.
| Zram        | `/sys/block/zram*/mm_stat`, summed over every device there at start, when zswap is off. Used is `orig_data_size` against `disksize`, and the ratio is `orig_data_size / compr_data_size`. A box with neither, or with zram devices that don't have a size, doesn't get a Zswap graph.
| Load        | `/proc/loadavg`, its first column, the 1 minute load.
| Disk        | Each counted drive's `stat` under `/sys/class/block`, as 512 byte sectors read and written. All disks means each device with a `device` link under `/sys/block`. That leaves out partitions and what's stacked on a disk, such as LVM, LUKS, RAID, loop, and zram, so nothing is counted twice. A chosen list counts only the names on it, partitions too. The drives are listed again every 10 s, so one plugged in is counted from then. A counted drive coming or going, or a counter that went down, makes a gap.
| Temperature | `hwmon` under `/sys/class/hwmon`. It reads the CPU package sensor, which is `Package id` on `coretemp`, `Tdie` or else `Tctl` on `k10temp` and `zenpower`, and the first sensor on an Arm board's `cpu_thermal`, `cpu0_thermal`, or `soc_thermal`. With more than one socket it's the hottest. `temp*_crit` gives the critical level when the sensor has one, the lowest of them with more than one, or else it's 95 degrees C, Zen's own limit. A reading comes as 2 series that add up to it, normal up to that level and critical over it. Other drivers, such as `acpitz`, `nvme`, and the board's, aren't the CPU's, so a box without any of these doesn't get a Temperature graph.
| tukzmon     | The CPU time of tukzmon's own process, from `clock_gettime` on `CLOCK_PROCESS_CPUTIME_ID`, against the time between reads times the CPUs it can run on. It's one call, without a file to read. On X11 the process is the panel's wrapper, which runs only this plugin, and its main thread has nearly all of that time. On Wayland it's the whole panel, other plugins included, so the name in the tip is Panel and a line says so. In the settings window's graph list it's the window's own use, named Settings window.
| GPU         | The first GPU. On NVIDIA that's NVML, `libnvidia-ml.so.1`, which comes with the driver and is loaded at run time, so a box without it still starts. Busy is `nvmlDeviceGetUtilizationRates`' `gpu`, the share of the driver's last sample period that ran work. Without NVML it's the first `/sys/class/drm/card*` with amdgpu's `device/gpu_busy_percent`. Without either it's the first Intel card's time out of RC6, the sleep its graphics core drops into when it has nothing to run, against the time between reads. That's i915's `gt/gt0/rc6_residency_ms`, or `power/rc6_residency_ms` on a kernel older than 5.18, or xe's `device/tile0/gt0/gtidle/idle_residency_ms`. Intel's own busy share needs its perf counters, which need root, so on Intel the graph reads a little over the time its engines ran. A card with `power/rc6_enable` at 0 never sleeps, and would always read busy, so it's passed over. None of these needs root. NVML is open only while the GPU or GPU memory graph is shown. A busy read can wake a card the kernel has put to sleep, and a read each second can keep it awake. i915 and xe wake the card to read its RC6 count too. So an NVIDIA, amdgpu or Intel card that's asleep isn't read, and both graphs read 0. Once a card has read idle for 5 s, its readers stop asking long enough for it to fall asleep. An Intel card counts as idle under 2% awake, since each read keeps it up a moment. Work that starts while the card is still awake in that rest reads 0 until the rest is up, but work that wakes a sleeping card reads at once. AMD's memory counts don't wake anything, so the GPU memory graph reads them as usual. On a laptop with an NVIDIA GPU and another one, NVML's first device is the NVIDIA one, since NVML doesn't list any other kind.
| GPU memory  | The same card as the GPU graph. On NVIDIA it's `nvmlDeviceGetMemoryInfo_v2`'s used against its total, which leaves out what the driver keeps back, as `nvidia-smi` does. A driver older than 510 has only the first call, which counts that part as used. On AMD it's `device/mem_info_vram_used` against `mem_info_vram_total`. The tip gives both in GiB. A card that's been asleep since start doesn't have a total yet, so the tip gives only its share. An Intel card doesn't get a GPU memory graph, since an integrated card's memory is the system's, and nothing short of root says how much of it the GPU uses.
| Processes   | The numbered folders under `/proc`, one per process, kernel threads included, counted by the user each folder belongs to, which is the user the process runs as. That's one `stat` per process, as htop reads it, rather than a status file each. A read costs 1 to 2 ms on a busy desktop, nearly all of it in the kernel. So it reads every 5 s by default, at 500% of Sample ms default. User IDs under 1000, and `nobody`, are the system's. The user tukzmon runs as is yours, and anyone else is another user's. A process that turned off its core dumps, such as `ssh-agent`, shows as root's. With `/proc` mounted `hidepid`, other users' processes can't be seen, so they don't count.
| Battery     | `/sys/class/power_supply/BAT*`. A mouse's or a headset's battery has another name, so it isn't counted, and neither is a `BAT*` whose `type` isn't `Battery`, or one with `present` at 0. The charge is `energy_now / energy_full`, or else `charge_now / charge_full`, or else `capacity`. More than one battery adds up as one, or gives the mean of their shares when they count in different units. The charge goes in one series by state. It's discharging when any battery's `status` says so, and Full, `Not charging`, and `Unknown` count as charging. Critical is discharging with every battery's `capacity_level` at `Critical`, or at 4% or less when a battery has no level, as multiload-ng does. A box without a battery in doesn't get a Battery graph.

A file that's read every tick is kept open and read again from the start, since the open costs more than the read. A file that stops reading, as when its device goes away, is opened again at the next read. Memory, swap, and zswap share one read of `/proc/meminfo` a tick.

Splitting network traffic into LAN and internet is optional, per backlog item 2026101916274800. It's off by default, and the way is picked in settings. `/proc/net/dev` counts per interface rather than per destination, so the split needs one of these:

- An nftables counter set that matches private address ranges. Its overhead is close to zero, but it needs root to install once.

- Polling every TCP socket through `sock_diag` and summing bytes by remote address. It needs no root, but it misses UDP, which includes QUIC, and sockets that close between polls.

- eBPF is exact, but it needs root too. It won't be offered unless the other 2 fall short.

Either way the LAN is what's counted, and the internet is the rest of the interfaces' traffic. So UDP and QUIC to the LAN show as internet with socket polling. The LAN is never shown as more than the interfaces' total.

The way is picked at `net.split`, a dropdown with `off` and `sockets`. The nftables set is deferred, as backlog item 2026102914561248. It's meant to join the dropdown as a third value, so a saved pick still reads.

- The network graph always draws 5 series, which are local, LAN sent, LAN received, sent, and received. With the split off the LAN's 2 are 0, so sent and received are everything.

- A failed LAN poll is a gap in the whole graph, so the LAN's bytes never show as internet.

- A history saved with 3 series doesn't read as 5, so the network graph starts over once after the update.

With socket polling, tukzmon asks the kernel's `sock_diag` for each TCP socket's byte counts. `core/src/lan.rs` has the details.

- A socket is on the LAN when its far end has a private, link-local, or IPv6 unique local address, or is in this end's own IPv6 /64. Loopback and the box's own addresses stay local.

- A socket on an interface the network graph doesn't count, such as a VM's NAT bridge, a container's link, or a VPN tunnel, isn't the LAN's either. Neither is a VM behind a bridge's virtual port, even when the bridge is on a hardware interface.

- A dump of every socket walks the kernel's whole table of TCP connections, which costs a few ms however few sockets there are. So a poll dumps only after new TCP connections were opened, and otherwise looks up each socket it already knows.

- The byte counts include each segment's headers, since `/proc/net/dev` counts those.

The BSDs use `sysctl`, Windows uses PDH counters, and macOS uses `host_statistics64` and IOKit. Those come later.

## History

The graph needs data at a finer grain than its own pixels, so it can be widened without going blocky, and so averaging has something to work with. Keeping every sample forever is too much for a box that runs for a year. So older data is kept at coarser steps.

- Samples go into tiers. Each tier keeps fixed-size buckets for a set time, and drops them as they age out.

	| Tier | Bucket | Kept for
	| :--- | :---   | :---
	| 0    | 50 ms  | 256 seconds
	| 1    | 250 ms | 2048 seconds, about 34 minutes
	| 2    | 2 s    | 3 hours
	| 3    | 30 s   | 3 days
	| 4    | 5 min  | 90 days
	| 5    | 1 hour | Forever

- Every tier gets every sample, so there's no roll-up step.

- Tiers 0 and 1 are each kept for 1024 times the next tier's bucket. The Width slider's top is 1024 px, so a linear graph that wide keeps one sample a pixel at any rate down to 50 ms. Past that width, or on a 2x screen at a slow rate, the left end can come from a coarser tier.

- A sample is a share of the time since the read before it, so it's added over that whole stretch, to every bucket it covers. Half-second reads on quarter-second buckets would otherwise leave every other bucket empty.
	- A stretch longer than a tier keeps only makes the buckets that tier keeps.

- Each bucket keeps the min, max, and mean of each series, how many seconds of data it has, and where in the bucket that data starts and ends. Max is kept so a short spike can still be drawn once it's old. The start and end let the newest bucket, still filling, read as full where it has data.

- Each tier also keeps a total for every block of 8 buckets, and for every block of 64. So a wide column reads a few totals and only the last few buckets one at a time, rather than thousands of 50 ms buckets each draw. The totals are only in memory, and are worked out again when history loads.

- A bucket without any samples is a gap. Gaps are never counted as zero. A gap is drawn as blank, and it stays out of every average.

- Rough size at tier 5: 8,760 buckets a year, times about 28 series, times 12 bytes, so that way it comes to about 2.9 MB a year. Each bucket adds 20 bytes for its seconds and its start and end.

- History is saved under `$XDG_DATA_HOME/tukzmon/`, as `plugin-<id>.hist`, one file per plugin instance. A relative `XDG_DATA_HOME` is ignored in favor of `~/.local/share`, as the XDG spec says, and a relative `XDG_CONFIG_HOME` is ignored the same way for the settings folder. On start the file is read back, and the time since the last sample becomes a gap.
	- It's written every 15 minutes and when the panel quits, to a temp file renamed over the old one. A crash loses at most the 15 minutes.
		- The temp file's name has the process id, since 2 sessions can each run an item with one id. A failed write removes it, and Reset history removes any a crash left.
		- A file that doesn't read, such as one from a newer build, isn't saved over, so going back a version doesn't lose it. The tip says so until it reads, or Reset history deletes it.
	- The file has a named section per graph. A section that no shown graph owns, such as a hidden graph's, is kept at each save, so showing the graph again brings its history back. Once the file has been read, those sections are kept in memory, and a graph shown again takes its history from there, so a save that failed while it was hidden doesn't lose it. A file from other tiers, or one that doesn't read whole, is skipped. A file from before tier 0 went in, which has one tier less, still reads, with tier 0 empty. The graph starts fresh, and the next save replaces it.
	- Since file version 2 each section starts with its graph's series count, and a section with another count is skipped. A version 1 file still reads. Its sections don't have a count, so only their layout can refuse one, and a hidden graph's is saved back as it was.
	- Times are Unix seconds, so runs line up. A clock set back to before the saved history is moved up to its end, so new samples aren't dropped as old.
		- That's done only up to 14 hours, the most a clock can be behind by a time zone, such as a dual boot that keeps local time in the hardware clock. A section that ends further ahead starts over, since that's a broken file or a clock set back for good, and moving up to it would keep the graph that far off.
	- A section whose times are out of order, or whose buckets lie outside them, is skipped. A bucket with a value that isn't finite reads as a gap, and so does a column that adds up to one while drawing.
		- While running, a graph's time follows the wall clock forward. A suspend, or the clock set on by more than a sample's worth, is a gap.
		- A clock set back while running doesn't take the graph's time back with it. Its time runs on from where it was, for the same reason as at a load.
	- Keep across restarts turns saving on and off. Off stops saving and loading, and leaves the file as it is, unless Reset history deletes it. Turned back on, the file is loaded again, so what was seen while it was off is a gap.
	- History older than the max age, 28 days by default, is dropped at each save and load. The max age is days, hours, and minutes, added up, and never under a minute. Between saves, the hour tier doesn't get any bucket older than the max age, so a clock set years ahead doesn't fill it with every hour it skipped. A file from before hours and minutes has only the days, and reads as it did.
	- Reset history in the settings window drops all of it, and deletes the file whether Keep across restarts is on or off. See [Settings window](#settings-window).
	- Removing the item from the panel deletes its file, and it isn't saved after that.

## Time axis

- In log mode, the newest sample is at the right edge. Every pixel to the left covers more time than the one to its right, and the left edge is the oldest sample. Until the caps below kick in, the whole run is squeezed into the graph from the first second.

- There are 3 log curves, picked by Scale default under Time axis in settings, beside Linear. Smooth log is the default.
	- Smooth log is one curve over the whole run, `u = ln(1 + age / 5 s) / ln(1 + T / 5 s)`, without any caps. A year in, the right quarter covers about 4 minutes.
	- Log A and Log B put caps on 4 quarters, as below. They differ in the free curve that places a boundary before its cap is reached.
	- Log A is the first curve tukzmon had. Its free curve is scaled to the run, so the caps fill early.
	- Log B's free curve is Smooth log, so it stays the same as Smooth log until a quarter fills its cap. The right quarter fills at about 1.7 days, the third at about 36 days, and the second at about 128 days.

- With caps, the graph is split into 4 quarters. From the right, they cover at most 1 minute, the next 59 minutes, the next 23 hours, and then everything older.

- Each quarter boundary is the smaller of where pure log mode would put it and its cap. Early on, the quarters stay under their caps, and the graph is pure log. Once the right quarter would cover more than a minute, it's pinned at 1 minute and the other 3 quarters share the rest in log mode. The same happens at 1 hour and 1 day.
	- For Log A, pure log is scaled to the run. The age at `u` of the width, from the right, is `T * ((1 + K)^u - 1) / K`, with `K` at 50. So the right quarter covers about 3% of the run, and the caps pin at about 30 minutes, 18 hours, and 7 days.
	- For Log B, it's the fixed log `ln(1 + age / 5 s)` of Smooth log, which pins much later, as above.

- Within a quarter, time is still log scaled.

- While running, the boundaries move smoothly by themselves, since each is a smooth function of the run's length. A jump eases in over half a second instead, from what was on screen to where the axis should be.
	- A jump is anything other than time going on, such as history loaded from disk, the first sample after a gap, a new curve or time axis, or a linear graph's span changing with its width or sample rate. A log axis is in fractions of the width, so a width change only stretches it.
	- Dropping history past the max age is time going on, unless it takes more than 1% off the oldest end in `ln(1 + age / 5 s)`, as a lower max age does. A 15 minute trim of a day takes 0.2%.
	- An ease and time going on are mixed in `ln(1 + age / 5 s)`, so time still only runs older to the left. A jump part way through an ease starts from what's on screen.
	- While an axis eases, the panel and the settings window's graph list draw 24 to 50 times a second, on an even split of the screen's rate as in Drawing, then go back to once a sample.

- There's no visible seam where one quarter meets the next. The curve between boundaries is a monotone cubic through them, in `ln(1 + age / 5 s)`, so a pixel covers the same time on both sides of a boundary. The move from 1 minute to 1 hour to 1 day to everything older looks like one smooth curve. Tests check that, and that time only ever runs older to the left.

- A linear mode is there too, for anyone who wants a plain scrolling graph. A pixel is one sample there.

- Each graph can have its own time axis on the Graphs tab, either Linear or one of the 3 log curves. Its Default follows Scale default under Time axis on the General tab, at `graph.time`, so one setting still changes every graph that doesn't have a pick of its own.
	- A graph's pick at `<graph>.time` is `same`, `linear`, `smooth`, `fixed_a`, or `fixed_b`. `same` is the one shown as Default.
	- Scale default, first named Time axis default, replaced a Log time axis checkbox and a Log curve dropdown, `graph.log_axis` and `graph.log_curve`, before any release. A file with either line loses it at the next save from the settings window, like any setting it doesn't know.
	- Spike emphasis applies to any graph on a log curve, so it's never grayed.

## Drawing

- Each pixel column covers a span of time. Its value is the average of every bucket in that span, weighted by how much of each bucket falls in it. Buckets at the edges count in part. That's what keeps the graph from shimmering while boundaries move and columns slide across bucket edges.

- To keep a single-pixel spike visible, a column is drawn from its mean, plus part of the way toward its max. The part gets smaller as the column covers more time. A spike that lasted a long time stays visible far to the left, and a short one fades into the background level once its column covers enough time.
	- The part is the Spike emphasis setting times `1 / (1 + seconds / T)`. T is 20 seconds times 1000 to the power of the setting, from 0 to 1. That halves the part at about 10 minutes at 50%, an hour at 75%, and 5.5 hours at 100%. A stack that comes out over 100% is scaled down to fit.
		- T used to be a fixed 20 seconds. Even at 100% that lost nearly every spike past the first minute of a log graph.
	- A sample cut by a column's edge is drawn at its full height, as faint as how little of it is in. So a spike sliding into the next column fades in there as it fades out of the one it leaves, and keeps its height and width the whole way.
		- Each column draws a solid stack, and a taller one over it at part strength, so the column's total color is what one stack would give.
		- On a column up to 4 samples wide, a narrow gap or spike keeps the same depth at every scroll step, wherever the column's edges fall.
		- Earlier ways shimmered. A spike split between 2 columns came out about half as tall in both, and before that it pulsed a pixel wider and back.
	- A part-covered pixel mixes its colors as sRGB numbers, over any background, so half covered looks half way between the 2. A spike or a narrow gap split between 2 columns then looks as strong across them as it does whole in one. Mixing in linear light was tried, but it let a split dark gap fill in as it slid.

- A column with data for less than half its time is drawn as a gap.

- Blur radius px, under Misc on the General tab, softens the shimmer. It has a Horizontal and a Vertical box, and each is 0.5 by default. The plot is blurred after it's drawn. Each pixel is mixed with its neighbors over a box 2r + 1 pixels wide, so 0.5 mixes 1:2:1. It's done in premultiplied color, over the plot only. The plot's end pixels stand in for what's past them, so the border doesn't bleed in. The radius is in logical pixels, so a scale 2 screen blurs twice as far.
	- At scale 2, the default blur makes a draw take about half again as long.

- With Smooth scrolling on, a graph slides to its newest sample rather than stepping to it. The right edge runs one sample behind. It moves from where it was drawn to the newest sample's end at a steady speed, over the time until the next sample, so one slide ends as the next one starts. A column at the edge covers part of 2 samples, weighted like any other, and that's what draws it part way.
	- A step longer than a late or missed tick allows, as after a gap, isn't slid. The time axis eases it in instead.
	- Auto, the default, turns it on with 8 or more CPUs, as `available_parallelism` counts them. On, a panel item with the default graphs took about 0.9% of a core at 25 frames a second on a 100 Hz screen, and 1.3 to 1.6% at 60, against 0.1% off.
	- While a graph slides or an axis eases, the panel draws every fourth screen frame, kept to 24 to 50 a second. That's every other frame at 60 Hz, every third at 75, every fourth from 96 to 200 Hz, and every fifth at 240. The settings window's graph list draws at the same rate on a timer, from the screen's rate as Qt reads it.
		- The panel draws on its frame clock's ticks when the window manager gives GTK frame timings. Without them, as under xfwm4, GTK's clock says 60 Hz whatever the screen runs at, and ticks at that on its own. Then the panel draws on a timer at its monitor's refresh rate, read again once a second. A draw that runs late doesn't make the ones after it late too.
	- The hover tip and a log axis's span go by the edge as drawn, rather than the newest sample.

- In a remote desktop session, with Reduce motion in remote session on, which is the default, every graph waits twice as long between reads, and at least a second. None slides, since every frame goes over the network. The settings window grays Sample ms default, Smooth scrolling, and each graph's sample, and says why in their tips. Nothing is saved for it, so a local session draws with the person's own settings again.
	- A session counts as remote when it has `XRDP_SESSION`, `X2GO_SESSION`, `CHROME_REMOTE_DESKTOP_SESSION`, or `VNCDESKTOP` set. It also counts when logind's file for it, `/run/systemd/sessions/$XDG_SESSION_ID`, says `REMOTE=1`, or names the PAM service `nx` or `xrdp-sesman`. NoMachine's virtual desktops use `nx`. That's read once, when the panel item or the settings window starts.
	- A remote viewer on the local desktop, as with x11vnc, RustDesk, or NoMachine on the physical display, counts too while it's connected. The panel item and the settings window look for one about every 5 seconds, and go back to the person's settings once it leaves.
		- A look checks for an established connection on a remote desktop port, which is 5900 to 5999 for VNC, 3389 for RDP, 4000 for NoMachine, and 21118 in or 21117 out for RustDesk. While there is one, it looks through this user's processes for a known sharer on this display. So a VM console's viewer on 5900 doesn't count.
		- A VNC or RDP connection whose socket is another user's, as a VM console's is, doesn't start that look, since those sharers run as the user they share for. The connections are read only while the last full read of the processes found NoMachine's monitor or a sharer that's known by its peer's socket, such as x11vnc, since each read takes a few ms on a box with a lot of memory. So a sharer started since the last full read is seen within a minute.
		- RustDesk counts only while its connection manager, `rustdesk --cm`, runs. RustDesk starts it on the shared display when a peer connects, and closes it about 6 seconds after the last one leaves. A peer that connects by ID can come in on any port, over TCP or UDP, so there may be no connection to wait for. So once a minute a look reads all of this user's processes to find RustDesk. In between, it reads only RustDesk's own processes and the ones they started, since RustDesk's server starts the connection manager. That's about 1 ms a look while RustDesk runs, against a few ms for reading them all. A RustDesk started since the last full read is seen within a minute.
		- A connection manager kept open after a chat or a file transfer counts until someone closes it.
		- A server on a port of its own isn't seen.

- While the screen is locked or blanked, every graph goes on reading and keeps its history, but the panel doesn't draw, and nothing slides. On unlock it draws once, and that shows everything read while it was locked.
	- The panel item follows xfce4-screensaver's `ActiveChanged` signal on the session bus, and logind's `LockedHint` for its own session on the system bus, which light-locker and others set. It asks each once when it starts, so an item started while locked knows. A screensaver that quits counts as gone.
	- xfce4-screensaver 4.20 doesn't set `LockedHint`, so under it only the signal tells. Blanked with no lock counts too, since nobody sees the panel then either.
	- The settings window's graph list still draws, since it's open only for a while.

- With the pointer over the graph, a line one pixel wide is drawn under it, over the plot rather than the border. It's in the theme's Hover line color, which is blue in Default and black in the other built-ins. The tip gives the time under the line, either as "7 hrs ago" or as the local time, with the date for anything before today. The time and date follow the locale's short formats, so the locale sets 12 or 24 hour too. Under that are that graph's shares across the line's column, each name and value on a line of its own, or "No data" for a gap.
	- The network's tip gives the 3 rates in bytes a second, in decimal units, one to a line, such as "Received 1.5 MB/s", "Sent 30 kB/s", and "Local 2.0 kB/s". With the split on it gives "Internet received", "Internet sent", "LAN received", and "LAN sent" lines.
	- The disk's tip gives both rates the way the network's does, such as "Read 1.5 MB/s" over "Write 30 kB/s".
	- The load graph's tip reads like "Load 1.25".
	- The temperature graph's tip gives the reading and the level it turns critical at, in whole degrees C.
	- The zswap graph is zram's on a box with zram and no zswap, and its tip says which, such as "Zram 40% used". A second line gives the compression ratio from the latest read, such as "Compressed 4.7x now". The ratio isn't kept in the history, so it's the latest one wherever the pointer is. An empty pool doesn't have a ratio, so the line is left out. Nothing is written over the graph.
	- The battery's tip says plugged in rather than charging, since a full battery with the power in counts as charging.
	- The tukzmon graph's tip gives the share of all CPUs, then of one CPU, as top shows it, such as "tukzmon 0.014% of all CPUs" over "0.46% of one CPU". The share is often under 0.1%, so it's shown to 2 figures or so rather than in whole percents.
	- The processes graph's tip gives the total, then the count for each kind of user, such as "Processes 612", "Yours 112", "Other users 20", and "System 480", one to a line.
	- The network, disk, load, processes, and temperature graphs' tips end with the highest each value reached in the history kept, one to a line, such as "Highest Read: 80 MB/s". The history goes back as far as the max age under [History](#history), and Reset history starts it over. It's the same wherever the pointer is. The processes graph doesn't give a highest total, since the history keeps each kind's highest but not their sum's. The temperature graph gives one line, the sum of its normal and critical highests, since normal stops at the critical level and critical starts there, so the sum is the highest reading. Each stretch of history is read from the finest tier that has it, since a bucket keeps the max of the samples in it. So the highest can go back past the max age by up to one bucket, which is 5 minutes at the default 28 days. The tukzmon graph's tip doesn't have a highest line, since its value is a share of all CPUs.

- A still pointer's tip keeps its age and moves its clock time. The right edge is always now and the graph scrolls left under the pointer, so each column is a fixed age, while the time in that column advances a sample each tick. Both describe the column under the line. The line and tip follow the column rather than the moment that was first pointed at.

- Stacked graphs, like CPU and memory, draw each series on top of the one below, in the order each graph lists its series.

- Disk and network scale to their recent peak, and the peak is eased too.
	- The network graph's top is the tallest stack in view, spikes included, as drawn. It jumps up at once, so nothing is cut off, and eases down over about 2 seconds once the peak scrolls away or squeezes into a wider column. `render::Peak` has it, and every graph without a fixed top uses it.
	- The top never goes under 10 kB/s, so the odd packet on a quiet line doesn't fill the graph.
	- There aren't any labels on the graph, so the tip gives the rates.
	- The disk graph does the same, with a floor of 100 kB/s, so a log file's flush doesn't fill it.
	- The load graph's floor is the number of CPUs, so it fills only once there's more work queued than CPUs to run it.
	- The processes graph's floor is 100. A box runs more than that, so its top is the highest count in view, and a dip shows as processes end.
	- The tukzmon graph's floor is every CPU busy, as the CPU graph's top is, so it reads as a share of all cores. Its usual use is a few hundredths of a percent, so the graph is close to empty and the tip has the number.
	- The temperature graph's floor is the sensor's critical level, or 95 degrees C when it doesn't have one, as with `k10temp`. Up to that it's normal, and it fills the graph at that level. What's over it is critical, drawn on top, and the top rises with it, the way multiload-ng splits it.

- Every graph can go up on a log10 or squared scale, as well as a straight one. The scale applies to the whole stack, and each series keeps its share of that height. `render::Vertical` has it.
	- On log10, a column's height is `ln(1 + v/u) / ln(1 + top/u)`, with `u` a thousandth of the floor, or of the top for a graph with a fixed one, such as CPU. So the disk graph's `u` is 100 B/s, and 1 kB/s under a 4 MB/s top is about a fifth of the height, where a straight scale gives it 1/4000. On the CPU graph 1% is a third of the height.
	- On squared, a column's height is `(v / top)^2`. It's the opposite of log10, since it makes big values stand out and pushes small ones down. So half the top is drawn a quarter of the way up.
	- A graph without a fixed top fits its peak first, then applies the scale under that peak.

## Fuzzing

- What reads input tukzmon doesn't control is fuzzed by plain tests, on stable, in the same `cargo test` as the rest. The history file, each graph's history in it, the netlink socket and neighbor dumps, the bridge forwarding table, a settings file as it loads through shcl into the model, and the `/proc` and `/sys` readers are covered.

- Each case is a pure function of one seed, through `core/src/fuzz.rs`. A failure names its seed, and `TUKZMON_FUZZ_SEED` set to it replays that case first.

- A test runs 128 fixed seeds, or 4 under Miri. The settings file tests skip Miri, since the spec takes about an hour to parse there. With `TUKZMON_FUZZ_SECONDS` set, it goes on past them for that long. The cicd runs other than the quick ones set it, per `cicd/cicd.bash --help`.

- A case builds its input the way the program would write it, then hurts it with bit flips, bytes set, a count or length field made to lie, a cut, or a run copied or dropped. Some cases leave it whole.

- A `/proc` or `/sys` reader gets text the way the kernel writes it, with counters now and then at a limit a sum trips on. The hurts swap a word for a lying number such as `18446744073709551616`, `-1`, `1e308`, or `NaN`, or hurt the bytes. A reader that reads a path gets a made-up `collect::Tree` with some of its files hurt.

- Some cases flip bits in a real file, `core/tests/data/plugin-5-tiers.hist`, or a saved settings file, `core/tests/data/plugin-7.shcl`, with saved themes, changes kept on a theme, and a hand comment.

- The asserts check properties rather than outputs. Nothing panics, which in safe Rust also covers a read past the end. A whole input reads back as written. What the reader took, it takes again the same. A settings file never leaves the model with a value its row would refuse. A share stays in 0 to 1 and a rate is finite and not below 0, however the file lies. Each test also checks that some of its inputs were taken and some refused, so a generator that stopped generating fails.
