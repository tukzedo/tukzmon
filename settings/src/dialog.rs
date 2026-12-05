// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! What the settings window shows and does, with no Qt in it. The window
//! asks this for every row's state after each change.

use std::cell::OnceCell;
use std::collections::{BTreeMap, HashSet};
use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

use knobs::{Control, Kind, Model, NoEnv, Setting, Spec, Value};
use tukzmon_core::config::{self, Rgb, SavedTheme, THEME};
use tukzmon_core::keep;
use tukzmon_core::remote::{Session, Watch};

use crate::pick::{self, Field, Hsv};

const HEADER: &str = "## tukzmon settings. Only values changed from their defaults are listed.\n";

/// One row as the window shows it now.
#[allow(clippy::struct_excessive_bools, reason = "a snapshot of one row for the window, and each flag stands alone")]
#[derive(Debug)]
pub struct RowState {
	/// The value as text.
	pub text: String,
	/// The value as a checkbox.
	pub on: bool,
	/// The value as a number.
	pub number: f64,
	/// Slider position, 0 to 1.
	pub slider: f64,
	/// The revert arrow has something to do.
	pub can_reset: bool,
	/// Every gate above it is on.
	pub counts: bool,
	/// The flyover text.
	pub tip: String,
	/// Why it's grayed, which starts `tip`, or empty while it isn't.
	pub why: String,
	/// What a dropdown shows, with " *" on a theme that has changes on top.
	pub choice: String,
	/// The theme chooser's keys and labels, which change as themes are saved.
	/// Empty for any other row, whose options are the spec's.
	pub options: Vec<(String, String)>,
	/// False while its `shown_when` dropdown is on another key.
	pub shown: bool,
}

/// A row of the graph list on the Graphs tab: a graph's history name, and the
/// ids of the settings it shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GraphRow {
	/// The graph's history name.
	pub name: String,
	/// Its Show checkbox.
	pub show: String,
	/// Its width.
	pub width: String,
	/// How often it samples.
	pub sample: String,
	/// Its time axis.
	pub time: String,
	/// Its vertical scale.
	pub vertical: String,
}

/// The setting the graph list's grippers write.
pub const ORDER: &str = "graph_order";

/// Which theme buttons do anything right now.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ThemeButtons {
	/// Save.
	pub save: bool,
	/// Rename.
	pub rename: bool,
	/// Delete.
	pub delete: bool,
}

/// The settings window's state: the file, what's changed in it, and the
/// saved themes.
#[derive(Debug)]
pub struct Dialog {
	path: PathBuf,
	spec: Arc<Spec>,
	model: Model,
	/// As the file was when it was last read or written.
	saved: Model,
	/// Sliders that reach less far than their number box takes, as copies of
	/// the setting over the slider's own range.
	short_sliders: Vec<Setting>,
	themes: Vec<SavedTheme>,
	/// As the file had them when it was last read or written.
	saved_themes: Vec<SavedTheme>,
	picker: Option<Picker>,
	/// Where the panel keeps history, for Reset history.
	history_dir: PathBuf,
	/// For [`config::Look::session`].
	session: Session,
	/// Where [`Self::session`] comes from, if it's followed.
	watch: Option<Watch>,
	/// The file that keeps the window's place for the next one, if any.
	place_file: Option<PathBuf>,
	/// What the spec's rows imply.
	layout: Layout,
}

/// What the spec's rows imply, built on first use, since each refresh and each search key read it. Only a new spec changes it.
#[derive(Debug, Default)]
struct Layout {
	/// The graph list's rows in the default order.
	graphs: OnceCell<Vec<GraphRow>>,
	/// As [`Dialog::sections`] gives them.
	sections: OnceCell<Vec<Option<(&'static str, bool)>>>,
	search: OnceCell<crate::search::Index>,
}

/// An open color picker. Its row follows every change, and Cancel puts back
/// all that was stored when it opened, since a color change also marks the
/// theme changed.
#[derive(Debug)]
struct Picker {
	id: String,
	hsv: Hsv,
	values: knobs::Values,
}

fn read(path: &Path) -> Result<String, String> {
	config::read_text(path).map_err(|e| format!("{} can't be read, since {}.", path.display(), tukzmon_core::plain_error(&e)))
}

// In the window's words rather than shcl's, which are for a log.
fn write_failed(file: &str, e: &shcl::WriteError) -> String {
	use shcl::WriteStatus as S;
	let why = match e.status {
		S::NotFound => "its folder isn't there",
		S::PermissionDenied => "there's no permission to write there",
		S::DiskFull => "the disk is full",
		S::ReadOnly => "the disk is read-only",
		S::IsDirectory => "it's a folder",
		S::NotRegular => "it isn't a regular file",
		S::Ok | S::Unreadable | S::Other => {
			let raw = e.message.strip_prefix(&format!("{file}: ")).unwrap_or(&e.message);
			return format!("{file} can't be written: {raw}");
		}
	};
	format!("{file} can't be written, since {why}.")
}

// Saved themes as the file has them, with what this window changed since
// `was` laid over them. A theme the file still has gets only the name and
// colors changed here, so another window's edits to it stay (2026110709074404).
fn merge_themes(file: Vec<SavedTheme>, was: &[SavedTheme], now: &[SavedTheme]) -> Vec<SavedTheme> {
	let mut out: Vec<SavedTheme> = file.into_iter().filter(|t| now.iter().any(|n| n.key == t.key) || !was.iter().any(|w| w.key == t.key)).collect();
	for t in now {
		let before = was.iter().find(|w| w.key == t.key);
		if before == Some(t) {
			continue;
		}
		// the window keeps its own list too
		match (out.iter_mut().find(|o| o.key == t.key), before) {
			(Some(o), Some(w)) => {
				if t.name != w.name {
					o.name.clone_from(&t.name);
				}
				carry(&w.colors, &t.colors, &mut o.colors);
			}
			(Some(o), None) => *o = t.clone(),
			(None, _) => out.push(t.clone()),
		}
	}
	out
}

// Each entry the window changed since `was` goes onto `to`, set or taken out,
// and the rest of `to` stays as the file has it now.
fn carry<V: Clone + PartialEq>(was: &BTreeMap<String, V>, now: &BTreeMap<String, V>, to: &mut BTreeMap<String, V>) {
	for key in was.keys().chain(now.keys()) {
		match now.get(key) {
			v if v == was.get(key) => {}
			// was and now stay the window's
			Some(v) => {
				to.insert(key.clone(), v.clone());
			}
			None => {
				to.remove(key);
			}
		}
	}
}

// The preset a group's changes were made on goes onto `to` when this window changed the group or that mark, since another window may have taken the mark out of the file meanwhile. The mark comes out only once `to` has no changes left in the group, as knobs does, because another window's "*" changes on that preset may still be in the file (2026120116022501).
fn carry_marks(was: &knobs::Values, now: &knobs::Values, to: &mut knobs::Values, spec: &Spec) {
	for g in &spec.groups {
		let changed_here = g.members.iter().any(|m| was.changes.get(m) != now.changes.get(m));
		if let Some(on) = now.changed_on.get(&g.id)
			&& (changed_here || was.changed_on.get(&g.id) != Some(on))
		{
			to.changed_on.insert(g.id.clone(), on.clone());
		}
		if !g.members.iter().any(|m| to.changes.contains_key(m)) {
			to.changed_on.remove(&g.id);
		}
	}
}

// The theme pick and its changes go together. When the file picks a different
// theme than this window, and this window changed either, the window's pick and
// changes are copied whole, or its changes would end up on the file's pick
// (2026110709074404).
fn carry_theme(was: &Model, now: &Model, file_pick: &str, to: &mut Model) {
	if now.stored_choice(THEME, &NoEnv) == file_pick || !theme_touched(was, now) {
		return;
	}
	let now_v = &now.values;
	let to = &mut to.values;
	copy_one(&now_v.own, &mut to.own, THEME);
	copy_one(&now_v.changed_on, &mut to.changed_on, THEME);
	for m in theme_members(now) {
		copy_one(&now_v.changes, &mut to.changes, m);
	}
}

fn theme_members(m: &Model) -> &[String] {
	m.spec.group(THEME).map_or(&[][..], |g| g.members.as_slice())
}

// The pick, or the changes on it, differ from the file as last read.
fn theme_touched(was: &Model, now: &Model) -> bool {
	let members = theme_members(now);
	// a Custom color edited while Custom shows is an edit on the pick too
	let on_custom = now.stored_choice(THEME, &NoEnv) == knobs::CUSTOM;
	let (was, now) = (&was.values, &now.values);
	let differs = |a: &BTreeMap<String, Value>, b: &BTreeMap<String, Value>| members.iter().any(|m| a.get(m) != b.get(m));
	let has_changes = |v: &knobs::Values| members.iter().any(|m| v.changes.contains_key(m));
	was.own.get(THEME) != now.own.get(THEME)
		|| differs(&was.changes, &now.changes)
		// with no changes left, what they were made on doesn't count
		|| (was.changed_on.get(THEME) != now.changed_on.get(THEME)
			&& (has_changes(was) || has_changes(now)))
		|| (on_custom && differs(&was.own, &now.own))
}

fn copy_one<V: Clone>(from: &BTreeMap<String, V>, to: &mut BTreeMap<String, V>, key: &str) {
	match from.get(key) {
		Some(v) => to.insert(key.to_string(), v.clone()),
		None => to.remove(key),
	};
}

impl Dialog {
	/// The window's state for the file at `path`. A missing file opens at the
	/// defaults. One that can't be read is an error, so a save can't write the
	/// defaults over it.
	pub fn open(path: PathBuf) -> Result<Dialog, String> {
		let text = read(&path)?;
		let doc = shcl::Document::parse(&text);
		let themes = config::saved_themes(&doc);
		let spec = config::spec_with(&themes);
		let model = config::model_on(Arc::clone(&spec), &doc);
		let short_sliders = spec
			.settings
			.iter()
			.filter_map(|s| {
				let (min, max) = config::slider_range(&s.id)?;
				// the same setting, but over the slider's range
				Some(Setting { min, max, ..s.clone() })
			})
			.collect();
		Ok(Dialog {
			path,
			spec: Arc::clone(&spec),
			// the saved copies tell what this window changed
			saved: model.clone(),
			model,
			short_sliders,
			saved_themes: themes.clone(),
			themes,
			picker: None,
			history_dir: keep::data_dir(),
			session: Session::Local,
			watch: None,
			place_file: None,
			layout: Layout::default(),
		})
	}

	/// Reads the session from `watch`, now and at each
	/// [`Self::follow_session`]. It's never saved.
	pub fn watch_session(&mut self, mut watch: Watch) {
		self.session = watch.session(Instant::now());
		self.watch = Some(watch);
	}

	/// Looks at the session again. True when it changed, so the rows it
	/// grays and the graph previews need a refresh.
	pub fn follow_session(&mut self) -> bool {
		let Some(watch) = &mut self.watch else {
			return false;
		};
		let session = watch.session(Instant::now());
		let changed = session != self.session;
		self.session = session;
		changed
	}

	/// The setting as its slider sees it.
	pub fn slider(&self, id: &str) -> Option<&Setting> {
		self.short_sliders.iter().find(|s| s.id == id).or_else(|| self.spec.get(id))
	}

	/// Saves the window's place to `file` as it closes, so a window that's opened within [`crate::reopen::KEEP_FOR`] goes back there. Without this call, nothing's saved.
	pub fn keep_place_in(&mut self, file: PathBuf) {
		self.place_file = Some(file);
	}

	/// Where the last window closed, if it's to go back there.
	pub fn place(&self) -> Option<crate::reopen::Spot> {
		crate::reopen::load(self.place_file.as_ref()?, std::time::SystemTime::now())
	}

	/// Saves `spot` for the next window.
	pub fn keep_place(&self, spot: &crate::reopen::Spot) {
		if let Some(file) = &self.place_file {
			crate::reopen::save(file, spot, std::time::SystemTime::now());
		}
	}

	/// The config file it reads and writes.
	pub fn path(&self) -> &Path {
		&self.path
	}

	/// The settings spec, with the saved themes in its theme list.
	pub fn spec(&self) -> &Spec {
		&self.spec
	}

	/// The graphs' look as the window has it now, applied or not.
	pub fn look(&self) -> config::Look {
		config::Look { session: self.session, ..config::Look::from_model(&self.model) }
	}

	/// True when a setting or a saved theme differs from the file.
	pub fn dirty(&self) -> bool {
		self.model != self.saved || self.themes != self.saved_themes
	}

	/// Whether Reset history deletes any saved history, which is true when any
	/// panel item has a history file, whether it keeps history now or not.
	pub fn reset_deletes_saved(&self) -> bool {
		!keep::history_ids(&self.history_dir).is_empty()
	}

	/// Starts every graph in every panel item over now. Every item's saved
	/// history is deleted too, whether Keep across restarts is on or not
	/// (backlog 2026110709074402).
	///
	/// # Errors
	///
	/// Why the panel wasn't told.
	pub fn reset_history(&self) -> Result<(), String> {
		keep::reset(&self.history_dir, |_| true).map_err(|e| format!("History in {} wasn't reset, since {}.", self.history_dir.display(), tukzmon_core::plain_error(&e)))
	}

	// the saved theme in force, if it's one
	fn on_saved(&self) -> Option<usize> {
		let key = self.model.chosen(THEME, &NoEnv);
		self.themes.iter().position(|t| t.key == key)
	}

	/// Which theme buttons do anything now. None do unless a saved theme is in
	/// force.
	pub fn theme_buttons(&self) -> ThemeButtons {
		if self.on_saved().is_none() {
			return ThemeButtons::default();
		}
		ThemeButtons { save: self.model.has_changes(THEME, &NoEnv), rename: true, delete: true }
	}

	/// The saved theme in force, or "". Owned, for the window's side.
	pub fn theme_name(&self) -> String {
		self.on_saved().map(|i| self.themes[i].name.clone()).unwrap_or_default()
	}

	fn shown_colors(&self) -> BTreeMap<String, String> {
		self.spec
			.group(THEME)
			.map(|g| {
				g.members
					.iter()
					// a saved theme owns its ids, apart from the spec's
					.map(|id| {
						let v = self.model.value(id, &NoEnv);
						(id.clone(), config::theme_text(&v))
					})
					.collect()
			})
			.unwrap_or_default()
	}

	// After the themes change, the dropdown and every pick go by the new list.
	fn respec(&mut self) {
		self.spec = config::spec_with(&self.themes);
		self.model.spec = Arc::clone(&self.spec);
		self.layout = Layout::default();
	}

	// the colors are the theme's own now, so nothing is changed on top of it
	fn drop_theme_changes(&mut self) {
		let members = self.spec.group(THEME).map_or(&[][..], |g| g.members.as_slice());
		for id in members {
			self.model.values.changes.remove(id);
		}
		self.model.values.changed_on.remove(THEME);
	}

	// A theme made here since the last save, whose key or name another window
	// has saved meanwhile, moves to a free one, so neither is lost
	// (2026103115231908).
	fn make_room(&mut self, file: &[SavedTheme]) {
		// the ones this window knew are in self.themes, or deleted here
		let others: Vec<&SavedTheme> = file.iter().filter(|f| !self.saved_themes.iter().any(|s| s.key == f.key)).collect();
		if others.is_empty() {
			return;
		}
		let mut moved = false;
		// one moved already is checked by its new name and key in self.themes
		for i in 0..self.themes.len() {
			let t = &self.themes[i];
			if self.saved_themes.iter().any(|s| s.key == t.key) {
				continue;
			}
			let key_taken = others.iter().any(|o| o.key.eq_ignore_ascii_case(&t.key));
			let name_taken = |n: &str| others.iter().any(|o| o.name.eq_ignore_ascii_case(n)) || self.themes.iter().enumerate().any(|(j, o)| j != i && o.name.eq_ignore_ascii_case(n));
			let new_name = name_taken(&t.name).then(|| {
				// n names can take at most n of these
				(2..=others.len() + self.themes.len() + 2).map(|n| format!("{} {n}", t.name)).find(|n| !name_taken(n)).unwrap_or_else(|| t.name.clone())
			});
			let new_key = key_taken.then(|| {
				let keys = others.iter().copied().chain(&self.themes).map(|o| o.key.as_str());
				config::theme_key(new_name.as_deref().unwrap_or(&t.name), keys)
			});
			if new_name.is_none() && new_key.is_none() {
				continue;
			}
			moved = true;
			if let Some(name) = new_name {
				self.themes[i].name = name;
			}
			let Some(key) = new_key else {
				continue;
			};
			let old = std::mem::replace(&mut self.themes[i].key, key);
			let key = &self.themes[i].key;
			let v = &mut self.model.values;
			for store in [&mut v.own, &mut v.state] {
				if let Some(Value::Text(k)) = store.get_mut(THEME)
					&& *k == old
				{
					k.clone_from(key);
				}
			}
			if let Some(k) = v.changed_on.get_mut(THEME)
				&& *k == old
			{
				k.clone_from(key);
			}
		}
		if moved {
			self.respec();
		}
	}

	fn check_name(&self, name: &str, skip: Option<usize>) -> Result<String, String> {
		let name = name.trim();
		if name.is_empty() {
			return Err("A theme needs a name.".into());
		}
		if name.chars().any(char::is_control) {
			return Err("A theme name has to fit on one line.".into());
		}
		let mine = skip.map(|i| self.themes[i].key.as_str());
		let taken = self.spec.get(THEME).is_some_and(|s| s.options.iter().any(|(k, l)| Some(k.as_str()) != mine && l.eq_ignore_ascii_case(name)));
		if taken {
			return Err(format!("There's already a theme called {name}."));
		}
		Ok(name.to_string())
	}

	/// Put the colors showing into the saved theme in force.
	pub fn save_theme(&mut self) {
		let Some(i) = self.on_saved() else {
			return;
		};
		self.themes[i].colors = self.shown_colors();
		self.respec();
		self.drop_theme_changes();
	}

	/// Keep the colors showing as a new theme, and pick it.
	///
	/// # Errors
	///
	/// Why the name won't do.
	pub fn save_theme_as(&mut self, name: &str) -> Result<(), String> {
		let name = self.check_name(name, None)?;
		let theme = SavedTheme { key: config::theme_key(&name, self.themes.iter().map(|t| t.key.as_str())), name, colors: self.shown_colors() };
		// the dropdown picks it by key, once it's in the list
		let key = theme.key.clone();
		self.themes.push(theme);
		self.respec();
		self.model.set(THEME, &Value::Text(key), &NoEnv);
		self.drop_theme_changes();
		Ok(())
	}

	/// # Errors
	///
	/// Why the name won't do.
	pub fn rename_theme(&mut self, name: &str) -> Result<(), String> {
		let Some(i) = self.on_saved() else {
			return Ok(());
		};
		self.themes[i].name = self.check_name(name, Some(i))?;
		self.respec();
		Ok(())
	}

	/// Delete the saved theme in force, which leaves Default picked.
	pub fn delete_theme(&mut self) {
		let Some(i) = self.on_saved() else {
			return;
		};
		self.themes.remove(i);
		self.model.reset(THEME, &NoEnv);
		// named, or the Custom colors kept in the file would read as Custom (2026120116022514)
		config::name_the_theme(&mut self.model);
		self.respec();
	}

	/// Random colors for every graph, as changes on the theme in force, so
	/// Save as keeps them and picking a theme drops them.
	pub fn randomize(&mut self) {
		self.randomize_from(crate::dice::fresh_seed());
	}

	/// [`Self::randomize`], from `seed`, so a test gets the same colors each time.
	pub fn randomize_from(&mut self, seed: u64) {
		let rolled = crate::dice::theme(seed);
		// setting a color turns its gate on, but a roll only changes colors, so
		// the gates go back after
		let gates: Vec<(String, Value)> = rolled
			.iter()
			// owned, since the sets below take self
			.filter_map(|(id, _)| self.spec.get(id)?.gate.clone())
			.map(|g| {
				let was = self.model.value(&g, &NoEnv);
				(g, was)
			})
			.collect();
		for (id, v) in rolled {
			self.set(id, &Value::Text(v));
		}
		for (g, was) in gates {
			if self.model.value(&g, &NoEnv) != was {
				self.set(&g, &was);
			}
		}
	}

	/// The row for setting `id` as it should look now.
	pub fn state(&self, id: &str) -> RowState {
		let v = self.model.value(id, &NoEnv);
		let number = v.as_f64();
		let mut tip = self.model.tip(id, &NoEnv);
		let setting = self.spec.get(id);
		let short = self.short_sliders.iter().find(|s| s.id == id);
		if let (Some(short), Some(s)) = (short, setting) {
			if !tip.is_empty() {
				tip.push_str("\n\n");
			}
			let _ = write!(tip, "The slider goes from {} to {}. Type in the box for anything from {} to {}.", short.min, short.max, s.min, s.max);
		}
		// grayed, but the value is kept and saved as it is
		let remote = self.session == Session::Remote;
		let calmed = remote && config::calmed_id(id) && self.model.value(config::CALM_REMOTE, &NoEnv).as_bool();
		if id == config::CALM_REMOTE {
			tip.push_str(if remote { "\n\nThis is a remote desktop session." } else { "\n\nThis isn't a remote desktop session." });
		}
		let why = setting.and_then(|s| self.greyed_why(s, calmed)).unwrap_or_default();
		if !why.is_empty() {
			tip = if tip.is_empty() { why.clone() } else { format!("{why}\n\n{tip}") };
		}
		let on = v.as_bool();
		RowState {
			text: match v {
				Value::Text(t) => t,
				Value::Bool(_) | Value::Int(_) | Value::Float(_) => v.show(),
			},
			on,
			number,
			slider: short.or(setting).map_or(0.0, |s| s.to_t(number)),
			can_reset: self.model.can_reset(id, &NoEnv),
			counts: !calmed && self.model.counts(id, &NoEnv),
			tip,
			why,
			choice: match setting {
				Some(s) if s.control == Control::Dropdown => self.model.shown_choice(id, &NoEnv),
				_ => String::new(),
			},
			// the window's side owns its text
			options: setting.filter(|s| self.spec.chooser_of(&s.id).is_some()).map(|s| s.options.clone()).unwrap_or_default(),
			shown: self.shown(id),
		}
	}

	/// Why the row for `setting` is grayed, to start its tip, or None while it isn't.
	/// An off gate comes first, since the row stays gray until it's on. Of
	/// chained gates it's the top one off, which has to go on first.
	fn greyed_why(&self, setting: &Setting, calmed: bool) -> Option<String> {
		let mut off = None;
		let mut at = setting.gate.as_deref();
		while let Some(g) = at.and_then(|g| self.spec.get(g)) {
			if !self.model.value(&g.id, &NoEnv).as_bool() {
				off = Some(g);
			}
			at = g.gate.as_deref();
		}
		if let Some(g) = off {
			return Some(if g.tab == setting.tab {
				format!("Turn on {} to use this.", g.label)
			} else {
				let tab = self.spec.tabs.get(g.tab).map_or("", |t| t.label.as_str());
				format!("Turn on {}, on the {tab} tab, to use this.", g.label)
			});
		}
		calmed.then(|| {
			let calm = self.spec.get(config::CALM_REMOTE);
			let label = calm.map_or("", |c| c.label.as_str());
			let tab = calm.and_then(|c| self.spec.tabs.get(c.tab)).map_or("", |t| t.label.as_str());
			format!("{label}, on the {tab} tab, overrides this during a remote desktop session. It's used again in a local session.")
		})
	}

	/// False for a row this build leaves out, or while its `shown_when`
	/// dropdown is on another key.
	pub fn shown(&self, id: &str) -> bool {
		config::built_in(id) && config::shown_when(id).is_none_or(|(on, key)| self.model.value(on, &NoEnv).as_text() == key)
	}

	/// False when the value doesn't fit the setting, and nothing changes.
	pub fn set(&mut self, id: &str, v: &Value) -> bool {
		let Some(s) = self.spec.get(id) else {
			return false;
		};
		if self.spec.valid(s, v).is_err() {
			return false;
		}
		self.model.set(id, v, &NoEnv);
		true
	}

	/// Typed text, read the way the setting takes it.
	pub fn set_text(&mut self, id: &str, text: &str) -> bool {
		let Some(s) = self.spec.get(id) else {
			return false;
		};
		let t = text.trim();
		let v = match s.kind {
			Kind::Bool => match t {
				"true" | "on" => Value::Bool(true),
				"false" | "off" => Value::Bool(false),
				_ => return false,
			},
			Kind::Int | Kind::Float => match t.parse::<f64>() {
				Ok(n) if n.is_finite() => Value::Float(n),
				_ => return false,
			},
			Kind::Color if !t.starts_with('#') => Value::Text(format!("#{t}")),
			Kind::Text | Kind::Color | Kind::Choice => Value::Text(t.to_string()),
		};
		self.set(id, &v)
	}

	/// A slider dragged to `t`, 0 to 1, pulled onto a nearby detent.
	pub fn set_slider(&mut self, id: &str, t: f64) {
		let Some(s) = self.slider(id) else {
			return;
		};
		let v = s.from_t(s.snap_t(t, 0.015));
		self.set(id, &Value::Float(v));
	}

	/// Puts setting `id` back to its default.
	pub fn reset(&mut self, id: &str) {
		if self.spec.get(id).is_some() {
			self.model.reset(id, &NoEnv);
			// with no theme named, the graphs would read the Custom colors kept in the file as Custom (2026120116022514)
			config::name_the_theme(&mut self.model);
		}
	}

	fn id_at(&self, path: &str) -> Option<&str> {
		self.spec.settings.iter().find(|s| s.path == path).map(|s| s.id.as_str())
	}

	fn saved_order(&self) -> Vec<String> {
		config::graph_order(self.model.value(ORDER, &NoEnv).as_text())
	}

	/// The graph list, first drawn first. A graph is in it once the spec has
	/// its `<name>.show`, `.width`, `.sample`, `.time` and `.vertical` rows,
	/// so a new graph brings its own row.
	pub fn graph_rows(&self) -> Vec<GraphRow> {
		let all = self.layout.graphs.get_or_init(|| {
			tukzmon_core::graphs::draw_order(&[])
				.into_iter()
				.filter_map(|name| {
					let id = |what: &str| self.id_at(&format!("{name}.{what}")).map(str::to_string);
					Some(GraphRow { name: name.to_string(), show: id("show")?, width: id("width")?, sample: id("sample")?, time: id("time")?, vertical: id("vertical")? })
				})
				.collect()
		});
		tukzmon_core::graphs::draw_order(&self.saved_order()).into_iter().filter_map(|name| all.iter().find(|g| g.name == name).cloned()).collect()
	}

	/// For each spec row, the graph whose section it's in, and whether it's
	/// beside the rest. A section runs from its `graph:` heading to the next one
	/// or the end of its tab, and `beside: true` applies from its heading on.
	pub fn sections(&self) -> &[Option<(&'static str, bool)>] {
		self.layout.sections.get_or_init(|| self.find_sections())
	}

	fn find_sections(&self) -> Vec<Option<(&'static str, bool)>> {
		let mut now: Option<(&'static str, usize, bool)> = None;
		self.spec
			.settings
			.iter()
			.map(|s| {
				if let Some(graph) = config::section_graph(&s.id) {
					now = Some((graph, s.tab, false));
				} else if now.is_some_and(|(_, tab, _)| tab != s.tab) {
					now = None;
				}
				if let Some(n) = now.as_mut() {
					n.2 |= config::beside(&s.id);
				}
				now.map(|(graph, _, beside)| (graph, beside))
			})
			.collect()
	}

	/// The graphs with a section, in the graph order, which is how they're
	/// listed on their tab.
	pub fn section_order(&self) -> Vec<String> {
		let have: Vec<&str> = self.sections().iter().flatten().map(|&(g, _)| g).collect();
		self.graph_rows().into_iter().map(|r| r.name).filter(|n| have.contains(&n.as_str())).collect()
	}

	/// The settings drawn in the graph list rather than as rows of their
	/// own, the order included. One call per window.
	pub fn graph_list_ids(&self) -> HashSet<String> {
		self.graph_rows().into_iter().flat_map(|r| [r.show, r.width, r.sample, r.time, r.vertical]).chain([ORDER.to_string()]).collect()
	}

	/// What the search box can find.
	pub(crate) fn search_index(&self) -> &crate::search::Index {
		self.layout.search.get_or_init(|| crate::search::index(self))
	}

	/// Moves the graph list's row `from` to `to`, and keeps that as the order.
	/// False when either is past the end.
	pub fn move_graph(&mut self, from: usize, to: usize) -> bool {
		let mut names: Vec<String> = self.graph_rows().into_iter().map(|r| r.name).collect();
		if from >= names.len() || to >= names.len() {
			return false;
		}
		let moved = names.remove(from);
		names.insert(to, moved);
		// a name only a newer tukzmon knows stays, after these
		let known = tukzmon_core::graphs::draw_order(&[]);
		for name in self.saved_order() {
			if !known.contains(&name.as_str()) {
				names.push(name);
			}
		}
		self.set_text(ORDER, &names.join(" "))
	}

	/// Opens the picker on a color row. False for any other row.
	pub fn pick_open(&mut self, id: &str) -> bool {
		if self.spec.get(id).is_none_or(|s| s.kind != Kind::Color) {
			return false;
		}
		let now = Rgb::parse(self.model.value(id, &NoEnv).as_text()).unwrap_or(Rgb(0, 0, 0));
		self.picker = Some(Picker {
			id: id.to_string(),
			hsv: pick::from_rgb(now, Hsv::default()),
			// what Cancel puts back
			values: self.model.values.clone(),
		});
		true
	}

	/// The open picker's color, or None with no picker open.
	pub fn pick_hsv(&self) -> Option<Hsv> {
		self.picker.as_ref().map(|p| p.hsv)
	}

	/// The one place the picker's color changes, and its row with it.
	pub fn pick_set(&mut self, hsv: Hsv) {
		let Some(p) = self.picker.as_mut() else {
			return;
		};
		p.hsv = Hsv { h: hsv.h.rem_euclid(1.0), s: hsv.s.clamp(0.0, 1.0), v: hsv.v.clamp(0.0, 1.0) };
		// p borrows self, and set takes it
		let (id, text) = (p.id.clone(), pick::hex(pick::to_rgb(p.hsv)));
		self.set(&id, &Value::Text(text));
	}

	/// A value typed into one of the picker's boxes. False while the text is
	/// incomplete, and nothing changes.
	pub fn pick_type(&mut self, field: Field, typed: &str) -> bool {
		let Some(hsv) = self.pick_hsv() else {
			return false;
		};
		let Some(hsv) = field.apply(hsv, typed) else {
			return false;
		};
		self.pick_set(hsv);
		true
	}

	/// OK keeps the color, and Cancel puts back what was there before.
	pub fn pick_close(&mut self, keep: bool) {
		let Some(p) = self.picker.take() else {
			return;
		};
		if !keep {
			self.model.values = p.values;
		}
	}

	/// Save what was changed here onto the file as it is now, so a hand edit
	/// made while the window was open isn't lost. Lines it can't read, or for
	/// settings that are gone, are dropped (2026102913122701).
	///
	/// # Errors
	///
	/// Why nothing was written.
	pub fn apply(&mut self) -> Result<(), String> {
		let text = read(&self.path)?;
		let doc = shcl::Document::parse(&text);
		let file_themes = config::saved_themes(&doc);
		self.make_room(&file_themes);
		let mut themes = merge_themes(file_themes, &self.saved_themes, &self.themes);
		// deleted elsewhere, but picked and changed on here, so carry_theme keeps the pick
		if let Some(i) = self.on_saved()
			&& theme_touched(&self.saved, &self.model)
			&& !themes.iter().any(|t| t.key == self.themes[i].key)
		{
			themes.push(self.themes[i].clone());
		}
		let spec = config::spec_with(&themes);
		let mut fresh = config::model_on(Arc::clone(&spec), &doc);
		let file_pick = fresh.stored_choice(THEME, &NoEnv);
		// Store by store rather than replaying each row, since a row's set or
		// reset means something else on the file's theme than on the window's.
		let (was, now, to) = (&self.saved.values, &self.model.values, &mut fresh.values);
		carry(&was.own, &now.own, &mut to.own);
		carry(&was.changes, &now.changes, &mut to.changes);
		carry_marks(was, now, to, &spec);
		carry(&was.state, &now.state, &mut to.state);
		carry_theme(&self.saved, &self.model, &file_pick, &mut fresh);
		config::name_the_theme(&mut fresh);
		let (body, _) = fresh.save(&NoEnv);
		let Some(file) = self.path.to_str() else {
			return Err(format!("{} can't be written, since its name isn't valid text.", self.path.display()));
		};
		if let Some(dir) = self.path.parent() {
			std::fs::create_dir_all(dir).map_err(|e| format!("{} can't be created: {e}", dir.display()))?;
		}
		let themes_text = config::themes_text(&themes);
		let text = stamped(keep_notes(doc, &format!("{body}{themes_text}")));
		shcl::write_file_atomic(file, &text).map_err(|e| write_failed(file, &e))?;
		// as in open, kept apart to tell what changes next
		self.saved = fresh.clone();
		self.model = fresh;
		self.spec = spec;
		self.layout = Layout::default();
		self.saved_themes.clone_from(&themes);
		self.themes = themes;
		Ok(())
	}
}

/// `text` with shcl's Format line under the header when it has none, so a
/// later format change can tell what it was written for.
fn stamped(mut text: String) -> String {
	if shcl::format_version(&text).is_none() {
		let at = if text.starts_with(HEADER) { HEADER.len() } else { 0 };
		text.insert_str(at, &format!("{}\n", shcl::FORMAT_LINE));
	}
	text
}

/// `file` with its comments, and with the values of `fresh` in place of its
/// own. Where that wouldn't read back the same, such as with a raw block, it's
/// `fresh` alone, so the values always win (2026103115232235).
fn keep_notes(mut file: shcl::Document, fresh: &str) -> String {
	let plain = format!("{HEADER}{fresh}");
	let want = shcl::Document::parse(fresh);
	for path in file.paths().iter().rev() {
		if !want.exists(path) {
			file.remove(path);
		}
	}
	for path in want.paths() {
		if !want.children(&path).is_empty() {
			continue;
		}
		let now = raw_text(&want, &path);
		// an untouched line keeps its trailing comment
		if file.exists(&path) && file.children(&path).is_empty() && raw_text(&file, &path) == now {
			continue;
		}
		let set = if now.is_empty() { file.set_empty(&path) } else { file.set_literal(&path, &now) };
		if set != shcl::SetStatus::Ok {
			return plain;
		}
	}
	let mut text = file.to_canonical();
	if !text.starts_with(HEADER) {
		text.insert_str(0, HEADER);
	}
	if reads_the_same(&shcl::Document::parse(&text), &want) { text } else { plain }
}

fn raw_text(doc: &shcl::Document, path: &str) -> String {
	doc.read_string(path).raw.unwrap_or_default()
}

fn reads_the_same(a: &shcl::Document, b: &shcl::Document) -> bool {
	let (mut on_a, mut on_b) = (a.paths(), b.paths());
	on_a.sort_unstable();
	on_b.sort_unstable();
	a.error_count() == b.error_count() && on_a == on_b && on_a.iter().all(|p| a.count(p) == b.count(p) && raw_text(a, p) == raw_text(b, p))
}

#[cfg(test)]
mod tests {
	use super::*;
	use tukzmon_core::config::Which;

	struct Dir(PathBuf);
	impl Drop for Dir {
		fn drop(&mut self) {
			// A failing test's files show what it wrote, so they stay, and so does the run's folder.
			if std::thread::panicking() {
				return;
			}
			// The folder is this test's own, inside the run's folder, so a test may write any name in it.
			let _ = std::fs::remove_dir_all(&self.0);
		}
	}

	// Test ID: df3aq
	#[test]
	fn write_failure_message() {
		let e = |status, message: &str| shcl::WriteError { status, message: message.to_string() };
		assert_eq!(write_failed("/x/s.shcl", &e(shcl::WriteStatus::PermissionDenied, "/x/s.shcl: cannot create temporary file: Permission denied (os error 13)")), "/x/s.shcl can't be written, since there's no permission to write there.");
		assert_eq!(write_failed("/x/s.shcl", &e(shcl::WriteStatus::Other, "/x/s.shcl: Input/output error (os error 5)")), "/x/s.shcl can't be written: Input/output error (os error 5)");
	}

	/// Names each test in `text` that calls `.apply()` with no Miri ignore.
	fn saves_under_miri(text: &str) -> Vec<String> {
		let mut found = Vec::new();
		let mut lines = text.lines();
		while let Some(line) = lines.next() {
			if line.trim() != "#[test]" {
				continue;
			}
			let mut ignored = false;
			let mut head = "";
			for l in lines.by_ref() {
				// any ignore keeps it from Miri, on one line or split by rustfmt
				ignored |= l.contains("ignore");
				if l.trim_start().starts_with("fn ") {
					head = l;
					break;
				}
			}
			let end = format!("{}}}", &head[..head.len() - head.trim_start().len()]);
			let saves = lines.by_ref().take_while(|l| *l != end).any(|l| l.contains(".apply()"));
			if saves && !ignored {
				found.push(head.trim().to_string());
			}
		}
		found
	}

	// Test ID: dfsft
	#[test]
	#[cfg_attr(miri, ignore = "a source check, the same under Miri")]
	fn every_save_test_skips_miri() {
		// Miri stops on the folder fsync in shcl's save, which ends every test
		// after it in the module too, hours into a --long run
		let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
		let mut found = Vec::new();
		let mut files = 0;
		for entry in std::fs::read_dir(&dir).unwrap() {
			let path = entry.unwrap().path();
			if path.extension().is_some_and(|e| e == "rs") {
				files += 1;
				let text = std::fs::read_to_string(&path).unwrap();
				found.extend(saves_under_miri(&text).into_iter().map(|t| format!("{}: {t}", path.display())));
			}
		}
		assert!(files > 3, "read only {files} files in {}", dir.display());
		assert!(found.is_empty(), "no Miri ignore: {found:#?}");
		let sample = "\t#[test]\n\tfn a() {\n\t\tx.apply().unwrap();\n\t}\n\
			\t#[test]\n\t#[cfg_attr(\n\t\tmiri,\n\t\tignore = \"r\"\n\t)]\n\tfn b() {\n\t\tx.apply().unwrap();\n\t}\n\
			\t#[test]\n\tfn c() {\n\t\tx.apply(h, t);\n\t}\n";
		assert_eq!(saves_under_miri(sample), ["fn a() {"]);
	}

	fn scratch(name: &str) -> Dir {
		let base = crate::test_dir(&format!("dialog_{name}"));
		std::fs::create_dir_all(&base).unwrap();
		Dir(base)
	}

	// Test ID: dg4jp
	#[test]
	#[cfg_attr(miri, ignore = "it writes a file, which Miri can't")]
	fn failed_test_keeps_its_scratch() {
		let mut kept = PathBuf::new();
		let caught = toolkit::testdir::catch_expected_panic(std::panic::AssertUnwindSafe(|| {
			let d = scratch("kept_on_panic");
			kept.clone_from(&d.0);
			std::fs::write(d.0.join("t.shcl"), "x").unwrap();
			panic!("a failing test");
		}));
		assert!(caught.is_err());
		assert!(kept.join("t.shcl").exists(), "{} is gone", kept.display());
		drop(Dir(kept.clone()));
		assert!(!kept.exists(), "{} is left after a pass", kept.display());
	}

	// Out since 2026-10-28: Reset history acts at once rather than at Apply,
	// per backlog 2026102814061807. dejaf checks it now.
	// // Test ID: defxs
	// #[test]
	// #[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	// fn reset_history_waits_for_apply_and_deletes_saved_history_only_when_kept() {
	// 	let d = scratch("reset");
	// 	let data = d.0.join("data");
	// 	let hist = keep::history_file(&data, 3);
	// 	keep::write(&hist, &[("cpu", b"x")]).unwrap();
	// 	let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
	// 	dlg.history_dir.clone_from(&data);
	// 	dlg.reset_history();
	// 	assert!(dlg.dirty());
	// 	assert!(!keep::reset_mark(&data).exists());
	// 	dlg.apply().unwrap();
	// 	assert!(!dlg.dirty() && !dlg.reset_pending());
	// 	assert!(!hist.exists());
	// 	let mut watch = keep::ResetWatch::new(&data);
	// 	assert!(keep::reset_mark(&data).exists());
	// 	// with history not kept, only what's on screen goes
	// 	keep::write(&hist, &[("cpu", b"x")]).unwrap();
	// 	std::thread::sleep(std::time::Duration::from_millis(50));
	// 	dlg.set("keep_history", &Value::Bool(false));
	// 	dlg.reset_history();
	// 	dlg.apply().unwrap();
	// 	assert!(hist.exists());
	// 	assert!(watch.asked());
	// 	std::fs::remove_file(&hist).unwrap();
	// 	std::fs::remove_file(keep::reset_mark(&data)).unwrap();
	// 	std::fs::remove_dir(&data).unwrap();
	// }

	// Test ID: dejaf
	#[test]
	fn reset_history_at_once() {
		let d = scratch("reset_now");
		let data = d.0.join("data");
		let hist = keep::history_file(&data, 3);
		keep::write(&hist, &[("cpu", b"x")]).unwrap();
		let mut dlg = Dialog::open(d.0.join("plugin-3.shcl")).unwrap();
		dlg.history_dir.clone_from(&data);
		assert!(dlg.reset_deletes_saved());
		dlg.reset_history().unwrap();
		assert!(!dlg.dirty());
		assert!(keep::reset_mark(&data).exists());
		assert!(!hist.exists());
		let mut watch = keep::ResetWatch::new(&data);
		// off in the window but not applied yet, so the panel still keeps it
		keep::write(&hist, &[("cpu", b"x")]).unwrap();
		dlg.set("keep_history", &Value::Bool(false));
		assert!(dlg.reset_deletes_saved());
		// timestamps are coarse, so the next reset must be told apart
		std::thread::sleep(std::time::Duration::from_millis(50));
		dlg.reset_history().unwrap();
		assert!(watch.asked() && !hist.exists());
		// off and applied, adn the saved file is still deleted (2026110709074402)
		dlg.saved = dlg.model.clone();
		keep::write(&hist, &[("cpu", b"x")]).unwrap();
		assert!(dlg.reset_deletes_saved());
		std::thread::sleep(std::time::Duration::from_millis(50));
		dlg.reset_history().unwrap();
		assert!(watch.asked() && !hist.exists());
		std::fs::remove_file(keep::reset_mark(&data)).unwrap();
		std::fs::remove_dir(&data).unwrap();
	}

	// Out since 2026-11-09: Reset history deletes every item's saved history,
	// Keep across restarts on or off, per backlog 2026110709074402. df38a checks it now.
	// // Test ID: df315
	// #[test]
	// fn reset_history_asks_and_deletes_by_each_items_own_keep() {
	// 	let d = scratch("reset_two");
	// 	let data = d.0.join("data");
	// 	let hist = [keep::history_file(&data, 1), keep::history_file(&data, 2)];
	// 	let off = "history:\n\tkeep: false\n";
	// 	std::fs::write(config::instance_file(&d.0, 1), "").unwrap();
	// 	std::fs::write(config::instance_file(&d.0, 2), off).unwrap();
	// 	let at = |id| {
	// 		let mut dlg = Dialog::open(config::instance_file(&d.0, id)).unwrap();
	// 		dlg.history_dir.clone_from(&data);
	// 		dlg
	// 	};
	// 	let write_both = || {
	// 		for p in &hist {
	// 			keep::write(p, &[("cpu", b"x")]).unwrap();
	// 		}
	// 	};
	// 	// pressed in the window of the item that doesn't keep it
	// 	write_both();
	// 	let dlg = at(2);
	// 	assert!(dlg.reset_deletes_saved());
	// 	dlg.reset_history().unwrap();
	// 	assert!(!hist[0].exists() && hist[1].exists());
	// 	// and in the one that does
	// 	write_both();
	// 	at(1).reset_history().unwrap();
	// 	assert!(!hist[0].exists() && hist[1].exists());
	// 	// neither keeps it: no question, and both files stay
	// 	write_both();
	// 	std::fs::write(config::instance_file(&d.0, 1), off).unwrap();
	// 	let dlg = at(2);
	// 	assert!(!dlg.reset_deletes_saved());
	// 	dlg.reset_history().unwrap();
	// 	assert!(hist.iter().all(|p| p.exists()));
	// 	// an item with no file of its own goes by the shared one
	// 	std::fs::remove_file(config::instance_file(&d.0, 1)).unwrap();
	// 	assert!(at(2).reset_deletes_saved());
	// 	std::fs::write(config::shared_file(&d.0), off).unwrap();
	// 	assert!(!at(2).reset_deletes_saved());
	// 	for p in hist.iter().chain([&keep::reset_mark(&data)]) {
	// 		std::fs::remove_file(p).unwrap();
	// 	}
	// 	std::fs::remove_dir(&data).unwrap();
	// }

	// Test ID: df38a
	#[test]
	fn reset_history_asks_first() {
		let d = scratch("reset_all");
		let data = d.0.join("data");
		let hist = [keep::history_file(&data, 1), keep::history_file(&data, 2)];
		let off = "history:\n\tkeep: false\n";
		std::fs::write(config::instance_file(&d.0, 1), "").unwrap();
		std::fs::write(config::instance_file(&d.0, 2), off).unwrap();
		let at = |id| {
			let mut dlg = Dialog::open(config::instance_file(&d.0, id)).unwrap();
			dlg.history_dir.clone_from(&data);
			dlg
		};
		// nothing saved yet: no question
		assert!(!at(1).reset_deletes_saved());
		// pressed in either item's window, kept or not, both files go
		for id in [1, 2] {
			for p in &hist {
				keep::write(p, &[("cpu", b"x")]).unwrap();
			}
			let dlg = at(id);
			assert!(dlg.reset_deletes_saved());
			dlg.reset_history().unwrap();
			assert!(hist.iter().all(|p| !p.exists()));
		}
		// only the file of an item that keeps none: still asks, and it goes
		std::fs::write(config::instance_file(&d.0, 1), off).unwrap();
		keep::write(&hist[1], &[("cpu", b"x")]).unwrap();
		let dlg = at(1);
		assert!(dlg.reset_deletes_saved());
		dlg.reset_history().unwrap();
		assert!(!hist[1].exists() && !dlg.reset_deletes_saved());
		std::fs::remove_file(keep::reset_mark(&data)).unwrap();
		std::fs::remove_dir(&data).unwrap();
	}

	// Out since 2026-11-07: opening a file no longer rewrites it for shcl 3, per
	// backlog 2026110709261106. df03p checks what's left, the Format line on save.
	// // Test ID: deyr2
	// #[test]
	// #[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	// fn a_shcl_2_file_is_rewritten_on_open_and_every_save_names_its_format() {
	// 	let d = scratch("shcl2");
	// 	let path = d.0.join("t.shcl");
	// 	std::fs::write(&path, "graph:\n\torder: mem, cpu\n").unwrap();
	// 	let mut dlg = Dialog::open(path.clone()).unwrap();
	// 	assert_eq!(dlg.look().order, ["mem", "cpu"]);
	// 	let opened = std::fs::read_to_string(&path).unwrap();
	// 	assert_eq!(
	// 		shcl::format_version(&opened),
	// 		Some(shcl::FORMAT_MAJOR),
	// 		"{opened}"
	// 	);
	// 	assert!(dlg.set_text("border", "2"));
	// 	dlg.apply().unwrap();
	// 	let saved = std::fs::read_to_string(&path).unwrap();
	// 	assert_eq!(saved.matches(shcl::FORMAT_LINE).count(), 1, "{saved}");
	//
	// 	let fresh = d.0.join("fresh.shcl");
	// 	let mut dlg = Dialog::open(fresh.clone()).unwrap();
	// 	assert!(dlg.set_text("border", "2"));
	// 	dlg.apply().unwrap();
	// 	let text = std::fs::read_to_string(&fresh).unwrap();
	// 	assert!(
	// 		text.starts_with(&format!("{HEADER}{}\n", shcl::FORMAT_LINE)),
	// 		"{text}"
	// 	);
	// }

	// Test ID: df03p
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn open_writes_nothing() {
		let d = scratch("format");
		let path = d.0.join("t.shcl");
		let old = "graph:\n\torder: mem, cpu\n";
		std::fs::write(&path, old).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		// a 2.x list is an error in 3, so its line goes
		assert_eq!(dlg.look().order, config::Look::default().order);
		assert_eq!(std::fs::read_to_string(&path).unwrap(), old);
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let saved = std::fs::read_to_string(&path).unwrap();
		assert_eq!(saved.matches(shcl::FORMAT_LINE).count(), 1, "{saved}");

		let fresh = d.0.join("fresh.shcl");
		let mut dlg = Dialog::open(fresh.clone()).unwrap();
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&fresh).unwrap();
		assert!(text.starts_with(&format!("{HEADER}{}\n", shcl::FORMAT_LINE)), "{text}");
	}

	// Test ID: debjc
	#[test]
	fn defaults_without_file() {
		let d = scratch("defaults");
		let dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		assert!(!dlg.dirty());
		let s = dlg.state("user");
		assert_eq!(s.text, "#00ff80");
		assert!(!s.can_reset);
		assert_eq!(dlg.state("width").number, 100.0);
	}

	// Test ID: den9y
	#[test]
	fn unreadable_file_is_error() {
		use std::os::unix::fs::PermissionsExt as _;
		let d = scratch("unreadable");
		let path = d.0.join("t.shcl");
		// a folder can't be read as a file, even by root
		std::fs::create_dir(&path).unwrap();
		let e = Dialog::open(path.clone()).err().unwrap();
		std::fs::remove_dir(&path).unwrap();
		assert_eq!(e, format!("{} can't be read, since it's a folder.", path.display()));
		std::fs::write(&path, "graph.width: 120\n").unwrap();
		// Miri has no chmod
		if cfg!(miri) {
			return;
		}
		std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).unwrap();
		// root reads it anyway, and then it isn't the case under test
		if std::fs::read(&path).is_err() {
			assert!(Dialog::open(path.clone()).is_err());
		}
		std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
		assert_eq!(std::fs::read_to_string(&path).unwrap(), "graph.width: 120\n");
	}

	// Test ID: dejac
	#[test]
	fn sections_follow_graph_order() {
		let d = scratch("tab_order");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let tabs: Vec<String> = dlg.spec.tabs.iter().map(|t| t.label.clone()).collect();
		assert_eq!(tabs, ["General", "Graphs", "Themes", "Colors", "Outline"]);
		// each section by its heading, as the window shows it
		let labels = |dlg: &Dialog| -> Vec<String> {
			dlg.section_order()
				.iter()
				.map(|g| {
					let head = dlg.spec.settings.iter().find(|s| config::section_graph(&s.id) == Some(g.as_str()));
					head.unwrap_or_else(|| panic!("{g} has no heading")).label.clone()
				})
				.collect()
		};
		// the spec lists them in the default graph order
		let graphs = ["CPU", "Memory", "Processes", "GPU", "GPU memory", "Network", "Disk", "Temperature", "Swap", "Zswap", "Load", "tukzmon", "Battery"];
		assert_eq!(labels(&dlg), graphs);
		let last = dlg.graph_rows().len() - 1;
		assert!(dlg.move_graph(last, 0));
		assert!(dlg.move_graph(2, 4));
		let moved = ["Battery", "CPU", "Processes", "GPU", "Memory", "GPU memory", "Network", "Disk", "Temperature", "Swap", "Zswap", "Load", "tukzmon"];
		assert_eq!(labels(&dlg), moved);
		assert_eq!(dlg.spec.tabs.iter().map(|t| t.label.clone()).collect::<Vec<_>>(), tabs);
		dlg.reset(ORDER);
		assert_eq!(labels(&dlg), graphs);
	}

	// Test ID: dejma
	#[test]
	fn graph_color_sections() {
		let d = scratch("sections");
		let dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let sections = dlg.sections();
		let names: Vec<String> = dlg.graph_rows().into_iter().map(|r| r.name).collect();
		assert_eq!(dlg.section_order(), names);
		let colors = dlg.spec.tabs.iter().position(|t| t.label == "Colors").unwrap();
		for name in &names {
			let mode = dlg.id_at(&format!("{name}.mode")).unwrap();
			let mine: Vec<(&Setting, bool)> = dlg.spec.settings.iter().zip(sections).filter_map(|(s, at)| at.filter(|(g, _)| g == name).map(|(_, b)| (s, b))).collect();
			// one run of rows, all on the one tab, and every one of them this graph's
			let first = dlg.spec.settings.iter().position(|s| s.id == mine[0].0.id).unwrap();
			for (i, (s, _)) in mine.iter().enumerate() {
				assert_eq!(dlg.spec.settings[first + i].id, s.id, "{name}");
				assert_eq!(s.tab, colors, "{}", s.id);
				assert!(s.path.is_empty() || s.path.starts_with(&format!("{name}.")), "{} in {name}", s.id);
			}
			let beside: Vec<&str> = mine.iter().filter(|(_, b)| *b).map(|(s, _)| s.path.as_str()).filter(|p| !p.is_empty()).collect();
			let want: Vec<String> = ["border", "top", "bottom"].iter().map(|c| format!("{name}.colors.{c}")).collect();
			assert_eq!(beside, want, "{name}");
			let left: Vec<&str> = mine.iter().filter(|(_, b)| !*b).map(|(s, _)| s.id.as_str()).collect();
			assert!(left.contains(&mode), "{name}");
			assert!(left.iter().any(|id| dlg.spec.get(id).is_some_and(|s| s.control == Control::Color)), "{name}");
		}
		// no graph's rows outside its section
		for (s, at) in dlg.spec.settings.iter().zip(sections) {
			if s.tab == colors {
				assert!(at.is_some(), "{} is in no section", s.id);
			}
		}
	}

	// Test ID: dedqr
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn graph_order_round_trip() {
		let d = scratch("order");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		for typed in ["mem cpu", "mem, cpu"] {
			assert!(dlg.set_text("graph_order", typed));
			dlg.apply().unwrap();
			assert_eq!(config::Look::load(&path).unwrap().order, ["mem", "cpu"], "{typed}");
			// and the window takes the file back without a complaint
			assert!(Dialog::open(path.clone()).unwrap().apply().is_ok(), "{typed}");
		}
	}

	// Test ID: defkz
	#[test]
	fn graph_list_rows_in_order() {
		let d = scratch("list");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let names = |dlg: &Dialog| -> Vec<String> { dlg.graph_rows().into_iter().map(|r| r.name).collect() };
		assert_eq!(dlg.graph_rows()[1], GraphRow { name: "mem".into(), show: "show_memory".into(), width: "mem_width".into(), sample: "mem_sample".into(), time: "mem_time".into(), vertical: "mem_vertical".into() });
		// every graph the panel draws, so a new one can't be left off the list
		let default = tukzmon_core::config::Look::default().order;
		assert_eq!(names(&dlg), tukzmon_core::graphs::draw_order(&default));
		assert_eq!(names(&dlg).len(), tukzmon_core::graphs::draw_order(&[]).len());
		// the rest follow in the order the graphs were added
		assert!(dlg.set_text(ORDER, "mem, cpu"));
		assert_eq!(names(&dlg), ["mem", "cpu", "gpu", "vram", "net", "swap", "zswap", "load", "disk", "temp", "battery", "self", "procs"]);
		let listed = dlg.graph_list_ids();
		for id in ["show_cpu", "cpu_width", "cpu_time", "cpu_vertical", "show_memory", "mem_width", "mem_time", ORDER] {
			assert!(listed.contains(id), "{id}");
		}
		for id in ["width", "time_axis", "vertical_axis", "graphshead", "theme"] {
			assert!(!listed.contains(id), "{id}");
		}
		// a hidden graph's width and time axis can still be set
		assert!(dlg.set(&dlg.graph_rows()[0].show.clone(), &Value::Bool(false)));
		assert!(dlg.state("mem_width").counts && dlg.state("mem_time").counts);
		assert!(dlg.state("cpu_width").counts);
	}

	// Test ID: defm0
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn drag_saves_order_keeps_unknown() {
		let d = scratch("drag");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(!dlg.move_graph(0, 13));
		assert!(!dlg.dirty());
		assert!(dlg.move_graph(0, 1));
		assert_eq!(dlg.state(ORDER).text, "mem cpu procs gpu vram net disk temp swap zswap load self battery");
		dlg.apply().unwrap();
		assert_eq!(config::Look::load(&path).unwrap().order, ["mem", "cpu", "procs", "gpu", "vram", "net", "disk", "temp", "swap", "zswap", "load", "self", "battery"]);
		assert!(dlg.move_graph(1, 0));
		assert!(!dlg.state(ORDER).can_reset);
		assert!(dlg.set_text(ORDER, "nope mem cpu"));
		assert!(dlg.move_graph(0, 1));
		assert_eq!(dlg.state(ORDER).text, "cpu mem gpu vram net swap zswap load disk temp battery self procs nope");
	}

	// Test ID: df34m
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn change_and_revert_is_noop() {
		let d = scratch("back");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("max_days", "29"));
		assert!(dlg.dirty());
		assert!(dlg.set_text("max_days", "28"));
		assert!(!dlg.dirty(), "back at the default");
		let t = dlg.slider("sample_ms").map(|s| s.to_t(1000.0)).unwrap();
		dlg.set_slider("sample_ms", 0.9);
		assert!(dlg.dirty());
		dlg.set_slider("sample_ms", t + 0.001);
		assert!(!dlg.dirty(), "a slider back on its default");
		assert!(dlg.set_text("user", "123abc"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(!text.contains("max_days") && !text.contains("sample_ms"), "{text}");
	}

	// Test ID: debjd
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn apply_writes_changes_only() {
		let d = scratch("apply");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("user", "123abc"));
		assert!(dlg.dirty());
		dlg.apply().unwrap();
		assert!(!dlg.dirty());
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.starts_with("##"));
		assert!(text.contains("#123abc"));
		assert!(!text.contains("width"));
		assert_eq!(config::Look::load(&path).unwrap()[Which::Cpu].colors[2], config::Rgb(0x12, 0x3a, 0xbc));
	}

	// Test ID: deqw1
	#[cfg(unix)]
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn apply_through_dangling_link() {
		use std::os::unix::fs::symlink;
		let d = scratch("dangling");
		std::fs::create_dir_all(d.0.join("real")).unwrap();
		// a chain, with a relative and an absolute hop
		let path = d.0.join("t.shcl");
		symlink("mid.shcl", &path).unwrap();
		symlink(d.0.join("real/t.shcl"), d.0.join("mid.shcl")).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("user", "123abc"));
		dlg.apply().unwrap();
		for link in [&path, &d.0.join("mid.shcl")] {
			assert!(std::fs::symlink_metadata(link).unwrap().is_symlink(), "{}", link.display());
		}
		let text = std::fs::read_to_string(d.0.join("real/t.shcl")).unwrap();
		assert!(text.contains("#123abc"));
		// and once it's there, the next save still goes through
		assert!(dlg.set_text("user", "456def"));
		dlg.apply().unwrap();
		assert!(std::fs::symlink_metadata(&path).unwrap().is_symlink());
		assert!(std::fs::read_to_string(d.0.join("real/t.shcl")).unwrap().contains("#456def"));
	}

	// Test ID: debje
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn hand_edit_while_open_survives() {
		let d = scratch("hand");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		std::fs::write(&path, "graph:\n\twidth: 300\n").unwrap();
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let l = config::Look::load(&path).unwrap();
		assert_eq!((l.width, l.border), (300, 2));
		// and a reset in the window takes the line back out
		dlg.reset("border");
		dlg.apply().unwrap();
		assert_eq!(config::Look::load(&path).unwrap().border, 1);
	}

	// Out since 2026-10-29: a save drops what it can't place rather than
	// refusing, per backlog 2026102913122701. dekm0 checks it now.
	// // Test ID: debjf
	// #[test]
	// fn refuses_to_drop_lines_it_cant_place() {
	// 	let d = scratch("lose");
	// 	let path = d.0.join("t.shcl");
	// 	std::fs::write(&path, "graph:\n\twidht: 300\n").unwrap();
	// 	let mut dlg = Dialog::open(path.clone()).unwrap();
	// 	dlg.set_text("border", "2");
	// 	let e = dlg.apply().unwrap_err();
	// 	assert!(e.contains("graph.widht"), "{e}");
	// 	assert_eq!(
	// 		std::fs::read_to_string(&path).unwrap(),
	// 		"graph:\n\twidht: 300\n"
	// 	);
	// }

	// Test ID: dekm0
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn unplaceable_lines_dropped_on_save() {
		let d = scratch("old");
		let path = d.0.join("t.shcl");
		let old = "graph:\n\twidth: 300\n\twidht: 120\ncpu:\n\tsample_ms: 500\n\t: 7\n\
			themes:\n\tmine:\n\t\tname: Mine\n\t\tuser: blue\n\t\tzswap_ratio: \"#123456\"\n\t\tcpu_low: \"#010203\"\n";
		let doc = shcl::Document::parse(old);
		assert!(doc.diagnostics().iter().any(|d| d.severity == shcl::Severity::Error), "wants a line that doesn't parse");
		std::fs::write(&path, old).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		for gone in ["widht", "sample_ms", ": 7", "blue", "zswap_ratio"] {
			assert!(!text.contains(gone), "{gone} in {text}");
		}
		assert!(text.contains("mine:") && text.contains("#010203"), "{text}");
		let l = config::Look::load(&path).unwrap();
		assert_eq!((l.width, l.border), (300, 2));
		assert!(!dlg.dirty());
		// the file it wrote is one it reads back the same
		let back = Dialog::open(path.clone()).unwrap();
		assert_eq!(back.look(), dlg.look());
	}

	// Test ID: der5j
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn apply_keeps_hand_comments() {
		let d = scratch("notes");
		let path = d.0.join("t.shcl");
		let mine = "# mine\ngraph:\n\twidth: 300  # why\n\tborder: 5  # thin\n\twidht: 120  # typo\n";
		std::fs::write(&path, mine).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.starts_with(HEADER), "{text}");
		for kept in ["# mine\n", "width: 300  # why\n"] {
			assert!(text.contains(kept), "{kept:?} in {text}");
		}
		for gone in ["widht", "typo", "border: 5"] {
			assert!(!text.contains(gone), "{gone} in {text}");
		}
		let l = config::Look::load(&path).unwrap();
		assert_eq!((l.width, l.border), (300, 2));
		// a second save keeps them too, and the header only once
		assert!(dlg.set_text("border", "3"));
		dlg.apply().unwrap();
		let again = std::fs::read_to_string(&path).unwrap();
		assert!(again.contains("# mine\n") && again.contains("# why"), "{again}");
		assert_eq!(again.matches(HEADER).count(), 1, "{again}");
	}

	// Test ID: debjg
	#[test]
	fn bad_input_is_ignored() {
		let d = scratch("bad");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		assert!(!dlg.set_text("width", "huge"));
		assert!(!dlg.set_text("width", "5000"));
		assert!(!dlg.set_text("user", "#12"));
		assert!(!dlg.set_text("nope", "1"));
		assert!(!dlg.dirty());
	}

	// Test ID: df3nh
	#[test]
	fn remote_session_greys_rows() {
		let d = scratch("remote");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		assert!(dlg.set_text("sample_ms", "400"));
		let set_aside = ["sample_ms", "animate", "cpu_sample", "net_sample"];
		for id in set_aside {
			assert!(dlg.state(id).counts, "{id}");
		}
		assert!(dlg.state(config::CALM_REMOTE).tip.ends_with("isn't a remote desktop session."));
		dlg.watch_session(Watch::fixed(Session::Remote));
		assert!(!dlg.follow_session());
		assert!(dlg.state(config::CALM_REMOTE).tip.ends_with("This is a remote desktop session."));
		for id in set_aside {
			let s = dlg.state(id);
			assert!(!s.counts, "{id}");
			assert!(s.tip.starts_with("Reduce motion in remote session, on the General tab,"), "{id}: {}", s.tip);
		}
		assert!(dlg.state(config::CALM_REMOTE).counts && dlg.state("cpu_width").counts);
		assert!(dlg.look().calmed());
		assert_eq!((dlg.look().rate(100), dlg.look().rate(300)), (1000, 2400));
		assert!(dlg.set(config::CALM_REMOTE, &Value::Bool(false)));
		assert!(dlg.state("sample_ms").counts && !dlg.look().calmed());
	}

	// Test ID: dfxty
	#[test]
	fn greyed_tip_says_why() {
		let d = scratch("greyed-why");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let cases = [("max_days", "keep_history", "Turn on Keep across restarts to use this."), ("disk_drives", "show_disk", "Turn on Disk, on the Graphs tab, to use this."), ("back_top", "back_all", "Turn on One background for every graph to use this.")];
		for (id, gate, why) in cases {
			let plain = dlg.state(id).tip;
			assert!(!plain.is_empty() && !plain.starts_with("Turn on"), "{id}: {plain}");
			assert!(dlg.set(gate, &Value::Bool(false)));
			let s = dlg.state(id);
			assert!(!s.counts, "{id}");
			assert_eq!(s.tip, format!("{why}\n\n{plain}"), "{id}");
			assert!(dlg.set(gate, &Value::Bool(true)));
			assert_eq!(dlg.state(id).tip, plain, "{id}");
		}
		assert!(dlg.state("net_split").tip.starts_with("Turn on Network, on the Graphs tab, to use this.\n\n"));
		// the remote session's why starts the tip the same way
		dlg.watch_session(Watch::fixed(Session::Remote));
		let tip = dlg.state("net_sample").tip;
		assert!(tip.starts_with("Reduce motion in remote session, on the General tab,"), "{tip}");
	}

	// Test ID: dfsfs
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn remote_session_saves_kept_values() {
		let d = scratch("remote-save");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("sample_ms", "400"));
		dlg.watch_session(Watch::fixed(Session::Remote));
		// the previews follow the session, but the file keeps the saved values
		assert!(dlg.look().calmed());
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("sample_ms: 400"), "{text}");
		assert!(!text.contains("animate") && !text.contains("calm_remote"), "{text}");
		assert!(!config::Look::load(&path).unwrap().calmed());
	}

	// Test ID: decb5
	#[test]
	fn box_exceeds_slider_range() {
		let d = scratch("reach");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		assert!(dlg.set_text("width", "2000"));
		let s = dlg.state("width");
		assert_eq!(s.number, 2000.0);
		assert_eq!(s.slider, 1.0);
		assert!(s.tip.contains("16 to 4096"), "{}", s.tip);
		dlg.set_slider("width", 1.0);
		assert_eq!(dlg.state("width").number, 1024.0);
		dlg.set_slider("width", 0.0);
		assert_eq!(dlg.state("width").number, 24.0);
		assert!(dlg.set_text("width", "16"));
		assert_eq!(dlg.state("width").slider, 0.0, "below the slider's range");
		assert!(dlg.set_text("sample_ms", "50"));
		assert_eq!(dlg.state("sample_ms").slider, 0.0, "below the slider's range");
		assert!(dlg.set_text("sample_ms", "30000"));
		assert!(dlg.set_text("border", "10"));
		assert!(!dlg.set_text("border", "17"));
		assert!(!dlg.set_text("spikes", "101"));
		assert!(!dlg.state("spikes").tip.contains("The slider goes"));
	}

	// Test ID: debjh
	#[test]
	fn slider_detents_and_gates() {
		let d = scratch("slider");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let s = dlg.slider("width").unwrap().clone();
		dlg.set_slider("width", s.to_t(130.0));
		assert_eq!(dlg.state("width").number, 128.0);
		assert!(dlg.set_text("keep_history", "off"));
		assert!(!dlg.state("max_days").counts);
		// changing a row under a switch turns the switch back on
		assert!(dlg.set_text("max_days", "20"));
		assert!(dlg.state("keep_history").on);
	}

	// Test ID: deccm
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn theme_changes_saved() {
		let d = scratch("theme");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Default");
		assert!(dlg.state("width").choice.is_empty());
		assert!(dlg.set_text("theme", "neon"));
		assert_eq!(dlg.state("user").text, "#39ff14");
		assert!(dlg.set_text("user", "#111111"));
		assert_eq!(dlg.state("theme").choice, "Neon *");
		dlg.apply().unwrap();
		let dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Neon *");
		assert_eq!(dlg.state("user").text, "#111111");
		assert_eq!(dlg.state("nice").text, "#1f6a10");
	}

	// Test ID: dfh8b
	#[test]
	#[cfg_attr(miri, ignore = "the open reads a file, which Miri can't")]
	fn blur_rows_follow_build() {
		let d = scratch("blur");
		let dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		for id in ["blur_x", "blur_y"] {
			assert_eq!(dlg.state(id).shown, config::BLUR, "{id}");
		}
		assert_eq!(dlg.state("blur_x").text, "0.5");
		assert!(dlg.state("net_split").shown);
	}

	// Test ID: decdn
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn mode_swaps_rows() {
		let d = scratch("mode");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		let shown = |dlg: &Dialog, id: &str| dlg.state(id).shown;
		assert_eq!(dlg.state("cpu_mode").text, "detailed");
		for id in ["cpuhead", "user", "iowait"] {
			assert!(shown(&dlg, id), "{id}");
		}
		for id in ["cpugradhead", "cpu_low", "cpu_medium", "cpu_high"] {
			assert!(!shown(&dlg, id), "{id}");
		}
		assert!(shown(&dlg, "back_top") && shown(&dlg, "theme"));
		assert!(dlg.set_text("cpu_mode", "gradient"));
		assert!(shown(&dlg, "cpu_low") && !shown(&dlg, "user"));
		assert_eq!(dlg.state("theme").choice, "Default *");
		assert!(!dlg.set_text("cpu_mode", "plaid"));
		// Fire picks the mode with its colors, and the revert arrow takes it back
		assert!(dlg.set_text("theme", "fire"));
		assert_eq!(dlg.state("theme").choice, "Fire");
		assert_eq!(dlg.state("cpu_high").text, "#7fd4ff");
		dlg.apply().unwrap();
		let l = config::Look::load(&path).unwrap();
		assert_eq!(l[Which::Cpu].mode, config::Mode::Gradient);
		assert_eq!(l[Which::Cpu].gradient[0], config::Rgb(0x8b, 0x1a, 0));
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(shown(&dlg, "cpu_medium"));
		// a theme saved from it keeps the mode
		dlg.save_theme_as("Embers").unwrap();
		dlg.reset("theme");
		assert!(!shown(&dlg, "cpu_medium"));
		assert!(dlg.set_text("theme", "embers"));
		assert!(shown(&dlg, "cpu_medium"));
		dlg.apply().unwrap();
		assert_eq!(config::Look::load(&path).unwrap()[Which::Cpu].mode, config::Mode::Gradient);
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("cpu_mode: gradient"), "{text}");
	}

	// Test ID: dece0
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn transparent_survives_pick_and_roll() {
		let d = scratch("clear");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(!dlg.state("transparent").on);
		assert!(dlg.set_text("transparent", "on"));
		assert!(dlg.set_text("theme", "fire"));
		dlg.randomize_from(7);
		assert!(dlg.set_text("theme", "pastel"));
		assert!(dlg.state("transparent").on);
		assert_eq!(dlg.state("theme").choice, "Pastel");
		dlg.apply().unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.state("transparent").on);
		assert!(config::Look::load(&path).unwrap().transparent);
		// Save as doesn't take it into the theme
		dlg.save_theme_as("Clear").unwrap();
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		let themes = &text[text.find("themes:").unwrap()..];
		assert!(!themes.contains("transparent"), "{text}");
	}

	// Test ID: dejkz
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn shared_color_ticks_override() {
		let d = scratch("overrides");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		// Default has both on
		assert!(dlg.state("border_color").counts && dlg.state("back_top").counts);
		assert!(dlg.set_text("border_all", "off"));
		assert!(dlg.set_text("back_all", "off"));
		assert!(!dlg.state("border_color").counts);
		assert!(!dlg.state("back_top").counts);
		dlg.randomize_from(42);
		assert_eq!(dlg.state("border_all").text, "off");
		assert_eq!(dlg.state("back_all").text, "off");
		assert_eq!(dlg.state("cpu_back_top").text, crate::dice::theme(42).into_iter().find(|(id, _)| *id == "cpu_back_top").unwrap().1);
		// picking a shared color is asking for it everywhere
		assert!(dlg.set_text("back_top", "#123456"));
		assert_eq!(dlg.state("back_all").text, "on");
		assert_eq!(dlg.state("border_all").text, "off");
		dlg.randomize_from(43);
		assert_eq!(dlg.state("back_all").text, "on");
		assert_eq!(dlg.state("border_all").text, "off");
		// unticked before the rolled colors, and still off once saved
		dlg.apply().unwrap();
		let l = config::Look::load(&path).unwrap();
		assert_eq!(l[Which::Mem].outline.top, l.top);
		assert_eq!(l[Which::Mem].outline.bottom, l.bottom);
		assert_ne!(l[Which::Mem].outline.border, l.border_color);
		// a theme pick takes the theme's, which is off
		assert!(dlg.set_text("theme", "fire"));
		assert_eq!(dlg.state("back_all").text, "off");
	}

	// Test ID: dejng
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn unticked_overrides_reload() {
		let d = scratch("untick");
		let grey = config::Look::default()[Which::Mem].outline;
		let mine = config::Rgb(0xaa, 0, 0);
		// Default keeps a change, Custom its own set
		for (n, start) in ["theme:\n\tname: default\n", ""].into_iter().enumerate() {
			let path = d.0.join(format!("t{n}.shcl"));
			std::fs::write(&path, start).unwrap();
			let mut dlg = Dialog::open(path.clone()).unwrap();
			assert!(dlg.set_text("border_color", "#123456"));
			assert!(dlg.set_text("back_top", "#654321"));
			assert!(dlg.set_text("cpu_border_color", "#aa0000"));
			dlg.apply().unwrap();
			let l = config::Look::load(&path).unwrap();
			assert_eq!(l[Which::Mem].outline.border, config::Rgb(0x12, 0x34, 0x56), "{n}");
			assert_eq!(l[Which::Cpu].outline.border, config::Rgb(0x12, 0x34, 0x56), "{n}");
			assert_eq!(l[Which::Own].outline.top, config::Rgb(0x65, 0x43, 0x21), "{n}");
			assert!(dlg.set_text("border_all", "off"));
			assert!(dlg.set_text("back_all", "off"));
			dlg.apply().unwrap();
			let l = config::Look::load(&path).unwrap();
			assert_eq!(l[Which::Cpu].outline, config::Outline { border: mine, ..grey }, "{n}");
			assert_eq!([l[Which::Mem].outline, l[Which::Own].outline], [grey; 2], "{n}");
			// and again through a window opened on that file
			let mut dlg = Dialog::open(path.clone()).unwrap();
			assert_eq!(dlg.state("border_color").text, "#123456", "{n}");
			assert!(dlg.set_text("border", "2"));
			dlg.apply().unwrap();
			let l = config::Look::load(&path).unwrap();
			assert_eq!([l[Which::Mem].outline, l[Which::Disk].outline], [grey; 2], "{n}");
			assert_eq!(l[Which::Cpu].outline.border, mine, "{n}");
		}
		// a file from before each graph had its own still saves, and keeps its look
		let path = d.0.join("old.shcl");
		std::fs::write(&path, "graph:\n\tcolors:\n\t\tborder: \"#123456\"\n").unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		let doc = shcl::Document::parse(&text);
		assert!(!doc.exists("graph.colors.border"), "{text}");
		assert!(doc.exists("graph.overrides.colors.border"), "{text}");
		let l = config::Look::load(&path).unwrap();
		assert_eq!(l[Which::Net].outline.border, config::Rgb(0x12, 0x34, 0x56));
		assert_eq!(l.border_color, config::Rgb(0x12, 0x34, 0x56));
	}

	// Test ID: der3r
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn old_disk_log_scale_migrates() {
		let d = scratch("disk_log");
		let path = d.0.join("old.shcl");
		std::fs::write(&path, "disk:\n\tlog: true\n").unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("disk_vertical").text, "log10");
		assert!(dlg.set_text("border", "2"));
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		let doc = shcl::Document::parse(&text);
		assert!(!doc.exists("disk.log"), "{text}");
		assert_eq!(doc.get_string("disk.vertical").unwrap(), "log10", "{text}");
		let l = config::Look::load(&path).unwrap();
		assert_eq!(l[Which::Disk].vertical, Some(tukzmon_core::render::Vertical::Log10));
	}

	// Test ID: dejjv
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn margins_follow_theme() {
		let d = scratch("margins");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "neon"));
		assert!(dlg.set_text("margin_lr", "5"));
		assert_eq!(dlg.state("theme").choice, "Neon *");
		dlg.randomize_from(42);
		assert_eq!(dlg.state("margin_lr").text, "5");
		assert_eq!(dlg.state("margin_tb").text, "2");
		// a saved theme keeps it, as a number, and the panel reads it
		dlg.save_theme_as("Wide").unwrap();
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("margin_lr: 5\n"), "{text}");
		assert_eq!(config::Look::load(&path).unwrap().margin_lr, 5);
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Wide");
		assert_eq!(dlg.state("margin_lr").text, "5");
		assert!(dlg.set_text("theme", "fire"));
		assert_eq!(dlg.state("margin_lr").text, "2");
	}

	// Test ID: decdq
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn randomize_recolors_theme() {
		let d = scratch("dice");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "fire"));
		dlg.randomize_from(42);
		assert_eq!(dlg.state("theme").choice, "Fire *");
		assert_eq!(dlg.state("cpu_mode").text, "detailed");
		assert!(dlg.state("user").shown && !dlg.state("cpu_high").shown);
		let rolled = crate::dice::theme(42);
		for (id, v) in &rolled {
			assert_eq!(&dlg.state(id).text, v, "{id}");
		}
		// another roll, then Save as keeps that one whole
		let first_user = dlg.state("user").text;
		dlg.randomize_from(43);
		assert_ne!(dlg.state("user").text, first_user);
		dlg.save_theme_as("Lucky").unwrap();
		dlg.apply().unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Lucky");
		for (id, v) in crate::dice::theme(43) {
			assert_eq!(dlg.state(id).text, v, "{id}");
		}
		// picking a theme drops a roll
		dlg.randomize_from(44);
		assert!(dlg.set_text("theme", "default"));
		assert_eq!(dlg.state("user").text, "#00ff80");
		assert_eq!(dlg.state("theme").choice, "Default");
	}

	// Test ID: deccn
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn custom_revert_to_default() {
		let d = scratch("custom");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "custom"));
		assert!(dlg.set_text("user", "#123456"));
		dlg.apply().unwrap();
		assert_eq!(config::Look::load(&path).unwrap()[Which::Cpu].colors[2], config::Rgb(0x12, 0x34, 0x56));
		dlg.reset("theme");
		dlg.apply().unwrap();
		let dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Default");
		assert_eq!(dlg.state("user").text, "#00ff80");
		assert!(!dlg.dirty());
	}

	// Test ID: deqqp
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn custom_keeps_edit_on_pick() {
		let d = scratch("custom_left");
		let path = d.0.join("t.shcl");
		let file = "theme:\n\tname: custom\ncpu:\n\tcolors:\n\t\tuser: \"#112233\"\n\t\tnice: \"#445566\"\n";
		std::fs::write(&path, file).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Custom");
		assert!(dlg.set_text("user", "#abcdef"));
		assert!(dlg.set_text("theme", "default"));
		assert!(dlg.set_text("theme", "custom"));
		assert_eq!(dlg.state("user").text, "#abcdef", "as the window shows it");
		assert!(dlg.set_text("theme", "default"));
		dlg.apply().unwrap();
		assert_eq!(dlg.state("theme").choice, "Default");
		for dlg in [&mut dlg, &mut Dialog::open(path.clone()).unwrap()] {
			assert!(dlg.set_text("theme", "custom"));
			assert_eq!(dlg.state("user").text, "#abcdef");
			assert_eq!(dlg.state("nice").text, "#445566", "untouched");
		}
		// a roll on Custom is kept the same way
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "custom"));
		dlg.randomize_from(7);
		let rolled = crate::dice::theme(7);
		assert!(dlg.set_text("theme", "default"));
		dlg.apply().unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "custom"));
		for (id, v) in &rolled {
			assert_eq!(&dlg.state(id).text, v, "{id}");
		}
		// and a hand edit made meanwhile to a row the window didn't change stays
		std::fs::write(&path, file).unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("user", "#fedcba"));
		std::fs::write(&path, format!("{file}graph:\n\twidth: 300\n")).unwrap();
		assert!(dlg.set_text("theme", "default"));
		dlg.apply().unwrap();
		assert_eq!(config::Look::load(&path).unwrap().width, 300);
		let mut dlg = Dialog::open(path).unwrap();
		assert!(dlg.set_text("theme", "custom"));
		assert_eq!(dlg.state("user").text, "#fedcba");
	}

	// Test ID: deccy
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn save_as_new_theme() {
		let d = scratch("save_as");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.theme_buttons(), ThemeButtons::default());
		assert!(dlg.set_text("theme", "neon"));
		assert!(dlg.set_text("user", "#111111"));
		assert!(dlg.save_theme_as("  ").is_err());
		assert!(dlg.save_theme_as("nEon").is_err());
		assert!(dlg.save_theme_as("Custom").is_err());
		dlg.save_theme_as(" Night ").unwrap();
		assert_eq!(dlg.state("theme").choice, "Night");
		assert_eq!(dlg.state("user").text, "#111111");
		assert_eq!(dlg.state("nice").text, "#1f6a10");
		assert!(!dlg.state("user").can_reset);
		assert_eq!(dlg.state("theme").options.iter().map(|(_, l)| l.as_str()).nth(9), Some("Night"));
		let b = dlg.theme_buttons();
		assert!(!b.save && b.rename && b.delete);
		assert!(dlg.save_theme_as("night").is_err());
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("name: night"), "{text}");
		assert_eq!(text.matches("\"#").count(), 110, "{text}");
		assert!(!text.contains("kept"), "{text}");
		let dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Night");
		assert!(!dlg.dirty());
		assert_eq!(config::Look::load(&path).unwrap()[Which::Cpu].colors[2], config::Rgb(0x11, 0x11, 0x11));
	}

	// Test ID: deccz
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn save_updates_theme() {
		let d = scratch("save");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		dlg.save_theme_as("Mine").unwrap();
		dlg.apply().unwrap();
		assert!(dlg.set_text("user", "#222222"));
		assert_eq!(dlg.state("theme").choice, "Mine *");
		assert!(dlg.theme_buttons().save);
		dlg.save_theme();
		assert_eq!(dlg.state("theme").choice, "Mine");
		assert!(!dlg.theme_buttons().save);
		assert!(dlg.dirty());
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("#222222") && !text.contains("kept"), "{text}");
		// the theme picked again gives the saved color
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "default"));
		assert!(dlg.set_text("theme", "mine"));
		assert_eq!(dlg.state("user").text, "#222222");
	}

	// Test ID: decd0
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn theme_rename_delete() {
		let d = scratch("rename");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		dlg.rename_theme("Nope").unwrap();
		assert!(!dlg.dirty());
		dlg.save_theme_as("Mine").unwrap();
		dlg.save_theme_as("Other").unwrap();
		assert!(dlg.rename_theme("mine").is_err());
		dlg.rename_theme("OTHER").unwrap();
		assert_eq!(dlg.theme_name(), "OTHER");
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("name: OTHER") && text.contains("name: other"), "{text}");
		dlg.delete_theme();
		assert_eq!(dlg.state("theme").choice, "Default");
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("mine") && !text.contains("other"), "{text}");
		let dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("theme").choice, "Default");
		assert_eq!(dlg.state("theme").options.len(), 11);
	}

	// Test ID: decd1
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn hand_saved_theme_survives() {
		let d = scratch("merge");
		let path = d.0.join("t.shcl");
		std::fs::write(&path, "themes:\n\tgone:\n\t\tuser: \"#010101\"\n").unwrap();
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "gone"));
		dlg.delete_theme();
		dlg.save_theme_as("Mine").unwrap();
		std::fs::write(&path, "themes:\n\tgone:\n\t\tuser: \"#010101\"\n\thand:\n\t\tuser: \"#020202\"\n").unwrap();
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(!text.contains("gone") && text.contains("#020202") && text.contains("mine:"), "{text}");
		assert_eq!(dlg.state("theme").options.len(), 12);
	}

	// Test ID: der2h
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn two_windows_one_new_name() {
		let d = scratch("two_windows");
		let path = d.0.join("t.shcl");
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		first.save_theme_as("Mine").unwrap();
		first.apply().unwrap();
		let firsts = first.themes[0].clone();
		second.randomize_from(7);
		second.save_theme_as("mine").unwrap();
		second.apply().unwrap();
		let doc = shcl::Document::parse(&std::fs::read_to_string(&path).unwrap());
		let saved = config::saved_themes(&doc);
		assert_eq!(saved.len(), 2, "{saved:?}");
		assert!(saved.contains(&firsts), "{saved:?}");
		let seconds = saved.iter().find(|t| t.key != firsts.key).unwrap();
		assert_eq!(seconds.name, "mine 2");
		assert_ne!(seconds.colors, firsts.colors);
		assert_eq!(second.state("theme").choice, "mine 2");
		let reread = Dialog::open(path).unwrap();
		assert_eq!(reread.state("theme").choice, "mine 2");
	}

	// Test ID: df320
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn color_survives_other_window_pick() {
		let d = scratch("picked_elsewhere");
		let path = d.0.join("t.shcl");
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		let mut third = Dialog::open(path.clone()).unwrap();
		second.save_theme_as("Mine").unwrap();
		second.apply().unwrap();
		assert!(first.set_text("user", "#abcdef"));
		assert_eq!(first.state("theme").choice, "Default *");
		first.apply().unwrap();
		for dlg in [&first, &Dialog::open(path.clone()).unwrap()] {
			assert_eq!(dlg.state("theme").choice, "Default *");
			assert_eq!(dlg.state("user").text, "#abcdef");
			assert_eq!(dlg.themes.len(), 1, "the other window's theme stays");
		}
		// one that changed nothing on the theme leaves the file's pick alone
		assert!(third.set_text("width", "300"));
		third.apply().unwrap();
		let reread = Dialog::open(path.clone()).unwrap();
		assert_eq!(reread.state("theme").choice, "Default *");
		assert_eq!(reread.state("user").text, "#abcdef");
		assert_eq!(config::Look::load(&path).unwrap().width, 300);
		// a Custom color edited on Custom brings Custom with it
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		assert!(first.set_text("theme", "custom"));
		first.apply().unwrap();
		let mut first = Dialog::open(path.clone()).unwrap();
		assert!(second.set_text("theme", "mine"));
		second.apply().unwrap();
		assert!(first.set_text("nice", "#123456"));
		first.apply().unwrap();
		let reread = Dialog::open(path.clone()).unwrap();
		assert_eq!(reread.state("theme").choice, "Custom");
		assert_eq!(reread.state("nice").text, "#123456");
		// a theme deleted elsewhere, but changed on here, comes back with the change
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text("theme", "mine"));
		dlg.apply().unwrap();
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		second.delete_theme();
		second.apply().unwrap();
		assert!(first.set_text("user", "#0a0b0c"));
		first.apply().unwrap();
		let reread = Dialog::open(path).unwrap();
		assert_eq!(reread.state("theme").choice, "Mine *");
		assert_eq!(reread.state("user").text, "#0a0b0c");
	}

	// Test ID: df321
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn rename_keeps_other_windows_colors() {
		let d = scratch("renamed_here");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		dlg.save_theme_as("Mine").unwrap();
		dlg.apply().unwrap();
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		assert!(second.set_text("user", "#abcdef"));
		second.save_theme();
		second.apply().unwrap();
		first.rename_theme("Ours").unwrap();
		first.apply().unwrap();
		for dlg in [&first, &Dialog::open(path.clone()).unwrap()] {
			assert_eq!(dlg.state("theme").choice, "Ours");
			assert_eq!(dlg.state("user").text, "#abcdef");
		}
		// a color each, saved into the theme in 2 windows, both stay
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		assert!(first.set_text("nice", "#123456"));
		first.save_theme();
		first.apply().unwrap();
		assert!(second.set_text("user", "#654321"));
		second.save_theme();
		second.apply().unwrap();
		let reread = Dialog::open(path).unwrap();
		assert_eq!(reread.state("theme").choice, "Ours");
		assert_eq!(reread.state("nice").text, "#123456");
		assert_eq!(reread.state("user").text, "#654321");
	}

	// Test ID: dezea
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn new_themes_dont_collide() {
		let d = scratch("two_moved");
		let path = d.0.join("t.shcl");
		let mut first = Dialog::open(path.clone()).unwrap();
		let mut second = Dialog::open(path.clone()).unwrap();
		first.save_theme_as("A").unwrap();
		first.save_theme_as("A 2").unwrap();
		first.apply().unwrap();
		second.save_theme_as("a").unwrap();
		second.save_theme_as("a 2").unwrap();
		second.apply().unwrap();
		let doc = shcl::Document::parse(&std::fs::read_to_string(&path).unwrap());
		let saved: Vec<(String, String)> = config::saved_themes(&doc).into_iter().map(|t| (t.key, t.name)).collect();
		let want = [("a", "A"), ("a_2", "A 2"), ("a_3", "a 3"), ("a_2_2", "a 2 2")];
		let want: Vec<(String, String)> = want.iter().map(|(k, n)| ((*k).into(), (*n).into())).collect();
		assert_eq!(saved, want);
		assert_eq!(second.state("theme").choice, "a 2 2");
		assert_eq!(second.model.values.changed_on.get(THEME), None);
	}

	// Out since 2026-10-29: a theme line it can't read is dropped rather than
	// stopping the save, per backlog 2026102913122701. dekm0 checks it now.
	// // Test ID: decd2
	// #[test]
	// fn a_theme_line_it_cant_read_stops_the_save() {
	// 	let d = scratch("bad_theme");
	// 	let path = d.0.join("t.shcl");
	// 	let text = "themes:\n\tmine:\n\t\tuser: blue\n";
	// 	std::fs::write(&path, text).unwrap();
	// 	let mut dlg = Dialog::open(path.clone()).unwrap();
	// 	assert!(dlg.set_text("border", "2"));
	// 	let e = dlg.apply().unwrap_err();
	// 	assert!(e.contains("themes.mine.user"), "{e}");
	// 	assert_eq!(std::fs::read_to_string(&path).unwrap(), text);
	// }

	// Test ID: decbz
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn time_axis_default_dropdown() {
		let d = scratch("curve");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert_eq!(dlg.state("time_axis").text, "smooth");
		assert!(!dlg.set_text("time_axis", "squiggly"));
		assert!(dlg.set_text("time_axis", "linear"));
		// spike emphasis still counts, for a graph with a log axis of its own
		assert!(dlg.state("spikes").counts);
		dlg.apply().unwrap();
		let text = std::fs::read_to_string(&path).unwrap();
		assert!(text.contains("time: linear"), "{text}");
	}

	// Test ID: decd3
	#[test]
	fn picker_cancel_restores_row() {
		let d = scratch("pick_cancel");
		let mut dlg = Dialog::open(d.0.join("t.shcl")).unwrap();
		let was = dlg.state("user").text;
		assert!(!dlg.pick_open("width"), "not a color row");
		assert!(dlg.pick_open("user"));
		let start = dlg.pick_hsv().unwrap();
		assert_eq!(pick::hex(pick::to_rgb(start)), was);
		// the square's top left is white at any hue
		dlg.pick_set(Hsv { s: 0.0, v: 1.0, ..start });
		assert_eq!(dlg.state("user").text, "#ffffff", "the row follows at once");
		assert_eq!(dlg.state("theme").choice, "Default *");
		assert!(dlg.dirty());
		dlg.pick_close(false);
		assert_eq!(dlg.state("user").text, was);
		assert_eq!(dlg.state("theme").choice, "Default");
		assert!(!dlg.dirty());
		assert_eq!(dlg.model.values, dlg.saved.values, "a save would still write the row");
		// and with it closed, nothing moves the row
		dlg.pick_set(Hsv { s: 0.0, v: 1.0, ..start });
		assert_eq!(dlg.state("user").text, was);
	}

	// Test ID: decd4
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn picker_ok_keeps_color() {
		let d = scratch("pick_ok");
		let path = d.0.join("t.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.pick_open("nice"));
		assert!(!dlg.pick_type(Field::Hex, "#33"), "half-typed changes nothing");
		assert!(dlg.pick_type(Field::Hex, "#3366cc"));
		let hsv = dlg.pick_hsv().unwrap();
		assert_eq!(Field::Red.percent(hsv), Some(20));
		assert_eq!(Field::Blue.percent(hsv), Some(80));
		assert!(dlg.pick_type(Field::Red, "100"));
		assert_eq!(dlg.state("nice").text, "#ff66cc");
		dlg.pick_close(true);
		assert!(dlg.pick_hsv().is_none());
		assert_eq!(dlg.state("nice").text, "#ff66cc");
		dlg.apply().unwrap();
		let dlg = Dialog::open(path).unwrap();
		assert_eq!(dlg.state("nice").text, "#ff66cc");
		assert_eq!(dlg.state("theme").choice, "Default *");
	}

	// A theme color changed and put back is no change, so the next change on
	// that theme is saved, by one window or another (2026120116022501).
	// Test ID: dg3kb
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn theme_change_after_revert_saved() {
		type GoBack = fn(&mut Dialog);
		let d = scratch("revert_then_change");
		// each way a color goes back to the theme's own, on Default and on Fire
		let back: [(&str, GoBack); 4] = [
			("revert arrow", |dlg| {
				assert!(dlg.set_text("user", "#123456"));
				dlg.reset("user");
			}),
			("typed back", |dlg| {
				let was = dlg.state("user").text;
				assert!(dlg.set_text("user", &was));
			}),
			("box off and on", |dlg| {
				let on = dlg.model.value("border_all", &NoEnv).as_bool();
				assert!(dlg.set("border_all", &Value::Bool(!on)));
				assert!(dlg.set("border_all", &Value::Bool(on)));
			}),
			("applied, then the revert arrow", |dlg| {
				assert!(dlg.set_text("user", "#123456"));
				dlg.apply().unwrap();
				dlg.reset("user");
			}),
		];
		for theme in ["default", "fire"] {
			for (how, go_back) in &back {
				let path = d.0.join(format!("{theme}_{}.shcl", how.replace(' ', "_")));
				let mut dlg = Dialog::open(path.clone()).unwrap();
				assert!(dlg.set_text(THEME, theme));
				dlg.apply().unwrap();
				go_back(&mut dlg);
				// a change already applied and put back is one to save
				assert_eq!(dlg.dirty(), how.starts_with("applied"), "{theme}, {how}: whether Apply has anything to save");
				dlg.apply().unwrap();
				assert!(dlg.set_text("nice", "#abcdef"));
				dlg.apply().unwrap();
				let again = Dialog::open(path.clone()).unwrap();
				assert_eq!(again.state("nice").text, "#abcdef", "{theme}, {how}:\n{}", std::fs::read_to_string(&path).unwrap());
				assert!(again.state("theme").choice.ends_with(" *"), "{theme}, {how}");
				// Randomize after it is saved too
				dlg.randomize_from(5);
				let rolled = dlg.state("user").text;
				dlg.apply().unwrap();
				assert_eq!(Dialog::open(path).unwrap().state("user").text, rolled, "{theme}, {how}, Randomize");
			}
		}
	}

	// A color put back in one window leaves the "*" colors another window
	// saved meanwhile (2026120116022501).
	// Test ID: dg3kc
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn revert_keeps_other_windows_star() {
		let d = scratch("revert_other");
		// the other window picks a theme and changes a color on it
		let path = d.0.join("pick.shcl");
		let mut a = Dialog::open(path.clone()).unwrap();
		let mut b = Dialog::open(path.clone()).unwrap();
		assert!(a.set_text(THEME, "primary"));
		assert!(a.set_text("user", "#abcdef"));
		a.apply().unwrap();
		assert!(b.set_text("nice", "#123456"));
		b.reset("nice");
		assert!(b.set_text("width", "300"));
		b.apply().unwrap();
		let again = Dialog::open(path).unwrap();
		assert_eq!((again.state("theme").choice.as_str(), again.state("user").text.as_str(), again.state("width").text.as_str()), ("Primary *", "#abcdef", "300"));
		// both change colors on one theme, and one puts its change back
		let path = d.0.join("same.shcl");
		let mut a = Dialog::open(path.clone()).unwrap();
		assert!(a.set_text("user", "#abcdef"));
		a.apply().unwrap();
		let mut b = Dialog::open(path.clone()).unwrap();
		assert!(b.set_text("nice", "#123456"));
		b.apply().unwrap();
		a.reset("user");
		a.apply().unwrap();
		let again = Dialog::open(path.clone()).unwrap();
		let default = Dialog::open(d.0.join("none.shcl")).unwrap();
		assert_eq!(again.state("nice").text, "#123456", "{}", std::fs::read_to_string(&path).unwrap());
		assert_eq!(again.state("user").text, default.state("user").text);
		// the other puts back this window's applied change, then this one changes another
		let path = d.0.join("other_reverts.shcl");
		let mut a = Dialog::open(path.clone()).unwrap();
		assert!(a.set_text("user", "#abcdef"));
		a.apply().unwrap();
		let mut b = Dialog::open(path.clone()).unwrap();
		b.reset("user");
		b.apply().unwrap();
		assert!(a.set_text("nice", "#123456"));
		a.apply().unwrap();
		let again = Dialog::open(path.clone()).unwrap();
		assert_eq!((again.state("nice").text.as_str(), again.state("user").text.as_str()), ("#123456", default.state("user").text.as_str()), "{}", std::fs::read_to_string(&path).unwrap());
	}

	// Over random theme edits, Apply saves what the window showed: the
	// window, the file read back, and a second Apply all agree
	// (2026120116022501).
	// Test ID: dg3kd
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn theme_edits_apply_as_shown() {
		let d = scratch("theme_edits");
		let rows = |dlg: &Dialog| -> Vec<(String, String, String)> {
			let mut ids = theme_members(&dlg.model).to_vec();
			ids.extend([THEME, "width"].map(String::from));
			ids.into_iter()
				.map(|id| {
					let st = dlg.state(&id);
					(id, st.text, st.choice)
				})
				.collect()
		};
		for seed in 0..24 {
			let mut dice = crate::dice::Roll(seed);
			let path = d.0.join(format!("s{seed}.shcl"));
			let mut dlg = Dialog::open(path.clone()).unwrap();
			let mut log = Vec::new();
			for _ in 0..30 {
				let members = theme_members(&dlg.model).to_vec();
				let id = &members[dice.below(members.len())];
				match dice.below(11) {
					0 | 1 => {
						let c = format!("#{:06x}", dice.below(0x100_0000));
						log.push(format!("set {id} {c}"));
						dlg.set_text(id, &c);
					}
					2 | 3 => {
						log.push(format!("reset {id}"));
						dlg.reset(id);
					}
					4 => {
						let options: Vec<String> = dlg.spec.get(THEME).unwrap().options.iter().map(|(k, _)| k.clone()).collect();
						let k = &options[dice.below(options.len())];
						log.push(format!("pick {k}"));
						dlg.set_text(THEME, k);
					}
					5 => {
						let v = dlg.state(id).text;
						log.push(format!("same {id}"));
						dlg.set_text(id, &v);
					}
					6 => {
						let v = !dlg.model.value("border_all", &NoEnv).as_bool();
						log.push(format!("border {v}"));
						dlg.set("border_all", &Value::Bool(v));
					}
					7 => {
						log.push("roll".into());
						dlg.randomize_from(dice.below(1000) as u64);
					}
					8 => {
						log.push("reset theme".into());
						dlg.reset(THEME);
					}
					_ => {
						let shown = rows(&dlg);
						let look = dlg.look();
						dlg.apply().unwrap();
						log.push("apply".into());
						let file = std::fs::read_to_string(&path).unwrap();
						let again = Dialog::open(path.clone()).unwrap();
						let at = || format!("seed {seed}, after {log:?}\n{file}");
						assert_eq!(rows(&dlg), shown, "the window after Apply, {}", at());
						assert_eq!(rows(&again), shown, "the file read back, {}", at());
						assert!(dlg.look() == look && again.look() == look, "the graphs, {}", at());
						assert!(!dlg.dirty() && !again.dirty(), "{}", at());
						// what the next Apply compares against is what the file gives
						assert_eq!(dlg.saved.values, again.saved.values, "the stores, {}", at());
					}
				}
			}
		}
	}

	// After the theme's revert arrow or Delete, the graphs draw what the rows show, which are the colors Apply saves (2026120116022514).
	// Test ID: dg3kf
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn theme_reset_draws_what_rows_show() {
		let d = scratch("theme_reset_look");
		let drawn = |dlg: &Dialog| dlg.look()[Which::Cpu].colors[..4].iter().map(|c| format!("#{:02x}{:02x}{:02x}", c.0, c.1, c.2)).collect::<Vec<_>>();
		let rows = |dlg: &Dialog| ["iowait", "system", "user", "nice"].map(|id| dlg.state(id).text).to_vec();
		let path = d.0.join("revert.shcl");
		let mut dlg = Dialog::open(path.clone()).unwrap();
		assert!(dlg.set_text(THEME, "custom"));
		assert!(dlg.set_text("system", "#c50114"));
		assert!(dlg.set_text(THEME, "fire"));
		dlg.reset(THEME);
		assert_eq!(dlg.state(THEME).choice, "Default");
		assert_eq!(drawn(&dlg), rows(&dlg), "the Name revert arrow");
		let look = dlg.look();
		dlg.apply().unwrap();
		assert_eq!(Dialog::open(path).unwrap().look(), look, "what Apply saved");
		let mut dlg = Dialog::open(d.0.join("delete.shcl")).unwrap();
		assert!(dlg.set_text(THEME, "custom"));
		assert!(dlg.set_text("user", "#123456"));
		dlg.save_theme_as("Mine").unwrap();
		dlg.delete_theme();
		assert_eq!(dlg.state(THEME).choice, "Default");
		assert_eq!(drawn(&dlg), rows(&dlg), "Delete");
	}
}
