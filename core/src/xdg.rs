// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! The XDG base folders, as the spec reads them.

use std::ffi::OsString;
use std::path::PathBuf;

/// `$var` when it's an absolute path, else `$HOME/under` when HOME is one. The spec says a relative value is ignored, and a relative HOME would put files under whatever folder the panel started in, so neither counts. None when nothing does.
pub fn base(var: &str, under: &str) -> Option<PathBuf> {
	pick(std::env::var_os(var), std::env::var_os("HOME"), under)
}

fn pick(value: Option<OsString>, home: Option<OsString>, under: &str) -> Option<PathBuf> {
	let absolute = |v: Option<OsString>| v.map(PathBuf::from).filter(|p| p.is_absolute());
	absolute(value).or_else(|| absolute(home).map(|h| h.join(under)))
}

#[cfg(test)]
mod tests {
	use super::*;

	// Test ID: dg3rh
	#[test]
	fn only_absolute_folders_count() {
		let os = |s: &str| Some(OsString::from(s));
		let cases: &[(Option<OsString>, Option<OsString>, Option<&str>)] = &[(os("/x/cfg"), os("/h"), Some("/x/cfg")), (os("/x/cfg"), None, Some("/x/cfg")), (os("/x/cfg"), os(""), Some("/x/cfg")), (None, os("/h"), Some("/h/.config")), (os(""), os("/h"), Some("/h/.config")), (os("rel"), os("/h"), Some("/h/.config")), (os("rel/share"), os("/h"), Some("/h/.config")), (os("./x"), os("/h"), Some("/h/.config")), (os("~/x"), os("/h"), Some("/h/.config")), (None, None, None), (None, os(""), None), (os("rel"), os("relhome"), None), (os(""), os(""), None)];
		for (value, home, want) in cases {
			let got = pick(value.clone(), home.clone(), ".config");
			assert_eq!(got.as_deref(), want.map(std::path::Path::new), "{value:?} {home:?}");
			assert!(got.is_none_or(|p| p.is_absolute()));
		}
	}

	// the real lookups, in a child with its own environment
	// Test ID: dg3rj
	#[test]
	#[cfg_attr(miri, ignore = "starts a process")]
	fn config_and_data_ignore_relative() {
		use crate::{config, keep};
		use std::path::Path;
		use std::process::Command;
		const CHILD: &str = "TUKZMON_TEST_XDG";
		if let Some(case) = std::env::var_os(CHILD) {
			let (config, data) = match case.to_str() {
				Some("relative") => (Path::new("/fake/home/.config/tukzmon"), Path::new("/fake/home/.local/share/tukzmon")),
				Some("absolute") => (Path::new("/x/cfg/tukzmon"), Path::new("/x/share/tukzmon")),
				_ => (Path::new("./tukzmon"), Path::new("./tukzmon")),
			};
			assert_eq!(config::config_dir(), config);
			assert_eq!(keep::data_dir(), data);
			return;
		}
		let exe = std::env::current_exe().unwrap();
		let cases: &[(&str, &[(&str, &str)])] = &[("relative", &[("HOME", "/fake/home"), ("XDG_CONFIG_HOME", "rel"), ("XDG_DATA_HOME", "rel/share")]), ("absolute", &[("HOME", "rel"), ("XDG_CONFIG_HOME", "/x/cfg"), ("XDG_DATA_HOME", "/x/share")]), ("none", &[("HOME", ""), ("XDG_CONFIG_HOME", "rel"), ("XDG_DATA_HOME", "")])];
		for (case, vars) in cases {
			let out = Command::new(&exe).args(["--exact", "xdg::tests::config_and_data_ignore_relative", "--test-threads=1", "--nocapture"]).env(CHILD, case).envs(vars.iter().copied()).output().unwrap();
			assert!(out.status.success(), "{case}: {}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
			assert!(String::from_utf8_lossy(&out.stdout).contains("1 passed"), "{case}");
		}
	}
}
