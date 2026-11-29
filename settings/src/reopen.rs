// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! Where the window was when it closed. The window is a program of its own,
//! so a small file keeps its tab and scroll for one opened again soon after.

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// How long after a close a new window still goes back to where it was.
pub const KEEP_FOR: Duration = Duration::from_secs(60);

/// The file's header.
const HEADER: &str = "## Where the tukzmon settings window was when it last closed. It goes back there\n## when it's opened again within a minute.\n";

/// Bigger than any file this writes.
const MOST_BYTES: usize = 4096;

/// A window's place as it closed.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Spot {
	/// The path of the tab picked, such as "Themes".
	pub tab: String,
	/// The path of the tab it showed, such as "Themes/Outline" under Themes.
	pub shown: String,
	/// How far its page was scrolled down, in pixels.
	pub scroll: i64,
}

/// `$XDG_STATE_HOME/tukzmon/settings-window.shcl`, else in `~/.local/state/tukzmon`. None with neither set, so nothing is written to whatever folder the panel started in.
pub fn default_file() -> Option<PathBuf> {
	std::env::var_os("XDG_STATE_HOME").filter(|v| !v.is_empty()).map(PathBuf::from).or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state"))).map(|d| d.join("tukzmon").join("settings-window.shcl"))
}

fn secs(t: SystemTime) -> Option<i64> {
	i64::try_from(t.duration_since(UNIX_EPOCH).ok()?.as_secs()).ok()
}

/// The spot `file` keeps, if it was closed at most [`KEEP_FOR`] before
/// `now`. One that's older, from later than `now`, missing, or unreadable is
/// None.
pub fn load(file: &Path, now: SystemTime) -> Option<Spot> {
	let text = shcl::read_file(file.to_str()?, MOST_BYTES).ok()?;
	let doc = shcl::Document::parse(&text);
	let age = secs(now)? - doc.get_int("closed").ok()?;
	let keep = i64::try_from(KEEP_FOR.as_secs()).ok()?;
	if !(0..=keep).contains(&age) {
		return None;
	}
	Some(Spot { tab: doc.get_string("tab").ok()?, shown: doc.get_string("shown").unwrap_or_default(), scroll: doc.get_int("scroll").unwrap_or(0).max(0) })
}

/// Writes `spot` to `file` as closed at `now`, making its folder. A failure
/// costs only the next window its place, so it's dropped.
pub fn save(file: &Path, spot: &Spot, now: SystemTime) {
	let (Some(name), Some(closed)) = (file.to_str(), secs(now)) else {
		return;
	};
	let mut doc = shcl::Document::new();
	let _ = doc.set_string("tab", &spot.tab);
	let _ = doc.set_string("shown", &spot.shown);
	let _ = doc.set_int("scroll", spot.scroll);
	let _ = doc.set_int("closed", closed);
	if let Some(dir) = file.parent() {
		let _ = std::fs::create_dir_all(dir);
	}
	let text = format!("{}\n{HEADER}\n{}", shcl::FORMAT_LINE, doc.to_canonical());
	let _ = shcl::write_file_atomic(name, &text);
}

#[cfg(test)]
mod tests {
	use super::*;

	fn scratch(name: &str) -> PathBuf {
		let dir = std::env::temp_dir().join(format!("test_tukzmon-settings_{}_reopen_{name}", std::process::id()));
		assert!(!dir.exists(), "{} is left from another run", dir.display());
		dir
	}

	// Test ID: dfxv4
	#[test]
	#[cfg_attr(miri, ignore = "the save fsyncs its folder, which Miri can't")]
	fn kept_for_a_minute() {
		let dir = scratch("minute");
		let file = dir.join("state/settings-window.shcl");
		let spot = Spot { tab: "Themes".into(), shown: "Themes/Outline".into(), scroll: 240 };
		let at = UNIX_EPOCH + Duration::from_secs(1_800_000_000);
		assert_eq!(load(&file, at), None);
		save(&file, &spot, at);
		let text = std::fs::read_to_string(&file).unwrap();
		assert!(text.starts_with(shcl::FORMAT_LINE), "{text}");
		for later in [0, 1, 60] {
			let now = at + Duration::from_secs(later);
			assert_eq!(load(&file, now).as_ref(), Some(&spot), "{later}");
		}
		assert_eq!(load(&file, at + Duration::from_secs(61)), None);
		// a clock set back
		assert_eq!(load(&file, at - Duration::from_secs(5)), None);
		for junk in ["", "tab: [", "closed: soon\ntab: General\n", "scroll: 3\n"] {
			std::fs::write(&file, junk).unwrap();
			assert_eq!(load(&file, at), None, "{junk:?}");
		}
		std::fs::write(&file, "tab: General\nclosed: 1800000000\nscroll: -4\n").unwrap();
		assert_eq!(load(&file, at), Some(Spot { tab: "General".into(), shown: String::new(), scroll: 0 }));
		std::fs::remove_dir_all(&dir).unwrap();
	}
}
