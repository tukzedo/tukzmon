// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

fn main() {
	built();
	#[cfg(feature = "qt")]
	qt();
}

// The build number is the commit's time, so a rebuild of a commit gets the same
// number. SOURCE_DATE_EPOCH overrides it, and a changed tree or one outside git
// uses the build time.
fn built() {
	let secs = std::env::var("SOURCE_DATE_EPOCH").ok().and_then(|s| s.parse::<u64>().ok()).or_else(commit_time).unwrap_or_else(|| std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs()));
	let release = std::env::var("TUKZMON_RELEASE").is_ok_and(|v| v == "1");
	println!("cargo:rustc-env=TUKZMON_BUILT_MIN={}", secs.saturating_sub(946_684_800) / 60);
	println!("cargo:rustc-env=TUKZMON_RELEASE={}", u8::from(release));
	println!("cargo:rerun-if-env-changed=SOURCE_DATE_EPOCH");
	println!("cargo:rerun-if-env-changed=TUKZMON_RELEASE");
	for watched in ["src", "../core", "../knobs", "../Cargo.toml", "../Cargo.lock"] {
		println!("cargo:rerun-if-changed={watched}");
	}
	// A commit or a checkout moves these. Cargo reruns the script on every build while a watched path is missing, and packed-refs or a loose branch ref often is, so a missing one is watched through the folder it would appear in.
	for name in ["HEAD", "packed-refs"] {
		if let Some(p) = git(&["rev-parse", "--path-format=absolute", "--git-path", name]) {
			watch_git_path(&p);
		}
	}
	if let Some(r) = git(&["symbolic-ref", "-q", "HEAD"]).and_then(|r| git(&["rev-parse", "--path-format=absolute", "--git-path", &r])) {
		watch_git_path(&r);
	}
}

// The path if it's there, or else the nearest folder above it inside the git dir, which a commit or a gc changes by adding or removing it. Never the git dir itself, since cargo would scan all of objects.
fn watch_git_path(path: &str) {
	let path = std::path::Path::new(path);
	let Some(top) = git(&["rev-parse", "--path-format=absolute", "--git-common-dir"]) else {
		return;
	};
	let top = std::path::Path::new(&top);
	let mut at = Some(path);
	while let Some(p) = at {
		if p == top || !p.starts_with(top) {
			return;
		}
		if p.exists() {
			println!("cargo:rerun-if-changed={}", p.display());
			return;
		}
		at = p.parent();
	}
}

// HEAD's commit time, or None when the program's sources differ from it.
fn commit_time() -> Option<u64> {
	let changed = git(&["--no-optional-locks", "status", "--porcelain", "--", ".", "../core", "../knobs", "../Cargo.toml", "../Cargo.lock"])?;
	if !changed.is_empty() {
		return None;
	}
	git(&["log", "-1", "--format=%ct", "HEAD"])?.parse().ok()
}

fn git(args: &[&str]) -> Option<String> {
	let out = std::process::Command::new("git").args(args).output().ok()?;
	out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

#[cfg(feature = "qt")]
fn qt() {
	let lib = match pkg_config::Config::new().atleast_version("6.2").cargo_metadata(false).probe("Qt6Widgets") {
		Ok(lib) => lib,
		Err(e) => panic!("Qt 6 Widgets wasn't found, so the settings window can't be built: {e}\nOn Debian, install qt6-base-dev, or build with --no-default-features."),
	};
	let mut b = cxx_build::bridge("src/bridge.rs");
	b.file("src/qt.cpp")
		.std("c++20")
		.flag_if_supported("-fPIC")
		.warnings(true)
		// cc drops these when CXXFLAGS is set, as utility/path-maps.bash does
		.extra_warnings(true)
		// cicd sets it, so a warning fails the gate but not someone's own build
		// on a newer compiler
		.warnings_into_errors(std::env::var("TUKZMON_WERROR").is_ok_and(|v| v == "1"));
	// cxx.h's __FILE__ would put the target dir in the binary
	for (var, to) in [("OUT_DIR", "/out"), ("CARGO_MANIFEST_DIR", "/src/settings")] {
		if let Ok(dir) = std::env::var(var) {
			b.flag(format!("-ffile-prefix-map={dir}={to}"));
		}
	}
	for dir in &lib.include_paths {
		b.include(dir);
	}
	for (k, v) in &lib.defines {
		b.define(k, v.as_deref());
	}
	b.compile("tukzmon-settings-qt");
	// after the archive, or the linker has passed Qt before it's needed
	for dir in &lib.link_paths {
		println!("cargo:rustc-link-search=native={}", dir.display());
	}
	for name in &lib.libs {
		println!("cargo:rustc-link-lib={name}");
	}
	println!("cargo:rerun-if-env-changed=TUKZMON_WERROR");
}
