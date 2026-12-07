// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! The calls between the Rust model and the Qt window in qt.cpp.

use knobs::{Control, Value};

use crate::dialog::Dialog;
use crate::live::Live;
use crate::pick::{Field, Hsv};
use crate::search::Target;

/// What `qt.cpp` and the Rust side hand each other.
#[cxx::bridge(namespace = "tukzmon")]
pub mod ffi {
	/// A tab of the window.
	#[derive(Debug)]
	struct TabInfo {
		/// What it says.
		label: String,
		/// Index of the tab it's under, or -1 on the top row.
		parent: i32,
	}

	/// A line of the window's tab list, as drawn, the rows it shows, and the
	/// lines lit dimmer beside it.
	#[derive(Debug)]
	struct TabShown {
		/// What it says.
		label: String,
		/// The ids of the rows it shows.
		rows: Vec<String>,
		/// The lines lit dimmer.
		dim: Vec<String>,
	}

	/// How a row is drawn. A dropdown with `shown_as: radio` is Radio.
	#[derive(Debug)]
	enum ControlKind {
		/// A bold title.
		Heading,
		/// On or off.
		Checkbox,
		/// A slider with a number box.
		Slider,
		/// A number box.
		Number,
		/// A pick from a list.
		Dropdown,
		/// A pick from a row of radio buttons.
		Radio,
		/// A line of text.
		Text,
		/// A color button and hex box.
		Color,
		/// A file name.
		File,
	}

	/// A row of the window, as the spec has it.
	#[derive(Debug)]
	struct RowInfo {
		/// The setting id.
		id: String,
		/// What it says.
		label: String,
		/// Index of its tab, in `dialog_tabs`.
		tab: i32,
		/// How it's drawn.
		control: ControlKind,
		/// Its number takes whole values only.
		whole: bool,
		/// The lowest number it takes.
		min: f64,
		/// The highest number it takes.
		max: f64,
		/// A dropdown's keys.
		options: Vec<String>,
		/// What a dropdown shows for each key.
		option_labels: Vec<String>,
		/// Steps in from the left.
		indent: i32,
		/// The graph whose section it's in, or "" outside one.
		section: String,
		/// It sits to the right of the rest of its section.
		beside: bool,
		/// It sits to the right of the row above it, on that row's line.
		same_line: bool,
		/// What goes in the label column when its own label sits by its box,
		/// or "".
		line_label: String,
		/// It picks a theme, so the theme buttons go beside it.
		chooser: bool,
		/// The graph list draws it, so it gets no row of its own.
		in_list: bool,
	}

	/// The graph list's row for one graph: the ids of the settings it shows.
	#[derive(Debug)]
	struct GraphRow {
		/// The graph's history name.
		name: String,
		/// Its Show checkbox.
		show: String,
		/// Its width.
		width: String,
		/// How often it samples.
		sample: String,
		/// Its time axis.
		time: String,
		/// Its vertical scale.
		vertical: String,
	}

	/// A row's value and look right now. See the Rust `RowState`.
	#[derive(Debug)]
	struct RowState {
		/// The value as text.
		text: String,
		/// The value as a checkbox.
		on: bool,
		/// The value as a number.
		number: f64,
		/// Slider position, 0 to 1.
		slider: f64,
		/// The revert arrow has something to do.
		can_reset: bool,
		/// Every gate above it is on.
		counts: bool,
		/// The flyover text.
		tip: String,
		/// Why it's grayed, which starts `tip`, or empty while it isn't.
		why: String,
		/// What a dropdown shows.
		choice: String,
		/// The theme chooser's keys, which change as themes are saved. Empty for
		/// any other row, whose keys are its `RowInfo`'s.
		options: Vec<String>,
		/// What the theme chooser shows for each key.
		option_labels: Vec<String>,
		/// False while its `shown_when` dropdown is on another key.
		shown: bool,
	}

	/// Which theme buttons do anything right now.
	#[derive(Debug)]
	struct ThemeButtons {
		/// Save.
		save: bool,
		/// Rename.
		rename: bool,
		/// Delete, a C++ keyword.
		remove: bool,
	}

	/// The open picker's color, and what each value box shows for it: a
	/// whole percent in each but the last, which is the hex box.
	#[derive(Debug)]
	struct PickState {
		/// Hue, 0 to 1.
		h: f64,
		/// Saturation, 0 to 1.
		s: f64,
		/// Brightness, 0 to 1.
		v: f64,
		/// `#rrggbb`.
		hex: String,
		/// Each value box's label, top to bottom.
		labels: Vec<String>,
		/// Each value box's tip, top to bottom.
		tips: Vec<String>,
		/// Each percent box's value, top to bottom.
		percents: Vec<i32>,
	}

	/// A search result, as the window lists it.
	#[derive(Debug)]
	struct SearchHit {
		/// Index of the tab it opens, in `dialog_tabs`.
		tab: i32,
		/// The row it goes to, or "" for the tab alone.
		id: String,
		/// Its path from the top tab down to its own label.
		parts: Vec<String>,
		/// The part with the matched letters in it.
		marked: i32,
		/// Where they are in that part, as start and end pairs counted in
		/// UTF-16, the way a QString counts.
		marks: Vec<i32>,
	}

	/// Where the last window closed, so the next one can go back there.
	#[derive(Debug)]
	struct WindowPlace {
		/// False when there's none to go back to.
		found: bool,
		/// The path of the tab picked, such as "Themes".
		tab: String,
		/// The path of the tab it showed, such as "Themes/Outline".
		shown: String,
		/// How far its page was scrolled down.
		scroll: i32,
	}

	extern "Rust" {
		type Dialog;
		fn dialog_title(d: &Dialog) -> String;
		fn dialog_tabs(d: &Dialog) -> Vec<TabInfo>;
		fn dialog_rows(d: &Dialog) -> Vec<RowInfo>;
		fn row_state(d: &Dialog, id: &str) -> RowState;
		fn row_shown(d: &Dialog, id: &str) -> bool;
		fn set_bool(d: &mut Dialog, id: &str, on: bool);
		fn set_number(d: &mut Dialog, id: &str, v: f64);
		fn set_slider(d: &mut Dialog, id: &str, t: f64);
		fn set_text(d: &mut Dialog, id: &str, text: &str) -> bool;
		fn reset_row(d: &mut Dialog, id: &str);
		fn apply(d: &mut Dialog) -> String;
		fn is_dirty(d: &Dialog) -> bool;
		fn theme_buttons(d: &Dialog) -> ThemeButtons;
		fn theme_name(d: &Dialog) -> String;
		fn save_theme(d: &mut Dialog);
		fn save_theme_as(d: &mut Dialog, name: &str) -> String;
		fn rename_theme(d: &mut Dialog, name: &str) -> String;
		fn delete_theme(d: &mut Dialog);
		fn randomize_theme(d: &mut Dialog);
		fn pick_open(d: &mut Dialog, id: &str) -> bool;
		fn pick_state(d: &Dialog) -> PickState;
		fn pick_set(d: &mut Dialog, h: f64, s: f64, v: f64);
		fn pick_type(d: &mut Dialog, field: usize, text: &str) -> bool;
		fn pick_close(d: &mut Dialog, keep: bool);
		fn graph_rows(d: &Dialog) -> Vec<GraphRow>;
		fn move_graph(d: &mut Dialog, from: usize, to: usize) -> bool;
		fn section_order(d: &Dialog) -> Vec<String>;
		fn reset_history(d: &Dialog) -> String;
		fn reset_deletes_saved(d: &Dialog) -> bool;
		/// What the search box finds for `query`, best first.
		fn search_hits(d: &Dialog, query: &str) -> Vec<SearchHit>;
		/// Looks again for a remote viewer. True when the session changed.
		fn follow_session(d: &mut Dialog) -> bool;
		/// Where the last window closed, if this one is to go back there.
		fn place_kept(d: &Dialog) -> WindowPlace;
		/// Saves this window's place as it closes, for the next one.
		fn keep_place(d: &Dialog, tab: &str, shown: &str, scroll: i32);
		/// How often to ask follow_session, in ms.
		fn session_check_ms() -> u32;

		type Live;
		fn live_new(d: &Dialog) -> Box<Live>;
		fn live_look(l: &mut Live, d: &Dialog);
		fn live_clear(l: &mut Live);
		/// Moves every graph's clock forward by `secs`, for the window soak.
		fn live_skip(l: &mut Live, secs: f64);
		/// Reads each graph whose beat has come, and returns the ms until the
		/// next beat.
		fn live_sample(l: &mut Live) -> u32;
		/// True when the last `live_sample` read the named graph.
		fn live_read(l: &Live, name: &str) -> bool;
		fn live_width(l: &Live, name: &str) -> u32;
		/// The pixels live until the next call on `l`. cxx asks for `unsafe`
		/// to name the lifetime, and the body is safe.
		unsafe fn live_draw<'a>(l: &'a mut Live, name: &str, w: usize, h: usize, scale: usize) -> &'a [u32];
		/// The tip at the graph's hover line, as the panel gives it.
		fn live_tip(l: &Live, name: &str, w: usize, h: usize, scale: usize) -> String;
		/// Puts the hover line at device column `x` of the graph drawn `w`
		/// wide. True when it moved.
		fn live_hover(l: &mut Live, name: &str, x: usize, w: usize) -> bool;
		/// Takes the hover line off every graph. True when one had it.
		fn live_leave(l: &mut Live) -> bool;
		/// A tip broken into lines of at most `TIP_CHARS` characters.
		fn wrap_tip(text: &str) -> String;
		/// True while the graph slides or its time axis eases in, so it needs
		/// drawing again soon.
		fn live_moving(l: &Live, name: &str) -> bool;
		/// Screen frames between draws while a graph moves, on a screen of `hz`.
		fn frames_apart(hz: f64) -> u32;
	}

	unsafe extern "C++" {
		include!("tukzmon-settings/src/qt.h");
		fn run_dialog(d: &mut Dialog, snapshot: &str) -> i32;
		/// A message box, with no window behind it, for a settings file that
		/// can't be read.
		fn say_unreadable(text: &str);
		#[allow(dead_code, reason = "only the tests ask")]
		fn greyed_rows(d: &mut Dialog) -> Vec<String>;
		/// "id|tip" for each tip in a grayed row that doesn't start with why it's grayed.
		#[allow(dead_code, reason = "only the tests ask")]
		fn greyed_tips_without_why(d: &mut Dialog) -> Vec<String>;
		/// Each graph list row's graph width and x, and its width box's x.
		#[allow(dead_code, reason = "only the tests ask")]
		fn graph_list_places(d: &mut Dialog) -> Vec<i32>;
		#[allow(dead_code, reason = "only the tests ask")]
		fn tabs_shown(d: &mut Dialog) -> Vec<TabShown>;
		/// Picks the tab named `pick`, moves graph list row `from` to `to`, and
		/// gives the tab picked then, followed by each tab as `tabs_shown`
		/// does.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tabs_after_move(d: &mut Dialog, pick: &str, from: usize, to: usize) -> Vec<TabShown>;
		/// Picks each tab named in `picks`, split at commas, in turn, and
		/// gives each as `tabs_shown` does once it's picked.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tabs_picked(d: &mut Dialog, picks: &str) -> Vec<TabShown>;
		/// Moves graph list row `from` to `to`, and gives each section on its
		/// page from the top, as "name left right": the right edge of what's
		/// in its left column, and the left edge of what's beside it.
		#[allow(dead_code, reason = "only the tests ask")]
		fn sections_after_move(d: &mut Dialog, from: usize, to: usize) -> Vec<String>;
		/// The line picked at the start and after each Ctrl+Tab, or
		/// Ctrl+Shift+Tab with `back`, pressed in the tab list or, with
		/// `from_page`, in a number box on the page. `page_keys` sends
		/// Ctrl+PgDn and Ctrl+PgUp instead.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tabs_by_key(d: &mut Dialog, back: bool, from_page: bool, page_keys: bool) -> Vec<String>;
		/// Search, step by step, from the focus on open: Ctrl+F, typing,
		/// Up and Down, Enter, a click, a tab picked, a query with no match,
		/// and Esc twice. One line per step, as the test reads them.
		#[allow(dead_code, reason = "only the tests ask")]
		fn search_steps(d: &mut Dialog) -> Vec<String>;
		/// Per section on Themes/Colors, "name left right": how far down its
		/// box the left column's first row under the colors mode starts, and
		/// the right column's first row. -1 for a column with none shown.
		#[allow(dead_code, reason = "only the tests ask")]
		fn section_tops(d: &mut Dialog) -> Vec<String>;
		/// Per row shown with a label on the page the window opens on, "id
		/// left mid control right revert lead": its label's left edge and middle
		/// line, its control's left edge, the right edge of its last part,
		/// such as a color's hex box, its revert arrow's left edge, and its
		/// line label's left edge, or -1 without one, in the window.
		#[allow(dead_code, reason = "only the tests ask")]
		fn row_spots(d: &mut Dialog) -> Vec<String>;
		/// As `row_spots`, with Themes/Colors shown.
		#[allow(dead_code, reason = "only the tests ask")]
		fn colors_row_spots(d: &mut Dialog) -> Vec<String>;
		/// As `row_spots`, with the tab of that name shown.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tab_row_spots(d: &mut Dialog, tab: &str) -> Vec<String>;
		/// Per graph list row, with Graphs shown, "name" and then each cell's
		/// left edge and middle line in the window: show, graph, width,
		/// sample, time axis, vertical scale, revert and gripper.
		#[allow(dead_code, reason = "only the tests ask")]
		fn list_cells(d: &mut Dialog) -> Vec<String>;
		#[allow(dead_code, reason = "only the tests ask")]
		fn bottom_buttons(d: &mut Dialog) -> Vec<String>;
		/// Enter pressed on the first button shown with this text, or with ""
		/// in the first number box: how often the button was clicked, and
		/// whether the window is "open" after, or closed as "ok" or "cancel".
		/// "picker <text>" does the same in the first color picker.
		#[allow(dead_code, reason = "only the tests ask")]
		fn enter_on(d: &mut Dialog, button: &str) -> Vec<String>;
		/// "window|picker key text" for each mnemonic in the window, on any
		/// page, and in the first color picker, then per Alt+A, Alt+C and
		/// Alt+O pressed in the first number box "Alt+key clicked after",
		/// with the buttons it clicked and whether the window is "open" or
		/// closed as "ok" or "cancel".
		#[allow(dead_code, reason = "only the tests ask")]
		fn footer_keys(d: &mut Dialog) -> Vec<String>;
		/// Each graph list header with its tip, as "head: tip".
		#[allow(dead_code, reason = "only the tests ask")]
		fn list_head_tips(d: &mut Dialog) -> Vec<String>;
		/// Whether Apply is on before and after typing into the first color
		/// box, or number box, and whether the dialog has the change once
		/// the box gives it up.
		#[allow(dead_code, reason = "only the tests ask")]
		fn apply_while_typing(d: &mut Dialog, number: bool) -> Vec<bool>;
		/// With a color box typed in and focused in a shown window, whether
		/// it has the focus and Apply is on, then whether the dialog took the
		/// typed text as the window was destroyed.
		#[allow(dead_code, reason = "only the tests ask")]
		fn teardown_while_typing(d: &mut Dialog) -> Vec<bool>;
		/// For the search box, the first number box and the first color box,
		/// "name click c again a drag g kept k": 1 when a click that gave it
		/// the focus selected all of it, when a second click left a
		/// selection, when a click dragged over part of it selected all, and
		/// when that drag left a selection.
		#[allow(dead_code, reason = "only the tests ask")]
		fn click_selects(d: &mut Dialog) -> Vec<String>;
		/// For the search box and a number box, whether a click in the text selected all of it after a press on the clear button or an arrow focused it.
		#[allow(dead_code, reason = "only the tests ask")]
		fn click_aside_selects(d: &mut Dialog) -> Vec<String>;
		/// "title|text format|text" of each message box that names what was typed, given a name with a tag in it.
		#[allow(dead_code, reason = "only the tests ask")]
		fn boxes_as_typed(d: &mut Dialog) -> Vec<String>;
		/// Per control that takes Tab, "class|name" with the name a screen
		/// reader gives it, and "|label" for each label it has, then "title|"
		/// and the first color picker's title.
		#[allow(dead_code, reason = "only the tests ask")]
		fn control_names(d: &mut Dialog) -> Vec<String>;
		/// The window color, then per tab "label scroll tabs rest": the most
		/// common color in the page that scrolls, in the tab list, and in the
		/// rest of the window.
		#[allow(dead_code, reason = "only the tests ask")]
		fn page_shades(d: &mut Dialog, dark: bool) -> Vec<String>;
		/// Per button with text, in the window and in a question box, "text
		/// across down": the room from its text to the inner edge of its frame,
		/// on each side.
		#[allow(dead_code, reason = "only the tests ask")]
		fn button_gaps(d: &mut Dialog) -> Vec<String>;
		/// Per button with text shown on any tab, in the color picker and in a
		/// question box, "text h".
		#[allow(dead_code, reason = "only the tests ask")]
		fn button_heights(d: &mut Dialog) -> Vec<String>;
		/// Per tab, "label|heads|rules": the bold headings shown, joined by
		/// ";", and how many lines are drawn across the window.
		#[allow(dead_code, reason = "only the tests ask")]
		fn page_heads(d: &mut Dialog) -> Vec<String>;
		/// "title button" for the Delete theme and Reset history questions,
		/// with the button each starts on, then "yes" and a 1 or 0 for each
		/// after it was answered No.
		#[allow(dead_code, reason = "only the tests ask")]
		fn question_defaults(d: &mut Dialog) -> Vec<String>;
		/// "title|text" for each failure box: Save as and then Rename given
		/// a blank name, then a save of a change, which ends "saved 0" when
		/// it failed.
		#[allow(dead_code, reason = "only the tests ask")]
		fn failure_boxes(d: &mut Dialog) -> Vec<String>;
		/// Per control that takes Tab in the first color picker, "class|tip".
		#[allow(dead_code, reason = "only the tests ask")]
		fn picker_tips(d: &mut Dialog) -> Vec<String>;
		/// Moves graph list row `from` to `to`, then gives the graph of each
		/// graph list row, or each Themes/Colors section with `colors`, that
		/// Tab steps through from the top.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tab_walk(d: &mut Dialog, colors: bool, from: usize, to: usize) -> Vec<String>;
		/// With the tab of that name shown, what Tab stops on from the search
		/// box round to it again: "search", "tabs", a row's id, with " revert"
		/// for its revert and ":" and the text for a button in it, a graph's
		/// " revert" or " grip" in the graph list, or a bottom button's text.
		#[allow(dead_code, reason = "only the tests ask")]
		fn tab_chain(d: &mut Dialog, tab: &str) -> Vec<String>;
		/// The wheel turned once over the first slider, its number box, and
		/// the first dropdown on its page, first with the tab list focused
		/// and then each focused itself: per turn "what same s scrolled c",
		/// 1 when no value changed and when the page scrolled.
		#[allow(dead_code, reason = "only the tests ask")]
		fn wheel_steps(d: &mut Dialog) -> Vec<String>;
		/// Every control the wheel scrolls the page from, each wheeled once
		/// with the pointer over it and the tab list focused: per control its
		/// name and "kept" when the focus stayed, "to" and what took it,
		/// "covered" when something else was under the pointer, or "never
		/// shown" when no tab showed it.
		#[allow(dead_code, reason = "only the tests ask")]
		fn wheel_focus(d: &mut Dialog) -> Vec<String>;
		/// Opens the window, picks each tab named in `picks`, split at
		/// commas, scrolls its page to `scroll`, types `search` in the search
		/// box, and closes it by Cancel. Gives how far the page scrolled.
		#[allow(dead_code, reason = "only the tests ask")]
		fn close_at(d: &mut Dialog, picks: &str, scroll: i32, search: &str) -> i32;
		/// Opens the window and gives "picked tab dim lines scroll n", with
		/// the tab picked, the lines lit dimmer, joined by ",", and how far
		/// the page is scrolled.
		#[allow(dead_code, reason = "only the tests ask")]
		fn opened_at(d: &mut Dialog) -> String;

		/// Opens the window and gives the first slider's heights, for its
		/// handle and its number box, then its 0 to 1000 value after a click
		/// on the track at 80% ("jump"), a click on the handle's edge ("grab"),
		/// and a press on the track at 20% dragged to 50% ("drag").
		#[allow(dead_code, reason = "only the tests ask")]
		fn slider_clicks(d: &mut Dialog) -> Vec<String>;
		/// Opens the window on the offscreen screens set in the file named, and
		/// gives "room x y w h" for the screen less its panels, "frame x y w h"
		/// for the window with its frame, then per tab with no tabs under it
		/// "label view content": the height its page shows, and the height the
		/// page asks for.
		#[allow(dead_code, reason = "only the tests ask")]
		fn window_fit(d: &mut Dialog, screens: &str) -> Vec<String>;
		/// Opened as `window_fit` opens it, each dropdown on a page that's
		/// narrower than it asks to be, as "page: name width of asked".
		#[allow(dead_code, reason = "only the tests ask")]
		fn squeezed(d: &mut Dialog, screens: &str) -> Vec<String>;
		/// Opened as `window_fit` opens it with the window's font at that
		/// many points, per tab with no tabs under it "label h v", where h and
		/// v are 1 for a scroll bar shown across or down its page.
		#[allow(dead_code, reason = "only the tests ask")]
		fn page_scroll_bars(d: &mut Dialog, screens: &str, points: i32) -> Vec<String>;
		/// The most contrast an empty checkbox has with the window, as WCAG
		/// measures it.
		#[allow(dead_code, reason = "only the tests ask")]
		fn empty_box_contrast(dark: bool) -> f64;
		/// Pixels drawn in the accent on a slider set to half, enabled and
		/// then grayed, under a palette whose disabled accent is the same as
		/// its active one.
		#[allow(dead_code, reason = "only the tests ask")]
		fn slider_accent_pixels() -> Vec<i32>;
		/// The color chips restyled by a refresh with nothing changed, then by
		/// one after the first color row is set to `color`.
		#[allow(dead_code, reason = "only the tests ask")]
		fn chip_restyles(d: &mut Dialog, color: &str) -> Vec<i32>;
		/// The tips set and layouts asked for by a refresh with nothing
		/// changed, then the tips set by one after `id` is set to `number`.
		#[allow(dead_code, reason = "only the tests ask")]
		fn refresh_churn(d: &mut Dialog, id: &str, number: f64) -> Vec<i32>;
		/// Microseconds per call of `times` refreshes, then of `times` steps
		/// of the first slider, each with the events it posts.
		#[allow(dead_code, reason = "only the tests ask")]
		fn refresh_micros(d: &mut Dialog, times: usize) -> Vec<f64>;
		/// The window's work for `rounds` rounds, with the live graphs'
		/// clock `step` seconds on each round, and the bytes in use on the
		/// heap after every `every` rounds.
		#[allow(dead_code, reason = "only the tests ask")]
		fn soak_heap(d: &mut Dialog, rounds: usize, every: usize, step: f64) -> Vec<u64>;
		/// Minimizes the window, sends this thread SIGUSR1 with the window's
		/// handler set, and gives the handler's state while it's set, how
		/// many times it woke, whether the window is shown again, and the
		/// handler's state after.
		#[allow(dead_code, reason = "only the tests ask")]
		fn woken_by_signal(d: &mut Dialog) -> Vec<String>;
		/// Opens the window and closes it by Cancel, by Esc and by the close
		/// button, and gives each way's exit code as `run` would, as "cancel
		/// 0", or "stayed open".
		#[allow(dead_code, reason = "only the tests ask")]
		fn exit_on_close(d: &mut Dialog) -> Vec<String>;
		/// Builds an app, loads a standard icon through Qt's plugins, and
		/// gives what Qt said meanwhile.
		#[allow(dead_code, reason = "only the tests ask")]
		fn qt_warnings() -> Vec<String>;
	}
}

fn dialog_title(d: &Dialog) -> String {
	format!("tukzmon settings - {}", d.path().display())
}

// cxx's structs own their text, so the spec's is copied into them
fn dialog_tabs(d: &Dialog) -> Vec<ffi::TabInfo> {
	d.spec().tabs.iter().map(|t| ffi::TabInfo { label: t.label.clone(), parent: t.parent.map_or(-1, |p| p as i32) }).collect()
}

// None for a setting with no row
fn control_kind(s: &knobs::Setting) -> Option<ffi::ControlKind> {
	Some(match s.control {
		Control::Heading => ffi::ControlKind::Heading,
		Control::Checkbox => ffi::ControlKind::Checkbox,
		Control::Slider => ffi::ControlKind::Slider,
		Control::Number => ffi::ControlKind::Number,
		Control::Dropdown if tukzmon_core::config::shown_as_radio(&s.id) => ffi::ControlKind::Radio,
		Control::Dropdown => ffi::ControlKind::Dropdown,
		Control::Text => ffi::ControlKind::Text,
		Control::Color => ffi::ControlKind::Color,
		Control::File => ffi::ControlKind::File,
		Control::None => return None,
	})
}

// copied, as in dialog_tabs
fn dialog_rows(d: &Dialog) -> Vec<ffi::RowInfo> {
	let listed = d.graph_list_ids();
	d.spec().settings.iter().zip(d.sections().iter().copied()).filter_map(|(s, section)| Some((s, section, control_kind(s)?))).map(|(s, section, control)| ffi::RowInfo { id: s.id.clone(), label: s.label.clone(), tab: s.tab as i32, control, whole: s.kind == knobs::Kind::Int, min: s.min, max: s.max, options: s.options.iter().map(|(k, _)| k.clone()).collect(), option_labels: s.options.iter().map(|(_, l)| l.clone()).collect(), indent: i32::from(s.indent.steps()), section: section.map_or_else(String::new, |(g, _)| g.to_string()), beside: section.is_some_and(|(_, b)| b), same_line: tukzmon_core::config::same_line(&s.id), line_label: tukzmon_core::config::line_label(&s.id).unwrap_or_default().to_string(), chooser: d.spec().chooser_of(&s.id).is_some(), in_list: listed.contains(&s.id) }).collect()
}

fn row_state(d: &Dialog, id: &str) -> ffi::RowState {
	let s = d.state(id);
	let (options, option_labels) = s.options.into_iter().unzip();
	ffi::RowState { text: s.text, on: s.on, number: s.number, slider: s.slider, can_reset: s.can_reset, counts: s.counts, tip: s.tip, why: s.why, choice: s.choice, shown: s.shown, options, option_labels }
}

fn row_shown(d: &Dialog, id: &str) -> bool {
	d.shown(id)
}

fn set_bool(d: &mut Dialog, id: &str, on: bool) {
	d.set(id, &Value::Bool(on));
}

fn set_number(d: &mut Dialog, id: &str, v: f64) {
	d.set(id, &Value::Float(v));
}

fn set_slider(d: &mut Dialog, id: &str, t: f64) {
	d.set_slider(id, t);
}

fn set_text(d: &mut Dialog, id: &str, text: &str) -> bool {
	d.set_text(id, text)
}

fn reset_row(d: &mut Dialog, id: &str) {
	d.reset(id);
}

fn apply(d: &mut Dialog) -> String {
	d.apply().err().unwrap_or_default()
}

fn is_dirty(d: &Dialog) -> bool {
	d.dirty()
}

fn theme_buttons(d: &Dialog) -> ffi::ThemeButtons {
	let b = d.theme_buttons();
	ffi::ThemeButtons { save: b.save, rename: b.rename, remove: b.delete }
}

fn theme_name(d: &Dialog) -> String {
	d.theme_name()
}

fn save_theme(d: &mut Dialog) {
	d.save_theme();
}

fn save_theme_as(d: &mut Dialog, name: &str) -> String {
	d.save_theme_as(name).err().unwrap_or_default()
}

fn rename_theme(d: &mut Dialog, name: &str) -> String {
	d.rename_theme(name).err().unwrap_or_default()
}

fn delete_theme(d: &mut Dialog) {
	d.delete_theme();
}

fn randomize_theme(d: &mut Dialog) {
	d.randomize();
}

fn pick_open(d: &mut Dialog, id: &str) -> bool {
	d.pick_open(id)
}

fn pick_state(d: &Dialog) -> ffi::PickState {
	let hsv = d.pick_hsv().unwrap_or_default();
	ffi::PickState { h: hsv.h, s: hsv.s, v: hsv.v, hex: crate::pick::hex(crate::pick::to_rgb(hsv)), labels: Field::ALL.iter().map(|f| f.label().to_string()).collect(), tips: Field::ALL.iter().map(|f| f.tip().to_string()).collect(), percents: Field::ALL.iter().filter_map(|f| f.percent(hsv)).collect() }
}

fn pick_set(d: &mut Dialog, h: f64, s: f64, v: f64) {
	d.pick_set(Hsv { h, s, v });
}

fn pick_type(d: &mut Dialog, field: usize, text: &str) -> bool {
	Field::ALL.get(field).is_some_and(|&f| d.pick_type(f, text))
}

fn pick_close(d: &mut Dialog, keep: bool) {
	d.pick_close(keep);
}

fn graph_rows(d: &Dialog) -> Vec<ffi::GraphRow> {
	d.graph_rows().into_iter().map(|r| ffi::GraphRow { name: r.name, show: r.show, width: r.width, sample: r.sample, time: r.time, vertical: r.vertical }).collect()
}

fn move_graph(d: &mut Dialog, from: usize, to: usize) -> bool {
	d.move_graph(from, to)
}

fn section_order(d: &Dialog) -> Vec<String> {
	d.section_order()
}

fn follow_session(d: &mut Dialog) -> bool {
	d.follow_session()
}

fn place_kept(d: &Dialog) -> ffi::WindowPlace {
	d.place().map_or(ffi::WindowPlace { found: false, tab: String::new(), shown: String::new(), scroll: 0 }, |s| ffi::WindowPlace { found: true, tab: s.tab, shown: s.shown, scroll: i32::try_from(s.scroll).unwrap_or(i32::MAX) })
}

fn keep_place(d: &Dialog, tab: &str, shown: &str, scroll: i32) {
	d.keep_place(&crate::reopen::Spot { tab: tab.to_string(), shown: shown.to_string(), scroll: i64::from(scroll) });
}

fn session_check_ms() -> u32 {
	u32::try_from(tukzmon_core::remote::CHECK_EVERY.as_millis()).unwrap_or(u32::MAX)
}

fn reset_history(d: &Dialog) -> String {
	d.reset_history().err().unwrap_or_default()
}

fn reset_deletes_saved(d: &Dialog) -> bool {
	d.reset_deletes_saved()
}

fn search_hits(d: &Dialog, query: &str) -> Vec<ffi::SearchHit> {
	let utf16 = |text: &str, at: usize| i32::try_from(text[..at].encode_utf16().count()).unwrap_or(i32::MAX);
	crate::search::find(d, query)
		.into_iter()
		.map(|h| {
			let part = &h.parts[h.marked];
			let (tab, id) = match h.to {
				Target::Tab(t) => (t, String::new()),
				Target::Row(i) => {
					let s = &d.spec().settings[i];
					(s.tab, s.id.clone())
				}
			};
			ffi::SearchHit { tab: i32::try_from(tab).unwrap_or(-1), id, marks: h.marks.iter().flat_map(|&(a, b)| [utf16(part, a), utf16(part, b)]).collect(), marked: i32::try_from(h.marked).unwrap_or(-1), parts: h.parts }
		})
		.collect()
}

fn live_clear(l: &mut Live) {
	l.clear();
}

fn live_skip(l: &mut Live, secs: f64) {
	l.skip(secs);
}

fn live_new(d: &Dialog) -> Box<Live> {
	Box::new(Live::new(d.look()))
}

fn live_look(l: &mut Live, d: &Dialog) {
	l.set_look(d.look());
}

fn live_sample(l: &mut Live) -> u32 {
	l.tick()
}

fn live_read(l: &Live, name: &str) -> bool {
	l.read(name)
}

fn live_width(l: &Live, name: &str) -> u32 {
	l.width(name)
}

fn live_draw<'a>(l: &'a mut Live, name: &str, w: usize, h: usize, scale: usize) -> &'a [u32] {
	l.render(name, w, h, scale)
}

fn live_tip(l: &Live, name: &str, w: usize, h: usize, scale: usize) -> String {
	l.hover_tip(name, w, h, scale)
}

fn live_hover(l: &mut Live, name: &str, x: usize, w: usize) -> bool {
	l.hover(name, Some(x), w)
}

fn live_leave(l: &mut Live) -> bool {
	l.hover("", None, 0)
}

/// GTK wraps its tooltips at 70 characters, so the panel's tips and these match.
pub const TIP_CHARS: usize = 70;

fn wrap_tip(text: &str) -> String {
	wrapped(text, TIP_CHARS)
}

/// Breaks each line of `text` longer than `width` characters between words.
/// Shorter lines, and the breaks already there, are kept as they are, so a
/// wrapped text wraps to itself. A word longer than `width` gets a line of
/// its own.
pub fn wrapped(text: &str, width: usize) -> String {
	let mut out = String::with_capacity(text.len() + text.len() / width.max(1));
	for (i, line) in text.split('\n').enumerate() {
		if i > 0 {
			out.push('\n');
		}
		if line.chars().count() <= width {
			out.push_str(line);
			continue;
		}
		let mut used = 0;
		for word in line.split_whitespace() {
			let n = word.chars().count();
			if used > 0 && used + 1 + n > width {
				out.push('\n');
				used = 0;
			} else if used > 0 {
				out.push(' ');
				used += 1;
			}
			out.push_str(word);
			used += n;
		}
	}
	out
}

fn live_moving(l: &Live, name: &str) -> bool {
	l.moving(name)
}

fn frames_apart(hz: f64) -> u32 {
	tukzmon_core::frames_apart(hz)
}

/// Shows the window until it closes, or saves pictures of it to `snapshot`
/// when that isn't "". Returns the exit code.
pub fn run(d: &mut Dialog, snapshot: &str) -> i32 {
	ffi::run_dialog(d, snapshot)
}

/// A message box for a settings file that can't be read.
pub fn say_unreadable(text: &str) {
	ffi::say_unreadable(text);
}

#[cfg(test)]
mod tests {
	use super::*;
	use std::fmt::Write as _;
	use tukzmon_core::config::THEME;

	type QtJob = Box<dyn FnOnce() + Send>;

	// Runs a test that builds a QApplication on one shared thread. Qt ties its
	// plugins to the thread that first loaded them, so an app on another thread
	// warns on every plugin lookup. One thread also means one app at a time,
	// the reason is because 2 tests' windows crash each other.
	fn on_qt(test: impl FnOnce() + Send + 'static) {
		static QT: std::sync::OnceLock<Option<std::sync::mpsc::Sender<QtJob>>> = std::sync::OnceLock::new();
		let jobs = QT.get_or_init(|| {
			let (jobs, queue) = std::sync::mpsc::channel::<QtJob>();
			let spawned = std::thread::Builder::new().name("qt".into()).spawn(move || {
				for job in queue {
					job();
				}
			});
			spawned.is_ok().then_some(jobs)
		});
		let (done, result) = std::sync::mpsc::channel();
		let job: QtJob = Box::new(move || {
			let _ = done.send(std::panic::catch_unwind(std::panic::AssertUnwindSafe(test)));
		});
		let sent = jobs.as_ref().is_some_and(|jobs| jobs.send(job).is_ok());
		assert!(sent, "the Qt test thread didn't start");
		match result.recv() {
			Ok(Ok(())) => {}
			Ok(Err(panic)) => std::panic::resume_unwind(panic),
			Err(std::sync::mpsc::RecvError) => panic!("the Qt test thread stopped"),
		}
	}

	// Test ID: defw3
	#[test]
	fn tips_wrap_keep_words() {
		let short = "User 30%  System 10%\nNice 0%";
		assert_eq!(wrapped(short, 70), short);
		assert_eq!(wrapped("aa bb cc", 5), "aa bb\ncc");
		assert_eq!(wrapped("a\n\nbb cc dd", 5), "a\n\nbb cc\ndd");
		assert_eq!(wrapped("abcdefgh ij", 5), "abcdefgh\nij");
		assert_eq!(wrapped("", 5), "");
		let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tips_never_written.shcl", std::process::id()));
		let d = Dialog::open(path).unwrap();
		let mut long = 0;
		for r in dialog_rows(&d) {
			let tip = row_state(&d, &r.id).tip;
			let w = wrap_tip(&tip);
			long += usize::from(tip.lines().any(|l| l.chars().count() > TIP_CHARS));
			assert!(w.lines().all(|l| l.chars().count() <= TIP_CHARS || !l.contains(' ')), "{}: {w}", r.id);
			let words = |t: &str| t.split_whitespace().map(str::to_owned).collect::<Vec<_>>();
			assert_eq!(words(&w), words(&tip), "{}", r.id);
			assert_eq!(w.matches("\n\n").count(), tip.matches("\n\n").count(), "{}", r.id);
			assert_eq!(wrap_tip(&w), w, "{}", r.id);
		}
		assert!(long > 10, "only {long} tips needed wrapping");
	}

	// Test ID: der3b
	#[test]
	fn rows_have_own_tips() {
		let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_every_row_tipped_never_written.shcl", std::process::id()));
		let d = Dialog::open(path).unwrap();
		// row_state adds the slider range to a tip, so read the spec's own
		let bare: Vec<_> = d.spec().settings.iter().filter(|s| !matches!(s.control, Control::Heading | Control::None)).filter(|s| s.tip.trim().is_empty()).map(|s| s.id.as_str()).collect();
		assert!(bare.is_empty(), "no tip: {bare:?}");
		assert!(d.spec().settings.iter().any(|s| s.control == Control::Color));
	}

	// Test ID: dendh
	#[test]
	fn rows_send_kind_and_percents() {
		let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_kinds_never_written.shcl", std::process::id()));
		let mut d = Dialog::open(path).unwrap();
		let rows = dialog_rows(&d);
		let kind = |id: &str| rows.iter().find(|r| r.id == id).unwrap().control;
		assert_eq!(kind("cpu_mode"), ffi::ControlKind::Radio);
		assert_eq!(kind("back_bottom"), ffi::ControlKind::Color);
		assert_eq!(kind("back_all"), ffi::ControlKind::Checkbox);
		assert_eq!(kind("border"), ffi::ControlKind::Slider);
		assert_eq!(kind("disk_drives"), ffi::ControlKind::Text);
		for k in [ffi::ControlKind::Heading, ffi::ControlKind::Number, ffi::ControlKind::Dropdown] {
			assert!(rows.iter().any(|r| r.control == k), "{k:?}");
		}
		assert!(d.pick_open("back_bottom"));
		let p = pick_state(&d);
		let hsv = d.pick_hsv().unwrap();
		assert_eq!(p.labels.len(), Field::ALL.len());
		assert_eq!(p.percents.len(), Field::ALL.len() - 1, "all but the hex box");
		for (f, n) in Field::ALL.iter().zip(&p.percents) {
			assert_eq!(f.percent(hsv), Some(*n), "{f:?}");
		}
		assert_eq!(p.labels.last().map(String::as_str), Some(Field::Hex.label()));
		assert_eq!(crate::pick::hex(crate::pick::to_rgb(hsv)), p.hex);
		pick_close(&mut d, false);
	}

	// Test ID: defm1
	#[test]
	fn graph_list_under_graphs() {
		let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_list_never_written.shcl", std::process::id()));
		let d = Dialog::open(path).unwrap();
		let rows = dialog_rows(&d);
		let listed: Vec<&str> = rows.iter().filter(|r| r.in_list).map(|r| r.id.as_str()).collect();
		let mut want: Vec<String> = graph_rows(&d).into_iter().flat_map(|g| [g.show, g.width, g.sample, g.time, g.vertical]).collect();
		want.push(crate::dialog::ORDER.to_string());
		assert_eq!(listed, want);
		// qt.cpp puts the list where its first row would be
		let first = rows.iter().position(|r| r.in_list).unwrap();
		assert_eq!(rows[first - 1].id, "graphshead");
		assert!(rows.iter().filter(|r| r.in_list).all(|r| r.tab == rows[first].tab));
	}

	// Test ID: defmk
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn longest_graph_sets_column() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_places_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// at 100 px, a width in percent is the same number
			d.set("width", &Value::Float(100.0));
			d.set("cpu_width", &Value::Float(40.0));
			d.set("mem_width", &Value::Float(100.0));
			let rows = graph_rows(&d);
			let places = ffi::graph_list_places(&mut d);
			assert_eq!(places.len(), rows.len() * 3);
			let at = |i: usize| &places[i * 3..i * 3 + 3];
			let width_of = |name: &str| at(rows.iter().position(|r| r.name == name).unwrap())[0];
			assert_eq!(width_of("cpu"), 40);
			if tukzmon_core::Graph::memory(tukzmon_core::config::Look::default()).is_some() {
				assert_eq!(width_of("mem"), 100);
			}
			let widest = (0..rows.len()).map(|i| at(i)[0]).max().unwrap();
			for (i, row) in rows.iter().enumerate() {
				assert_eq!(at(i)[1], at(0)[1], "{}", row.name);
				assert_eq!(at(i)[2], at(0)[2], "{}", row.name);
				assert!(at(i)[2] >= at(i)[1] + widest, "{places:?}");
			}
			// past the window's room it's squeezed, not cut
			d.set("cpu_width", &Value::Float(1000.0));
			let places = ffi::graph_list_places(&mut d);
			let cpu = rows.iter().position(|r| r.name == "cpu").unwrap();
			assert_eq!(places[cpu * 3], 512);
		});
	}

	// Test ID: defma
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn row_greyed_when_switch_off() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_greyed_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let shown: Vec<String> = dialog_rows(&d).into_iter().filter(|r| r.control != ffi::ControlKind::Heading).map(|r| r.id).collect();
			let gates: Vec<String> = d.spec().settings.iter().filter_map(|s| s.gate.clone()).collect();
			let want = |d: &Dialog| -> Vec<String> { shown.iter().filter(|id| !d.state(id).counts).cloned().collect() };
			// Default has the disk graph and both overrides on, and network off
			assert_eq!(want(&d), ["net_split"]);
			assert_eq!(ffi::greyed_rows(&mut d), want(&d));
			for g in &gates {
				d.set(g, &Value::Bool(false));
			}
			let off = want(&d);
			assert!(off.iter().any(|o| o == "max_days"));
			// a hidden graph's width and time axis can still be set
			for id in ["spikes", "cpu_width", "mem_time"] {
				assert!(!off.iter().any(|o| o == id), "{id}");
			}
			assert_eq!(ffi::greyed_rows(&mut d), off);
		});
	}

	// Test ID: dg3pz
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn greyed_tips_start_with_why() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_greyed_tips_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let gates: Vec<String> = d.spec().settings.iter().filter_map(|s| s.gate.clone()).collect();
			for g in &gates {
				d.set(g, &Value::Bool(false));
			}
			assert!(!d.state("border_color").counts && !d.state("max_days").counts);
			assert_eq!(ffi::greyed_tips_without_why(&mut d), Vec::<String>::new());
		});
	}

	// Test ID: df3nj
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn remote_greys_rates_and_scrolling() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_remote_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			d.watch_session(tukzmon_core::remote::Watch::fixed(tukzmon_core::remote::Session::Remote));
			let mut want: Vec<String> = dialog_rows(&d).into_iter().filter(|r| r.control != ffi::ControlKind::Heading).map(|r| r.id).filter(|id| tukzmon_core::config::calmed_id(id) || id == "net_split").collect();
			let mut greyed = ffi::greyed_rows(&mut d);
			want.sort();
			greyed.sort();
			// every graph's sample cell in the graph list, and both General rows
			assert!(want.len() > 10, "{want:?}");
			assert_eq!(greyed, want);
		});
	}

	// Test ID: dee9q
	#[test]
	fn theme_recolors_sub_tabs() {
		let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_never_written.shcl", std::process::id()));
		let mut d = Dialog::open(path).unwrap();
		let tabs = dialog_tabs(&d);
		let rows = dialog_rows(&d);
		let choosers: Vec<&ffi::RowInfo> = rows.iter().filter(|r| r.chooser).collect();
		assert_eq!(choosers.len(), 1);
		assert_eq!(choosers[0].id, "theme");
		// qt.cpp keeps a tab's own rows, the buttons with them, over its sub-tabs
		let top = choosers[0].tab;
		assert_eq!(tabs[top as usize].parent, -1);
		let subs: Vec<i32> = (0..tabs.len()).filter(|&i| tabs[i].parent == top).map(|i| i as i32).collect();
		let names: Vec<&str> = subs.iter().map(|&t| tabs[t as usize].label.as_str()).collect();
		for want in ["Colors", "Outline"] {
			assert!(names.contains(&want), "{names:?}");
		}
		let tab_of = |id: &str| rows.iter().find(|r| r.id == id).unwrap().tab;
		// owned, since the picks below borrow d mutably
		let group = d.spec().group(THEME).unwrap().clone();
		for r in rows.iter().filter(|r| subs.contains(&r.tab) && r.control == ffi::ControlKind::Color) {
			assert!(group.members.contains(&r.id), "{}", r.id);
		}
		for id in &group.members {
			assert!(subs.contains(&tab_of(id)), "{id}");
		}
		let before: Vec<String> = group.members.iter().map(|id| d.state(id).text).collect();
		let mut moved: Vec<i32> = Vec::new();
		for p in group.presets.listed() {
			assert!(d.set_text("theme", &p.key), "{}", p.key);
			for (id, was) in group.members.iter().zip(&before) {
				let want = p.values.get(id);
				let want = want.unwrap_or_else(|| panic!("{} has no {id}", p.key));
				let now = d.state(id).text;
				assert_eq!(now, tukzmon_core::config::theme_text(want), "{} {id}", p.key);
				if now != *was {
					moved.push(tab_of(id));
				}
			}
		}
		for &t in &subs {
			assert!(moved.contains(&t), "{}", tabs[t as usize].label);
		}
	}

	// Test ID: defwx
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn sub_tab_nesting() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tabs_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tabs = dialog_tabs(&d);
			let rows = dialog_rows(&d);
			let shown = ffi::tabs_shown(&mut d);
			let lines: Vec<&str> = shown.iter().map(|t| t.label.trim_start()).collect();
			let want: Vec<&str> = tabs.iter().map(|t| t.label.as_str()).collect();
			assert_eq!(lines, want);
			let indent = |i: usize| shown[i].label.len() - shown[i].label.trim_start().len();
			let top = rows.iter().find(|r| r.chooser).unwrap().tab;
			let subs: Vec<usize> = (0..tabs.len()).filter(|&i| tabs[i].parent == top).collect();
			assert!(subs.len() > 1, "{want:?}");
			// Themes on its own shows its first tab
			assert_eq!(shown[top as usize].rows, shown[subs[0]].rows);
			for &s in &subs {
				assert!(s > top as usize && indent(s) > indent(top as usize), "{}", shown[s].label);
				let on = &shown[s].rows;
				// the theme's own row stays on top of every sub-tab
				assert!(on.iter().any(|id| id == "theme"), "{}", tabs[s].label);
				let tab_of = |id: &str| rows.iter().find(|r| r.id == id).unwrap().tab;
				assert!(on.iter().any(|id| tab_of(id) == s as i32), "{}", tabs[s].label);
				for id in on {
					let t = tab_of(id) as usize;
					assert!(t == s || t == top as usize, "{} shows {id}", tabs[s].label);
				}
			}
		});
	}

	// Test ID: dejmn
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn theme_and_sub_tab_lit() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tabs_lit_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tabs = dialog_tabs(&d);
			let shown = ffi::tabs_shown(&mut d);
			let at = |name: &str| tabs.iter().position(|t| t.label == name).unwrap();
			let dim = |name: &str| shown[at(name)].dim.clone();
			// Themes picked lights the first sub-tab, which it shows, dimmer
			assert_eq!(dim("Themes"), ["Colors"]);
			// a sub-tab picked keeps Themes lit
			assert_eq!(dim("Colors"), ["Themes"]);
			assert_eq!(dim("Outline"), ["Themes"]);
			// a tab with none under it lights nothing else
			for tab in ["General", "Graphs"] {
				assert!(dim(tab).is_empty(), "{tab}: {:?}", dim(tab));
			}
		});
	}

	// Test ID: dfxv0
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn themes_reopens_last_sub_tab() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_last_sub_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let picks = ["Themes", "Outline", "General", "Themes", "Colors", "Graphs", "Themes"];
			let got = ffi::tabs_picked(&mut d, &picks.join(","));
			let seen: Vec<(String, Vec<String>)> = got.iter().map(|t| (t.label.trim().to_string(), t.dim.clone())).collect();
			let want = [("Themes", "Colors"), ("Outline", "Themes"), ("General", ""), ("Themes", "Outline"), ("Colors", "Themes"), ("Graphs", ""), ("Themes", "Colors")];
			for ((label, dim), (want_label, want_dim)) in seen.iter().zip(want) {
				assert_eq!(label, want_label, "{seen:?}");
				let want_dim: Vec<&str> = [want_dim].into_iter().filter(|w| !w.is_empty()).collect();
				assert_eq!(dim, &want_dim, "{seen:?}");
			}
			// and the page under it is Outline's, with the theme's rows on top
			let tab_of = |id: &str| d.spec().get(id).map(|s| s.tab);
			let tabs = dialog_tabs(&d);
			let outline = tabs.iter().position(|t| t.label == "Outline");
			assert!(got[3].rows.iter().any(|id| tab_of(id) == outline), "{:?}", got[3].rows);
			assert!(got[3].rows.iter().any(|id| id == THEME), "{:?}", got[3].rows);
		});
	}

	// Test ID: dekn9
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn graph_list_own_tab() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_graphs_tab_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tabs = dialog_tabs(&d);
			let rows = dialog_rows(&d);
			let shown = ffi::tabs_shown(&mut d);
			let on = |name: &str| {
				let at = tabs.iter().position(|t| t.label == name).unwrap();
				shown[at].rows.clone()
			};
			let listed: Vec<String> = rows.iter().filter(|r| r.in_list && r.id != "graph_order").map(|r| r.id.clone()).collect();
			assert!(listed.iter().any(|id| id == "cpu_width"), "{listed:?}");
			assert_eq!(on("Graphs"), listed);
			for (t, tab) in shown.iter().enumerate() {
				if tabs[t].label != "Graphs" {
					for id in &tab.rows {
						assert!(!listed.contains(id), "{} shows {id}", tabs[t].label);
					}
				}
			}
			// what every graph shares stays on General
			for id in ["width", "time_axis", "sample_ms", "border", "disk_drives", "keep_history"] {
				assert!(on("General").iter().any(|r| r == id), "{id}");
			}
		});
	}

	// Test ID: dekna
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn inset_parts_darker() {
		on_qt(|| {
			// WCAG's relative luminance, from "#rrggbb"
			let lum = |hex: &str| {
				let v = u32::from_str_radix(&hex[1..], 16).unwrap();
				[16, 8, 0]
					.iter()
					.zip([0.2126, 0.7152, 0.0722])
					.map(|(shift, k)| {
						let c = f64::from((v >> shift) & 0xff) / 255.0;
						let lin = if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) };
						k * lin
					})
					.sum::<f64>()
			};
			for dark in [false, true] {
				let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_shades_never_written.shcl", std::process::id()));
				let mut d = Dialog::open(path).unwrap();
				let got = ffi::page_shades(&mut d, dark);
				let window = got[0].as_str();
				assert_eq!(got.len(), dialog_tabs(&d).len() + 1, "{got:?}");
				for line in &got[1..] {
					let v: Vec<&str> = line.split(' ').collect();
					let (scroll, tabs, rest) = (v[v.len() - 3], v[v.len() - 2], v[v.len() - 1]);
					assert_eq!(tabs, scroll, "dark: {dark}, {line}");
					// a dark theme's own window color is the darker end
					assert_eq!(scroll == window, dark, "dark: {dark}, {line}");
					let (a, b) = (lum(scroll), lum(rest));
					let ratio = (a.max(b) + 0.05) / (a.min(b) + 0.05);
					assert!((1.05..1.3).contains(&ratio), "dark: {dark}, {line}, contrast {ratio:.3}");
					assert!(a < b, "dark: {dark}, {line}");
				}
			}
		});
	}

	// Test ID: dejad
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn moved_graph_keeps_picked_tab() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tab_move_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tabs = dialog_tabs(&d);
			let last = graph_rows(&d).len() - 1;
			let shown = ffi::tabs_after_move(&mut d, "Colors", last, 0);
			assert_eq!(shown[0].label.trim_start(), "Colors");
			let lines: Vec<&str> = shown[1..].iter().map(|t| t.label.trim_start()).collect();
			let want: Vec<&str> = tabs.iter().map(|t| t.label.as_str()).collect();
			assert_eq!(lines, want);
			let at = |name: &str| lines.iter().position(|l| *l == name).unwrap();
			assert_eq!(shown[0].rows, shown[1 + at("Colors")].rows);
			// Themes on its own shows the first tab under it
			assert_eq!(shown[1 + at("Themes")].rows, shown[1 + at("Colors")].rows);
		});
	}

	// Test ID: dejmb
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn sections_follow_move() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_sections_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let last = graph_rows(&d).len() - 1;
			let placed = ffi::sections_after_move(&mut d, last, 0);
			let names: Vec<&str> = placed.iter().map(|p| p.split(' ').next().unwrap()).collect();
			let want = d.section_order();
			assert_eq!(names, want);
			assert_eq!(names[0], "battery");
			for p in &placed {
				let v: Vec<i64> = p.split(' ').skip(1).map(|n| n.parse().unwrap()).collect();
				// what's beside starts right of where the main colors end
				assert!(v[0] > 0 && v[1] > v[0], "{p}");
			}
		});
	}

	// Test ID: defwy
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn button_set() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_buttons_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::bottom_buttons(&mut d), ["Reset history", "&Cancel", "&Apply", "&OK"]);
		});
	}

	// Test ID: dep3y
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn button_text_padding() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_button_gaps_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got = ffi::button_gaps(&mut d);
			for want in ["Randomize", "&Cancel", "&OK", "&Yes"] {
				assert!(got.iter().any(|g| g.starts_with(&format!("{want} "))), "no {want} in {got:?}");
			}
			for g in &got {
				let mut n = g.rsplitn(3, ' ').map(|v| v.parse::<i32>().unwrap_or(-1));
				let (down, across) = (n.next().unwrap(), n.next().unwrap());
				// BUTTON_PAD_ACROSS and BUTTON_PAD_DOWN in qt.cpp
				assert!(across >= 12 && down >= 8, "{g}");
			}
		});
	}

	// Test ID: dep6m
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn button_heights_equal() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_button_heights_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got = ffi::button_heights(&mut d);
			for want in ["Randomize", "Reset history", "&OK", "&Yes"] {
				assert!(got.iter().any(|g| g.starts_with(&format!("{want} "))), "no {want} in {got:?}");
			}
			let height = |g: &String| g.rsplit(' ').next().unwrap().parse::<i32>().unwrap();
			let first = height(&got[0]);
			assert!(got.iter().all(|g| height(g) == first), "{got:?}");
		});
	}

	// Test ID: der2t
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn rule_under_other_headings() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_page_heads_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got = ffi::page_heads(&mut d);
			assert_eq!(got.len(), dialog_tabs(&d).len(), "{got:?}");
			for line in &got {
				let v: Vec<&str> = line.split('|').collect();
				let heads: Vec<&str> = v[1].split(';').filter(|h| !h.is_empty()).collect();
				assert!(!heads.contains(&v[0]), "{line}");
				assert_eq!(v[2], heads.len().to_string(), "{line}");
			}
			let graphs = got.iter().find(|l| l.starts_with("Graphs|")).unwrap();
			assert_eq!(graphs, "Graphs||0");
			for tab in ["Colors|", "Outline|"] {
				assert!(got.iter().any(|l| l.starts_with(tab)), "no {tab} in {got:?}");
			}
		});
	}

	// Test ID: der32
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn general_tab_order() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_general_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let heads = ffi::page_heads(&mut d);
			let general = heads.iter().find(|l| l.starts_with("General|")).unwrap();
			let mut got: Vec<&str> = general.split('|').nth(1).unwrap().split(';').collect();
			got.sort_unstable();
			assert_eq!(got, ["Misc", "Size", "Time axis", "Timespan", "Vertical axis"], "{general}");
			let spots = ffi::row_spots(&mut d);
			let mid = |id: &str| -> i32 {
				let line = spots.iter().find(|l| l.split(' ').next() == Some(id)).unwrap_or_else(|| panic!("no {id} in {spots:?}"));
				line.split(' ').nth(2).unwrap().parse().unwrap()
			};
			let order = ["width", "border", "time_axis", "hover_time", "vertical_axis", "keep_history", "disk_drives", "net_split"];
			for pair in order.windows(2) {
				assert!(mid(pair[0]) < mid(pair[1]), "{pair:?} in {spots:?}");
			}
		});
	}

	// Test ID: der33
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn max_age_placement() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_same_line_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let spots = ffi::row_spots(&mut d);
			let spot = |id: &str| -> Vec<i32> {
				let line = spots.iter().find(|l| l.split(' ').next() == Some(id)).unwrap_or_else(|| panic!("no {id} in {spots:?}"));
				line.split(' ').skip(1).map(|n| n.parse().unwrap()).collect()
			};
			let (keep, days) = (spot("keep_history"), spot("max_days"));
			let (hours, minutes) = (spot("max_hours"), spot("max_minutes"));
			assert!(days[1] > keep[1] + 2, "{keep:?} {days:?}");
			assert!(days[0] >= keep[0], "{keep:?} {days:?}");
			// left to right on one line: days, hours, minutes, each box
			// before its own revert
			for (left, right) in [(&days, &hours), (&hours, &minutes)] {
				assert!((left[1] - right[1]).abs() <= 2, "{spots:?}");
				assert!(right[0] > left[3], "{spots:?}");
			}
			assert!(minutes[0] > hours[4] && minutes[4] > minutes[3], "{spots:?}");
			// the rest of the page keeps its label column
			assert_eq!(spot("width")[0], keep[0], "{spots:?}");
		});
	}

	/// A tab's row spots by id, as numbers.
	fn spots_by_id(spots: &[String]) -> Vec<(String, Vec<i32>)> {
		spots
			.iter()
			.map(|l| {
				let mut words = l.split(' ');
				let id = words.next().unwrap_or_default().to_string();
				(id, words.filter_map(|n| n.parse().ok()).collect())
			})
			.collect()
	}

	/// One row's numbers from `spots_by_id`.
	fn spot_of(spots: &[(String, Vec<i32>)], id: &str) -> Vec<i32> {
		spots.iter().find(|(k, _)| k == id).map_or_else(|| panic!("no {id} in {spots:?}"), |(_, v)| v.clone())
	}

	/// The rows that share a line on General, each line left to right.
	fn shared_lines(d: &Dialog) -> Vec<Vec<ffi::RowInfo>> {
		let mut lines: Vec<Vec<ffi::RowInfo>> = Vec::new();
		let mut last: Option<ffi::RowInfo> = None;
		for r in dialog_rows(d) {
			if r.control == ffi::ControlKind::Heading {
				last = None;
				continue;
			}
			if r.same_line {
				if let Some(first) = last.take() {
					lines.push(vec![first]);
				}
				if let Some(line) = lines.last_mut() {
					line.push(r);
				}
				continue;
			}
			last = Some(r);
		}
		lines
	}

	// Test ID: dfjv7
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn shared_line_reverts_by_their_boxes() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_shared_reverts_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let lines = shared_lines(&d);
			assert!(lines.len() >= 2, "{lines:?}");
			let spots = spots_by_id(&ffi::row_spots(&mut d));
			let spot = |id: &str| spot_of(&spots, id);
			for line in &lines {
				let at: Vec<Vec<i32>> = line.iter().map(|r| spot(&r.id)).collect();
				for (r, a) in line.iter().zip(&at) {
					let (right, revert) = (a[3], a[4]);
					assert!(revert >= right && revert - right <= 12, "{} {a:?} in {spots:?}", r.id);
				}
				// and each revert before the next one's label
				for pair in at.windows(2) {
					assert!(pair[0][4] < pair[1][0], "{pair:?}");
				}
			}
		});
	}

	// Test ID: dfjv8
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn line_label_in_label_column() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_line_label_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let lines = shared_lines(&d);
			let spots = spots_by_id(&ffi::row_spots(&mut d));
			let spot = |id: &str| spot_of(&spots, id);
			// where every other row's label and control start
			let (labels, controls) = (spot("width")[0], spot("width")[2]);
			for line in &lines {
				let first = &line[0];
				assert!(!first.line_label.is_empty(), "{first:?}");
				let a = spot(&first.id);
				let lead = a[5];
				assert!(lead >= labels && lead < controls, "{a:?}");
				for r in line {
					let a = spot(&r.id);
					assert!(a[0] >= controls && a[0] < a[2], "{} {a:?}", r.id);
					assert!(r.label.starts_with(|c: char| c.is_uppercase()), "{}", r.label);
				}
			}
			// a row with no line label has none drawn
			assert_eq!(spot("keep_history")[5], -1);
		});
	}

	// Test ID: dfjv9
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn short_control_revert_beside_it() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_short_reverts_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let rows = dialog_rows(&d);
			let mut short = 0;
			for tab in ["General", "Outline"] {
				let spots = spots_by_id(&ffi::tab_row_spots(&mut d, tab));
				let mut edge = Vec::new();
				for (id, a) in &spots {
					let r = rows.iter().find(|r| &r.id == id).unwrap();
					let (right, revert) = (a[3], a[4]);
					// sliders and text boxes take the width, and theirs line up at the edge
					if matches!(r.control, ffi::ControlKind::Slider | ffi::ControlKind::Text) {
						edge.push(revert);
						continue;
					}
					assert!(revert >= right && revert - right <= 12, "{tab}: {id} {a:?}");
					short += 1;
				}
				assert!(!edge.is_empty(), "{tab}: {spots:?}");
				assert!(edge.iter().all(|&x| x == edge[0]), "{tab}: {spots:?}");
				let most = spots.iter().map(|(_, a)| a[4]).max().unwrap();
				assert_eq!(edge[0], most, "{tab}: {spots:?}");
			}
			assert!(short >= 10, "{short}");
		});
	}

	// Test ID: der3q
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn vertical_scale_beside_time_axis() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_vertical_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let cells = ffi::list_cells(&mut d);
			assert_eq!(cells.len(), tukzmon_core::config::Which::ALL.len(), "{cells:?}");
			for line in &cells {
				let at: Vec<i32> = line.split(' ').skip(1).map(|n| n.parse().unwrap()).collect();
				assert_eq!(at.len(), 16, "{line}");
				// time axis, vertical scale, revert
				let (time, vertical, revert) = ((at[8], at[9]), (at[10], at[11]), (at[12], at[13]));
				assert!(time.0 < vertical.0 && vertical.0 < revert.0, "{line}");
				assert!((time.1 - vertical.1).abs() <= 2, "{line}");
			}
		});
	}

	// Test ID: desem
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn revert_beside_box() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_colors_revert_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let spots = ffi::colors_row_spots(&mut d);
			let mut seen = 0;
			for line in &spots {
				let mut words = line.split(' ');
				let id = words.next().unwrap();
				let at: Vec<i32> = words.map(|n| n.parse().unwrap()).collect();
				// the theme's revert follows its buttons rather than a color
				if id == "theme" {
					continue;
				}
				let (right, revert) = (at[3], at[4]);
				assert!(revert >= right && revert - right <= 12, "{line}");
				seen += 1;
			}
			// every graph's mode and at least its background's 3
			assert!(seen >= tukzmon_core::config::Which::ALL.len() * 4, "{spots:?}");
		});
	}

	// Test ID: der2v
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn irreversible_questions_default_no() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_questions_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::question_defaults(&mut d), ["Delete theme No", "Reset history No", "yes 00"]);
		});
	}

	// Test ID: df3ar
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn picker_controls_have_tips() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_picker_tips_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tips = ffi::picker_tips(&mut d);
			// the square, the strip, the 5 percent boxes, hex, Cancel and OK
			assert_eq!(tips.len(), 10, "{tips:?}");
			for t in &tips {
				let (_, tip) = t.split_once('|').unwrap();
				assert!(tip.ends_with('.'), "{t}");
			}
		});
	}

	// Test ID: df3as
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn failure_box_wording() {
		on_qt(|| {
			let dir = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_failure_boxes", std::process::id()));
			let path = dir.join("plugin-1.shcl");
			assert!(!dir.exists(), "{} is left from another run", dir.display());
			let mut d = Dialog::open(path.clone()).unwrap();
			// a folder where the file goes, so the save can't read it
			std::fs::create_dir_all(&path).unwrap();
			let boxes = ffi::failure_boxes(&mut d);
			let _ = std::fs::remove_dir_all(&dir);
			let unchanged = "A theme needs a name.\n\nNothing was changed.";
			assert_eq!(boxes.len(), 4, "{boxes:?}");
			assert_eq!(boxes[0], format!("Theme wasn't saved|{unchanged}"));
			assert_eq!(boxes[1], format!("Theme wasn't renamed|{unchanged}"));
			assert!(boxes[2].starts_with("Settings weren't saved|"), "{}", boxes[2]);
			assert!(boxes[2].ends_with("\n\nNothing was changed."), "{}", boxes[2]);
			assert_eq!(boxes[3], "saved 0");
		});
	}

	// Test ID: dg3py
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn boxes_show_names_as_typed() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_boxes_as_typed_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// 0 is Qt::PlainText
			assert_eq!(ffi::boxes_as_typed(&mut d), ["Delete theme|0|Delete the theme <u>Mine</u>?", "Theme wasn't saved|0|There's already a theme called <u>Mine</u>.\n\nNothing was changed.", "Settings can't be read|0|/tmp/<b>x</b>.shcl: Permission denied\n\nNothing was changed."]);
		});
	}

	// Test ID: des4d
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn sigusr1_raises_window() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_wake_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::woken_by_signal(&mut d), ["while open caught", "woken 1", "shown", "after default"]);
		});
	}

	// Test ID: df32n
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn cancel_paths_exit_zero() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_exit_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::exit_on_close(&mut d), ["cancel 0", "esc 0", "close 0"]);
		});
	}

	// Test ID: df35x
	#[test]
	#[cfg_attr(miri, ignore = "it starts Qt in a process of its own")]
	fn no_display_exits_one() {
		use std::os::unix::process::ExitStatusExt;
		const CHILD: &str = "TUKZMON_TEST_NO_DISPLAY";
		if std::env::var_os(CHILD).is_some() {
			say_unreadable("test_tukzmon-settings.shcl: Permission denied");
			return;
		}
		// Qt's failed platform start ends the whole process, so it runs this
		// same test again in one of its own
		let ran = std::process::Command::new(std::env::current_exe().unwrap()).args(["--exact", "bridge::tests::no_display_exits_one", "--test-threads=1", "--nocapture"]).env(CHILD, "1").env("QT_QPA_PLATFORM", "xcb").env_remove("DISPLAY").env_remove("WAYLAND_DISPLAY").output().unwrap();
		assert_eq!((ran.status.code(), ran.status.signal()), (Some(1), None), "{}", String::from_utf8_lossy(&ran.stderr));
	}

	// Test ID: df349
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn qt_quiet_on_threads() {
		for _ in 0..3 {
			let ran = std::thread::spawn(|| {
				on_qt(|| assert_eq!(ffi::qt_warnings(), Vec::<String>::new()));
			})
			.join();
			assert!(ran.is_ok());
		}
	}

	// Test ID: dep6n
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn tab_follows_moved_graph() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tab_walk_never_written.shcl", std::process::id()));
			let last = graph_rows(&Dialog::open(path.clone()).unwrap()).len() - 1;
			// the first with the order moved before the window opens
			for (from, to) in [(2, 2), (last, 0), (1, 3)] {
				for colors in [false, true] {
					let mut d = Dialog::open(path.clone()).unwrap();
					if from == to {
						assert!(d.move_graph(last, 1));
					}
					let got = ffi::tab_walk(&mut d, colors, from, to);
					let want: Vec<String> = if colors { d.section_order() } else { graph_rows(&d).into_iter().map(|r| r.name).collect() };
					assert_eq!(got, want, "{from} to {to}, colors: {colors}");
				}
			}
		});
	}

	/// The stops Tab should make for these rows, in this order: each one's
	/// control while it counts, then its revert while that's live.
	fn stops_for(d: &Dialog, ids: &[String]) -> Vec<String> {
		let mut out = Vec::new();
		for id in ids.iter().filter(|id| d.shown(id)) {
			let s = d.state(id);
			if s.counts {
				out.push(id.clone());
			}
			if s.can_reset {
				out.push(format!("{id} revert"));
			}
		}
		out
	}

	/// `tab_chain`'s stops, with a row's parts in a row as one stop.
	fn chain_on(d: &mut Dialog, tab: &str) -> Vec<String> {
		let mut got = ffi::tab_chain(d, tab);
		got.dedup();
		got
	}

	// Test ID: dfxv1
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn tab_follows_layout() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_tab_chain_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// live reverts on a line of 3 boxes, a slider and a dropdown
			for (id, v) in [("max_days", 3.0), ("max_hours", 2.0), ("max_minutes", 5.0), ("width", 120.0)] {
				assert!(d.set(id, &Value::Float(v)), "{id}");
			}
			assert!(d.set_text("time_axis", "linear"));
			let rows = dialog_rows(&d);
			let tabs = dialog_tabs(&d);
			let tab = |name: &str| tabs.iter().position(|t| t.label == name).unwrap() as i32;
			let on = |t: i32| -> Vec<String> { rows.iter().filter(|r| r.tab == t && r.control != ffi::ControlKind::Heading && !r.in_list).map(|r| r.id.clone()).collect() };
			let ends = ["Reset history", "Cancel", "Apply", "OK"];
			let mut want = vec!["search".to_string(), "tabs".to_string()];
			want.extend(stops_for(&d, &on(tab("General"))));
			want.extend(ends.iter().map(ToString::to_string));
			let got = chain_on(&mut d, "General");
			assert_eq!(got, want);
			let line = ["max_days", "max_days revert", "max_hours", "max_hours revert"];
			assert!(got.windows(4).any(|w| w == line), "{got:?}");

			// on Colors, the theme's line, then each section in the graph
			// order: its mode, its left column down, then its right column
			let mut d = Dialog::open(d.path().to_path_buf()).unwrap();
			let order = d.section_order();
			let (left, right): (Vec<&ffi::RowInfo>, Vec<&ffi::RowInfo>) = rows.iter().filter(|r| r.section == order[0] && r.control == ffi::ControlKind::Color).partition(|r| !r.beside);
			for r in [left[0], right[0]] {
				assert!(d.set_text(&r.id, "#123456"), "{}", r.id);
			}
			let mut want = Vec::new();
			for g in &order {
				let ids = |beside: bool| -> Vec<String> { rows.iter().filter(|r| r.section == *g && r.beside == beside).filter(|r| r.control != ffi::ControlKind::Heading).map(|r| r.id.clone()).collect() };
				want.extend(stops_for(&d, &ids(false)));
				want.extend(stops_for(&d, &ids(true)));
			}
			let got = chain_on(&mut d, "Colors");
			let colors = tab("Colors");
			let page: Vec<String> = got
				.iter()
				.filter(|g| {
					let id = g.split([' ', ':']).next().unwrap_or_default();
					rows.iter().any(|r| r.id == id && r.tab == colors)
				})
				.cloned()
				.collect();
			assert_eq!(page, want, "{got:?}");
			assert_eq!(&got[..3], ["search", "tabs", THEME], "{got:?}");
			assert!(got.ends_with(&ends.map(String::from)), "{got:?}");
			assert!(page.contains(&format!("{} revert", right[0].id)), "{page:?}");
		});
	}

	// Test ID: dfxv3
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn wheel_scrolls_page() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_wheel_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let mut want = Vec::new();
			for focused in ["", " focused"] {
				for what in ["slider", "number", "dropdown"] {
					want.push(format!("{what}{focused} same 1 scrolled 1"));
				}
			}
			assert_eq!(ffi::wheel_steps(&mut d), want);
			assert!(!d.dirty());
		});
	}

	// Test ID: dg4ky
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn wheel_keeps_focus() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_wheel_focus_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// a slider's number box is guarded too
			let mut want: Vec<String> = dialog_rows(&d)
				.iter()
				.flat_map(|r| match r.control {
					ffi::ControlKind::Slider => vec![format!("{} kept", r.id); 2],
					ffi::ControlKind::Number | ffi::ControlKind::Dropdown => vec![format!("{} kept", r.id)],
					_ => vec![],
				})
				.collect();
			let mut got = ffi::wheel_focus(&mut d);
			want.sort();
			got.sort();
			assert_eq!(got, want);
			assert!(!d.dirty());
		});
	}

	// Test ID: dfxv5
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn reopen_goes_back() {
		on_qt(|| {
			let dir = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_reopen_window", std::process::id()));
			assert!(!dir.exists(), "{} is left from another run", dir.display());
			let place = dir.join("state/settings-window.shcl");
			let mut d = Dialog::open(dir.join("never_written.shcl")).unwrap();
			assert_eq!(ffi::opened_at(&mut d), "picked General dim  scroll 0");
			d.keep_place_in(place.clone());
			assert_eq!(ffi::opened_at(&mut d), "picked General dim  scroll 0");
			let at = ffi::close_at(&mut d, "Colors", 300, "");
			assert_eq!(at, 300);
			assert!(place.exists());
			assert_eq!(ffi::opened_at(&mut d), "picked Colors dim Themes scroll 300");
			// results showing at the close don't count, but the tab under them does
			assert_eq!(ffi::close_at(&mut d, "Outline,Themes", 0, "cpu"), 0);
			assert_eq!(ffi::opened_at(&mut d), "picked Themes dim Outline scroll 0");
			// over a minute old, or unreadable, it opens as usual
			ffi::close_at(&mut d, "Colors", 120, "");
			let text = std::fs::read_to_string(&place).unwrap();
			let mut doc = shcl::Document::parse(&text);
			let closed = doc.get_int("closed").unwrap();
			let _ = doc.set_int("closed", closed - 61);
			std::fs::write(&place, doc.to_canonical()).unwrap();
			assert_eq!(ffi::opened_at(&mut d), "picked General dim  scroll 0");
			std::fs::write(&place, "tab: [\n").unwrap();
			assert_eq!(ffi::opened_at(&mut d), "picked General dim  scroll 0");
			std::fs::remove_dir_all(&dir).unwrap();
		});
	}

	// Test ID: dep6b
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn slider_track_click() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_slider_clicks_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got: std::collections::HashMap<String, i32> = ffi::slider_clicks(&mut d).iter().filter_map(|s| s.split_once(' ')).map(|(k, v)| (k.to_string(), v.parse().unwrap_or(-1))).collect();
			let near = |k: &str, want: i32| {
				assert!((got[k] - want).abs() <= 20, "{k}: {got:?}");
			};
			assert!(got["handle"] >= got["box"] - 2, "{got:?}");
			near("jump", 800);
			assert_eq!(got["grab"], got["jump"], "a grab moved it: {got:?}");
			near("drag", 500);
		});
	}

	// Test ID: dej8s
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn apply_enables_while_typing() {
		on_qt(|| {
			for number in [false, true] {
				let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_typing_never_written.shcl", std::process::id()));
				let mut d = Dialog::open(path).unwrap();
				assert_eq!(ffi::apply_while_typing(&mut d, number), [false, true, true], "number box: {number}");
			}
		});
	}

	// Test ID: der53
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn no_handlers_on_destroy() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_teardown_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// the box's handler would touch rows already freed
			assert_eq!(ffi::teardown_while_typing(&mut d), [true, true, false]);
		});
	}

	// Test ID: dfxv2
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn click_selects_all() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_click_selects_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::click_selects(&mut d), ["search click 1 again 0 drag 0 kept 1", "number click 1 again 0 drag 0 kept 1", "color click 1 again 0 drag 0 kept 1",]);
		});
	}

	// Test ID: dg3px
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn click_after_arrow_places_caret() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_click_aside_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::click_aside_selects(&mut d), ["search cleared all 0", "number stepped all 0"]);
		});
	}

	// Test ID: der54
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn accessible_names() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_names_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got = ffi::control_names(&mut d);
			let unnamed: Vec<&String> = got.iter().filter(|s| s.split('|').nth(1).unwrap_or_default().is_empty()).collect();
			assert!(unnamed.is_empty(), "{unnamed:?}");
			let count = |class: &str| got.iter().filter(|s| s.starts_with(class)).count();
			for class in ["QSlider", "QDoubleSpinBox", "QComboBox", "QLineEdit", "QToolButton"] {
				assert!(count(class) > 0, "no {class}: {got:?}");
			}
			// a color row names its graph, and so does its picker
			let title = got.iter().find_map(|s| s.strip_prefix("title|")).unwrap();
			let (graph, low) = title.split_once(' ').unwrap();
			assert!(!graph.is_empty() && !low.is_empty(), "{title}");
			for lead in [format!("QLineEdit|{title}"), format!("QPushButton|Pick a color for {title}"), format!("QToolButton|Revert {title}")] {
				assert!(got.contains(&lead), "no {lead}: {got:?}");
			}
			// Qt on Linux names a dropdown by its text, so its label has to be
			// found beside it
			for label in ["Hover shows", "Days"] {
				assert!(got.iter().any(|s| s.ends_with(&format!("|{label}")) && s.matches('|').count() == 2), "no label {label}: {got:?}");
			}
		});
	}

	// Test ID: deqsn
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn enter_activates_default() {
		on_qt(|| {
			// Randomize and Reset history aren't auto default, so the dialog
			// would hand their Enter to OK
			let cases = [("Cancel", ["1", "cancel"], false), ("Apply", ["1", "open"], true), ("Randomize", ["1", "open"], false), ("", ["0", "ok"], true), ("picker Cancel", ["1", "cancel"], false), ("picker OK", ["1", "ok"], false)];
			for (button, want, writes) in cases {
				let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_enter_on_{}.shcl", std::process::id(), button.replace(' ', "_")));
				let mut d = Dialog::open(path.clone()).unwrap();
				d.set("width", &Value::Float(120.0));
				assert_eq!(ffi::enter_on(&mut d, button), want, "{button:?}");
				assert_eq!(path.exists(), writes, "{button:?}");
				if writes {
					std::fs::remove_file(&path).unwrap();
				}
			}
		});
	}

	// Test ID: dfxtz
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn footer_mnemonics() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_footer_keys.shcl", std::process::id()));
			let mut d = Dialog::open(path.clone()).unwrap();
			d.set("width", &Value::Float(120.0));
			let got = ffi::footer_keys(&mut d);
			let mnemonics: Vec<&String> = got.iter().filter(|g| !g.starts_with("Alt+")).collect();
			for (top, key, text) in [("window", "Alt+C", "Cancel"), ("window", "Alt+A", "Apply"), ("window", "Alt+O", "OK"), ("picker", "Alt+C", "Cancel"), ("picker", "Alt+O", "OK")] {
				let on_key: Vec<&&String> = mnemonics.iter().filter(|g| g.starts_with(&format!("{top} {key} "))).collect();
				assert_eq!(on_key, [&&format!("{top} {key} {text}")], "{got:?}");
			}
			let pressed: Vec<&str> = got.iter().filter(|g| g.starts_with("Alt+")).map(String::as_str).collect();
			assert_eq!(pressed, ["Alt+A Apply open", "Alt+C Cancel cancel", "Alt+O OK ok"], "{got:?}");
			assert!(path.exists());
			std::fs::remove_file(&path).unwrap();
		});
	}

	// Test ID: deqsp
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn list_headers_tip_column() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_head_tips_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let tips = ffi::list_head_tips(&mut d);
			assert_eq!(tips.len(), 4, "{tips:?}");
			let rows: Vec<String> = graph_rows(&d).iter().flat_map(|g| [&g.width, &g.sample, &g.time, &g.vertical].map(|id| row_state(&d, id).tip)).collect();
			assert!(rows.len() >= 9, "{rows:?}");
			for t in &tips {
				let (head, tip) = t.split_once(": ").unwrap();
				assert!(tip.contains("each graph"), "{head}: {tip:?}");
				let copied = rows.iter().any(|r| r.contains(tip) || tip.contains(r.as_str()));
				assert!(!copied, "{head}: {tip:?}");
			}
		});
	}

	// Test ID: dej8t
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn empty_checkbox_contrast() {
		on_qt(|| {
			// WCAG's least contrast for the edge of a control
			for dark in [false, true] {
				let c = ffi::empty_box_contrast(dark);
				assert!(c >= 3.0, "dark: {dark}, contrast {c:.2}");
			}
		});
	}

	// Test ID: df3qa
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn greyed_slider_no_accent() {
		on_qt(|| {
			let got = ffi::slider_accent_pixels();
			assert!(got[0] > 50, "the enabled slider shows no accent: {got:?}");
			assert_eq!(got[1], 0, "the greyed slider still shows the accent: {got:?}");
		});
	}

	// Test ID: denaq
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn refresh_restyles_changed_chips() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_chips_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			assert_eq!(ffi::chip_restyles(&mut d, "#123456"), [0, 1]);
		});
	}

	// Test ID: dezcc
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn refresh_sets_changed_tips() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_churn_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let n = ffi::refresh_churn(&mut d, "width", 77.0);
			assert_eq!(n[..2], [0, 0], "tips and layouts with nothing changed");
			// its revert says what it does once there's a change
			assert!(n[2] >= 1, "{n:?}");
		});
	}

	fn median_of(mut v: Vec<f64>) -> f64 {
		v.sort_by(f64::total_cmp);
		v[v.len() / 2]
	}

	// Test ID: denam
	#[test]
	#[ignore = "a timing, run by hand with --ignored --nocapture"]
	fn time_refresh_and_slider() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_timing_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let times = 50;
			let t = ffi::refresh_micros(&mut d, times);
			let rows = dialog_rows(&d);
			let start = std::time::Instant::now();
			for _ in 0..times {
				for r in &rows {
					std::hint::black_box(row_state(&d, &r.id));
				}
			}
			let states = start.elapsed().as_secs_f64() * 1e6 / times as f64;
			let start = std::time::Instant::now();
			for _ in 0..times {
				std::hint::black_box(dialog_rows(&d));
			}
			let built = start.elapsed().as_secs_f64() * 1e6 / times as f64;
			let start = std::time::Instant::now();
			for _ in 0..times {
				std::hint::black_box((graph_rows(&d), section_order(&d)));
			}
			let list = start.elapsed().as_secs_f64() * 1e6 / times as f64;
			let heads: Vec<&ffi::RowInfo> = rows.iter().filter(|r| r.control == ffi::ControlKind::Heading).collect();
			let start = std::time::Instant::now();
			for _ in 0..times {
				for r in &heads {
					std::hint::black_box(row_state(&d, &r.id));
				}
			}
			let head_states = start.elapsed().as_secs_f64() * 1e6 / times as f64;
			let start = std::time::Instant::now();
			for _ in 0..times {
				for r in &heads {
					std::hint::black_box(row_shown(&d, &r.id));
				}
			}
			let head_shown = start.elapsed().as_secs_f64() * 1e6 / times as f64;
			// as typed, a letter at a time
			let typed = "background";
			let start = std::time::Instant::now();
			for _ in 0..times {
				for n in 1..=typed.len() {
					std::hint::black_box(search_hits(&d, &typed[..n]));
				}
			}
			let key = start.elapsed().as_secs_f64() * 1e6 / (times * typed.len()) as f64;
			println!("refresh {:.0} us, slider step {:.0} us, row_state for {} rows {states:.0} us, dialog_rows {built:.0} us, graph list and section order {list:.1} us, row_state for {} headings {head_states:.1} us or row_shown {head_shown:.1} us, search per key {key:.0} us (medians of {times})", median_of(t[..times].to_vec()), median_of(t[times..].to_vec()), rows.len(), heads.len());
		});
	}

	// x, y, width and height
	type Rect = [i32; 4];

	// Opens the window on one offscreen screen of that size, with a frame
	// around the window or none, and gives the screen less its panels, the
	// window with its frame, and each tab's label, view and content.
	fn fit_on(w: u32, h: u32, frame: bool) -> (Rect, Rect, Vec<(String, i32, i32)>) {
		let dir = std::env::temp_dir();
		let screens = dir.join(format!("test_tukzmon-settings_{}_fit_{w}x{h}.json", std::process::id()));
		std::fs::write(&screens, format!(r#"{{"windowFrameMargins": {frame}, "screens": [{{"name": "fit", "x": 0, "y": 0, "width": {w}, "height": {h}, "logicalDpi": 96, "logicalBaseDpi": 96, "dpr": 1}}]}}"#)).unwrap();
		let mut d = Dialog::open(dir.join(format!("test_tukzmon-settings_{}_fit_never_written.shcl", std::process::id()))).unwrap();
		let got = ffi::window_fit(&mut d, screens.to_str().unwrap());
		std::fs::remove_file(&screens).unwrap();
		let rect = |line: &str, what: &str| -> Rect {
			let v: Vec<&str> = line.split(' ').collect();
			assert_eq!(v[0], what, "{got:?}");
			std::array::from_fn(|i| v[i + 1].parse().unwrap())
		};
		let tabs = got[2..]
			.iter()
			.map(|line| {
				let v: Vec<&str> = line.rsplitn(3, ' ').collect();
				(v[2].to_string(), v[1].parse().unwrap(), v[0].parse().unwrap())
			})
			.collect();
		(rect(&got[0], "room"), rect(&got[1], "frame"), tabs)
	}

	// Test ID: desen
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn dropdowns_not_squeezed() {
		on_qt(|| {
			let dir = std::env::temp_dir();
			let screens = dir.join(format!("test_tukzmon-settings_{}_squeezed.json", std::process::id()));
			std::fs::write(&screens, r#"{"windowFrameMargins": false, "screens": [{"name": "big", "x": 0, "y": 0, "width": 1920, "height": 1200, "logicalDpi": 96, "logicalBaseDpi": 96, "dpr": 1}]}"#).unwrap();
			let mut d = Dialog::open(dir.join(format!("test_tukzmon-settings_{}_squeezed_never_written.shcl", std::process::id()))).unwrap();
			let got = ffi::squeezed(&mut d, screens.to_str().unwrap());
			std::fs::remove_file(&screens).unwrap();
			assert!(got.is_empty(), "{got:?}");
		});
	}

	// Test ID: dfw90
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn pages_open_without_scroll_bars() {
		on_qt(|| {
			let dir = std::env::temp_dir();
			let screens = dir.join(format!("test_tukzmon-settings_{}_page_bars.json", std::process::id()));
			std::fs::write(&screens, r#"{"windowFrameMargins": false, "screens": [{"name": "big", "x": 0, "y": 0, "width": 1920, "height": 1200, "logicalDpi": 96, "logicalBaseDpi": 96, "dpr": 1}]}"#).unwrap();
			let mut d = Dialog::open(dir.join(format!("test_tukzmon-settings_{}_page_bars_never_written.shcl", std::process::id()))).unwrap();
			// a bigger font makes General the widest page, as it did under the GTK style
			for points in [9, 12, 14] {
				let got = ffi::page_scroll_bars(&mut d, screens.to_str().unwrap(), points);
				assert!(got.len() >= 4, "{points} pt: {got:?}");
				for line in &got {
					// Colors is meant to scroll down
					let want = if line.starts_with("Colors ") { " 0 1" } else { " 0 0" };
					assert!(line.ends_with(want), "{points} pt: {got:?}");
				}
			}
			std::fs::remove_file(&screens).unwrap();
		});
	}

	// Test ID: deknz
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn window_fits_short_screen() {
		on_qt(|| {
			for (w, h) in [(1280, 540), (1024, 500)] {
				let (room, frame, _) = fit_on(w, h, true);
				let [rx, ry, rw, rh] = room;
				let [fx, fy, fw, fh] = frame;
				assert!(fx >= rx && fy >= ry, "{w}x{h}: {frame:?} in {room:?}");
				assert!(fx + fw <= rx + rw && fy + fh <= ry + rh, "{w}x{h}: {frame:?} in {room:?}");
				// and no shorter than it has to be
				assert_eq!(fh, rh, "{w}x{h}: {frame:?} in {room:?}");
			}
		});
	}

	// Test ID: demvm
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn ctrl_tab_steps_pages() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_ctrl_tab_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			// Themes only shows Colors, so it's no stop of its own
			let ahead = ["General", "Graphs", "Colors", "Outline", "General"];
			let back = ["General", "Outline", "Colors", "Graphs", "General"];
			for from_page in [false, true] {
				let got = ffi::tabs_by_key(&mut d, false, from_page, false);
				assert_eq!(got, ahead, "from the page: {from_page}");
				let got = ffi::tabs_by_key(&mut d, true, from_page, false);
				assert_eq!(got, back, "from the page: {from_page}");
			}
		});
	}

	// Test ID: dfxsx
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn search_finds_and_goes() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_search_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let got = ffi::search_steps(&mut d);
			let step = |lead: &str| got.iter().find(|s| s.starts_with(lead)).unwrap_or_else(|| panic!("no {lead}: {got:#?}")).clone();
			assert_eq!(got[0], "open QLineEdit|Search");
			assert_eq!(step("ctrl+f"), "ctrl+f QLineEdit|Search");
			let found = step("results");
			assert!(found.contains("row 0 first Themes > Colors > CPU > Background > Border"), "{found}");
			assert!(found.ends_with("nomatch 0 size same"), "{found}");
			assert_eq!(step("again"), "again QLineEdit|Search picked 'border'");
			assert!(step("down").contains(" row 2 "), "{got:#?}");
			assert!(step("up").contains(" row 1 "), "{got:#?}");
			assert_eq!(step("enter"), "enter tab Colors focus QLineEdit|Battery Plugged in seen 1 lit 1 box '' searching 0 size same");
			assert_eq!(step("faded"), "faded 1 after long");
			assert_eq!(step("click"), "click tab General focus QCheckBox|Keep across restarts seen 1 lit 1 box '' searching 0 size same");
			let picked = step("picked");
			assert!(picked.starts_with("picked tab Graphs "), "{picked}");
			assert!(picked.contains("box '' searching 0"), "{picked}");
			let none = got.iter().rfind(|s| s.starts_with("results")).unwrap();
			assert_eq!(none, "results 0 row -1 first  nomatch 1 size same");
			assert_eq!(step("esc box"), "esc box '' searching 0 open 1 focus QLineEdit|Search");
			assert_eq!(step("esc open"), "esc open 0 cancel");
		});
	}

	// Test ID: den56
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn ctrl_page_keys_step() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_ctrl_page_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let ahead = ["General", "Graphs", "Colors", "Outline", "General"];
			let back = ["General", "Outline", "Colors", "Graphs", "General"];
			for from_page in [false, true] {
				let got = ffi::tabs_by_key(&mut d, false, from_page, true);
				assert_eq!(got, ahead, "from the page: {from_page}");
				let got = ffi::tabs_by_key(&mut d, true, from_page, true);
				assert_eq!(got, back, "from the page: {from_page}");
			}
		});
	}

	// Test ID: demvn
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn colors_start_level_with_background() {
		on_qt(|| {
			let path = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_section_tops_never_written.shcl", std::process::id()));
			let mut d = Dialog::open(path).unwrap();
			let modes: Vec<String> = dialog_rows(&d).into_iter().filter(|r| !r.section.is_empty() && r.id.ends_with("_mode")).map(|r| r.id).collect();
			assert!(modes.len() > 5, "{modes:?}");
			for mode in ["detailed", "gradient"] {
				for id in &modes {
					assert!(d.set(id, &Value::Text(mode.to_string())), "{id}");
				}
				let tops = ffi::section_tops(&mut d);
				assert_eq!(tops.len(), modes.len(), "{tops:?}");
				for t in &tops {
					let [graph, left, right] = t.split(' ').collect::<Vec<_>>()[..] else {
						panic!("{t}");
					};
					let (left, right): (i32, i32) = (left.parse().unwrap(), right.parse().unwrap());
					// under the mode row, not beside it
					assert!(left > 0, "{mode} {graph}: {tops:?}");
					assert_eq!(left, right, "{mode} {graph}: {tops:?}");
				}
			}
		});
	}

	// Test ID: dekp0
	#[test]
	#[cfg_attr(miri, ignore = "it builds the Qt window, and Miri can't call C++")]
	fn colors_tab_scroll_height() {
		on_qt(|| {
			let (room, frame, tabs) = fit_on(1600, 2000, false);
			assert!(frame[3] < room[3] / 2, "{frame:?} in {room:?}");
			let colors = tabs.iter().find(|t| t.0 == "Colors").unwrap();
			assert!(colors.2 > colors.1, "{tabs:?}");
			let others: Vec<_> = tabs.iter().filter(|t| t.0 != "Colors").collect();
			assert!(others.len() >= 3, "{tabs:?}");
			for t in &others {
				assert!(t.1 >= t.2, "{t:?} scrolls: {tabs:?}");
			}
			// the tallest of them has no room to spare
			let slack = others.iter().map(|t| t.1 - t.2).min().unwrap();
			assert!(slack <= 4, "{tabs:?}");
		});
	}

	// Test ID: df4ja
	#[test]
	#[ignore = "the window soak leak check, cicd.bash runs it"]
	fn heap_stops_growing() {
		// Simulated seconds a round, rounds to the first read, and rounds
		// between reads. With the 1 day max age set below, the live graphs
		// are full at round 144. The rest settles by about round 400, with a
		// step of a MB or so somewhere before it, so N is well past that.
		const STEP: f64 = 600.0;
		const N: usize = 750;
		const EVERY: usize = 50;
		// N to 2N grew under 20 KB clean, and about 300 KB with 512 bytes a
		// round kept on purpose (2026-11-10).
		const MARGIN_BYTES: u64 = 64 * 1024;
		on_qt(|| {
			let dir = std::env::var_os("TUKZMON_SOAK_DIR").map_or_else(std::env::temp_dir, std::path::PathBuf::from);
			std::fs::create_dir_all(&dir).unwrap();
			let path = dir.join(format!("window-soak_{}.shcl", std::process::id()));
			std::fs::write(&path, "history:\n\tkeep: false\n\tmax_days: 1\n").unwrap();
			let mut d = Dialog::open(path.clone()).unwrap();
			let heap = ffi::soak_heap(&mut d, 2 * N, EVERY, STEP);
			let _ = std::fs::remove_file(&path);
			assert_eq!(heap.len(), 2 * N / EVERY);
			let mut report = String::from("round  sim_hours  heap_bytes\n");
			for (i, bytes) in heap.iter().enumerate() {
				let round = (i + 1) * EVERY;
				let _ = writeln!(report, "{round:>5}  {:>9.1}  {bytes:>10}", round as f64 * STEP / 3600.0);
			}
			let (n, end) = (heap[N / EVERY - 1], heap[heap.len() - 1]);
			let grew = steady_growth(&heap[N / EVERY - 1..]);
			let _ = writeln!(report, "round {N}: {n} bytes; round {}: {end} bytes; less its biggest step {grew} bytes; margin {MARGIN_BYTES} bytes", 2 * N);
			std::fs::write(dir.join("window-soak-heap.txt"), &report).unwrap();
			assert!(grew <= MARGIN_BYTES as i64, "the heap grew from {n} to {end} bytes, {grew} of it outside its biggest step");
		});
	}

	// A cache that fills once shows as one step, and on 2026-12-06 that step came near round 780 rather than before 400, so the biggest step is left out and only growth that keeps on counts.
	fn steady_growth(heap: &[u64]) -> i64 {
		let steps: Vec<i64> = heap.windows(2).map(|w| w[1] as i64 - w[0] as i64).collect();
		steps.iter().sum::<i64>() - steps.iter().copied().max().unwrap_or(0).max(0)
	}

	// Test ID: dg9fz
	#[test]
	fn steady_growth_skips_one_step_but_not_a_leak() {
		// rounds 750 to 1500 by 50, from the 2026-12-04 pass and the 2026-12-06 late step
		let clean: [u64; 16] = [48_702_704, 48_695_824, 48_694_736, 48_706_384, 48_696_752, 48_696_768, 48_568_352, 48_695_376, 48_695_104, 48_689_744, 48_687_376, 48_560_400, 48_678_672, 48_678_688, 48_665_136, 48_665_760];
		let late: [u64; 16] = [48_708_672, 50_361_120, 50_354_688, 50_354_944, 50_223_648, 50_349_840, 50_336_480, 50_349_728, 50_348_416, 50_343_008, 50_343_024, 50_337_680, 50_337_328, 50_331_952, 50_332_112, 50_327_344];
		assert!(steady_growth(&clean) <= 64 * 1024);
		assert!(steady_growth(&late) <= 64 * 1024);
		// 512 bytes a round kept, as the leak tried on 2026-11-10
		for base in [clean, late] {
			let leak: Vec<u64> = base.iter().enumerate().map(|(i, b)| b + i as u64 * 50 * 512).collect();
			assert!(steady_growth(&leak) > 64 * 1024, "{}", steady_growth(&leak));
		}
		// 2 steps are more than a cache filling once
		let mut twice = clean;
		for (i, b) in twice.iter_mut().enumerate() {
			*b += if i >= 4 { 1 << 20 } else { 0 } + if i >= 10 { 1 << 20 } else { 0 };
		}
		assert!(steady_growth(&twice) > 64 * 1024);
	}
}
