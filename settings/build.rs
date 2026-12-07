// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

use std::path::Path;

#[allow(dead_code, reason = "build.rs uses part of it")]
mod buildnum {
	include!("../toolkit/src/buildnum.rs");
}

fn main() {
	built();
	#[cfg(feature = "qt")]
	qt();
}

// The build number is the commit's time, so a rebuild of a commit gets the same
// number. SOURCE_DATE_EPOCH overrides it, and a changed tree or one outside git
// uses the build time.
fn built() {
	let here = Path::new(".");
	let secs = buildnum::env_u64("SOURCE_DATE_EPOCH").or_else(commit_time).unwrap_or_else(buildnum::clock_unix);
	let release = std::env::var("TUKZMON_RELEASE").is_ok_and(|v| v == "1");
	println!("cargo:rustc-env=TUKZMON_BUILT_MIN={}", buildnum::build_minutes(secs));
	println!("cargo:rustc-env=TUKZMON_RELEASE={}", u8::from(release));
	println!("cargo:rerun-if-env-changed=SOURCE_DATE_EPOCH");
	println!("cargo:rerun-if-env-changed=TUKZMON_RELEASE");
	for watched in ["src", "../core", "../knobs", "../toolkit", "../Cargo.toml", "../Cargo.lock"] {
		println!("cargo:rerun-if-changed={watched}");
	}
	// a commit or a checkout changes the build number
	buildnum::rerun_on_head(here);
}

// HEAD's commit time, or None when the program's sources differ from it.
fn commit_time() -> Option<u64> {
	let here = Path::new(".");
	let clean = buildnum::tree_is_clean(here, &[".", "../core", "../knobs", "../toolkit", "../Cargo.toml", "../Cargo.lock"])?;
	if clean { buildnum::head_commit_unix(here) } else { None }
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
