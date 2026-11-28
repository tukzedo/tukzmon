// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! What the search box finds. A tab, heading or row is found by its label
//! first, then by one of its `aliases:`, then loosely: the letters in order,
//! or a word a typo or 2 off. Rows that aren't shown aren't found.

use knobs::Control;
use tukzmon_core::config;

use crate::dialog::{self, Dialog};

/// A loose match needs this many letters, or 2 would match most rows.
const LOOSE_MIN: usize = 3;

/// How a result was found, best first.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Tier {
	/// By its label, a tab's title, or the text in its line's label column.
	Label,
	/// By an alias.
	Alias,
	/// By letters in order, or with a typo.
	Loose,
}

/// What a result opens.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
	/// A tab, by its index in the spec.
	Tab(usize),
	/// A row or heading, by its index in the spec.
	Row(usize),
}

/// One result.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Hit {
	/// What it opens.
	pub to: Target,
	/// How it was found.
	pub tier: Tier,
	/// Its path from the top tab down to its own label, which ends with the
	/// alias in parentheses when an alias found it.
	pub parts: Vec<String>,
	/// The part the marks are in.
	pub marked: usize,
	/// Byte ranges of `parts[marked]` that matched.
	pub marks: Vec<(usize, usize)>,
}

// Lowercased text, and the byte range of the original each of its bytes is
// from, so a find in one marks the other.
struct Folded {
	text: String,
	from: Vec<(usize, usize)>,
}

fn fold(text: &str) -> Folded {
	let mut f = Folded {
		text: String::with_capacity(text.len()),
		from: Vec::with_capacity(text.len()),
	};
	for (at, c) in text.char_indices() {
		for low in c.to_lowercase() {
			let was = f.text.len();
			f.text.push(low);
			let n = f.text.len() - was;
			f.from
				.extend(std::iter::repeat_n((at, at + c.len_utf8()), n));
		}
	}
	f
}

impl Folded {
	fn back(&self, a: usize, b: usize) -> (usize, usize) {
		(self.from[a].0, self.from[b - 1].1)
	}

	fn word_start(&self, at: usize) -> bool {
		!self.text[..at]
			.chars()
			.next_back()
			.is_some_and(char::is_alphanumeric)
	}
}

// 0 for the whole text, 1 its start, 2 a word's start, 3 inside a word. The
// best place wins, even past an earlier worse one.
fn literal(hay: &Folded, q: &str) -> Option<(u8, (usize, usize))> {
	hay.text
		.match_indices(q)
		.map(|(at, _)| {
			let how = if at == 0 && q.len() == hay.text.len() {
				0
			} else if at == 0 {
				1
			} else if hay.word_start(at) {
				2
			} else {
				3
			};
			(how, at)
		})
		.min_by_key(|&(how, _)| how)
		.map(|(how, at)| (how, hay.back(at, at + q.len())))
}

// The query's letters in order, starting at a word, within about twice its
// length. Fewer runs of letters rank first, then a shorter span.
fn in_order(hay: &Folded, q: &str) -> Option<(usize, Vec<(usize, usize)>)> {
	let want: Vec<char> = q.chars().filter(|c| !c.is_whitespace()).collect();
	if want.len() < LOOSE_MIN {
		return None;
	}
	let chars: Vec<(usize, char)> = hay.text.char_indices().collect();
	let mut best: Option<(usize, Vec<usize>)> = None;
	for start in (0..chars.len()).filter(|&s| chars[s].1 == want[0] && hay.word_start(chars[s].0)) {
		let mut got = vec![start];
		let mut j = start + 1;
		for &c in &want[1..] {
			while j < chars.len() && chars[j].1 != c {
				j += 1;
			}
			if j == chars.len() {
				break;
			}
			got.push(j);
			j += 1;
		}
		let span = got[got.len() - 1] - start + 1;
		if got.len() < want.len() || span > want.len() * 2 + 2 {
			continue;
		}
		let runs = 1 + got.windows(2).filter(|w| w[1] != w[0] + 1).count();
		let rank = runs * 100 + span;
		if best.as_ref().is_none_or(|(was, _)| rank < *was) {
			best = Some((rank, got));
		}
	}
	let (rank, got) = best?;
	let mut marks: Vec<(usize, usize)> = Vec::new();
	for k in got {
		let (at, c) = chars[k];
		let (a, b) = hay.back(at, at + c.len_utf8());
		match marks.last_mut() {
			Some(last) if last.1 == a => last.1 = b,
			_ => marks.push((a, b)),
		}
	}
	Some((rank, marks))
}

// Edits from `a` to `b`, with 2 neighbors swapped counting as 1.
fn typos(a: &[char], b: &[char]) -> usize {
	let w = b.len() + 1;
	let mut t = vec![0usize; (a.len() + 1) * w];
	for i in 0..=a.len() {
		t[i * w] = i;
	}
	for (j, cell) in t.iter_mut().enumerate().take(w) {
		*cell = j;
	}
	for i in 1..=a.len() {
		for j in 1..=b.len() {
			let cost = usize::from(a[i - 1] != b[j - 1]);
			let mut d = (t[(i - 1) * w + j] + 1)
				.min(t[i * w + j - 1] + 1)
				.min(t[(i - 1) * w + j - 1] + cost);
			if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
				d = d.min(t[(i - 2) * w + j - 2] + 1);
			}
			t[i * w + j] = d;
		}
	}
	t[a.len() * w + b.len()]
}

// A word, or the whole text, a typo off a query of 4 to 7 letters, or 2 off
// a longer one. A long query also tries each word cut to its length, for a
// word still being typed.
fn near(hay: &Folded, q: &str) -> Option<(usize, (usize, usize))> {
	let want: Vec<char> = q.chars().collect();
	let allowed = match want.len() {
		0..=3 => return None,
		4..=7 => 1,
		_ => 2,
	};
	let chars: Vec<(usize, char)> = hay.text.char_indices().collect();
	let letters: Vec<char> = chars.iter().map(|&(_, c)| c).collect();
	let mut spans = vec![(0, chars.len())];
	let mut k = 0;
	while k < chars.len() {
		let start = k;
		while k < chars.len() && chars[k].1.is_alphanumeric() {
			k += 1;
		}
		if k > start {
			spans.push((start, k));
		} else {
			k += 1;
		}
	}
	let mut best: Option<(usize, (usize, usize))> = None;
	for (start, end) in spans {
		let cut = if want.len() >= 6 {
			(start + want.len()).min(end)
		} else {
			end
		};
		for end in [end, cut] {
			if end <= start {
				continue;
			}
			let d = typos(&want, &letters[start..end]);
			if d <= allowed && best.is_none_or(|(was, _)| d < was) {
				let b = chars[end - 1].0 + chars[end - 1].1.len_utf8();
				best = Some((d, hay.back(chars[start].0, b)));
			}
		}
	}
	best
}

// A text something is found by, and the part of its path that shows it.
struct Name {
	text: String,
	part: usize,
	alias: bool,
}

// Something a search can list.
struct Findable {
	to: Target,
	parts: Vec<String>,
	names: Vec<Name>,
	// tab, heading or row, which breaks a tie in that order
	kind: u8,
	// tab, section in the graph order, spec order
	place: (usize, usize, usize),
}

fn tab_path(d: &Dialog, tab: usize) -> Vec<String> {
	let tabs = &d.spec().tabs;
	let mut out = Vec::new();
	let mut at = Some(tab);
	while let Some(t) = at {
		out.insert(0, tabs[t].label.clone());
		at = tabs[t].parent;
	}
	out
}

fn aliases_at(id: &str, part: usize) -> impl Iterator<Item = Name> {
	config::aliases(id).iter().map(move |a| Name {
		text: a.clone(),
		part,
		alias: true,
	})
}

#[allow(
	clippy::too_many_lines,
	reason = "one walk over the spec, which reads best in one piece"
)]
fn findables(d: &Dialog) -> Vec<Findable> {
	let spec = d.spec();
	let rows = &spec.settings;
	let sections = d.sections();
	let order = d.section_order();
	let repeats_tab = |i: usize| {
		rows[i].control == Control::Heading && rows[i].label == spec.tabs[rows[i].tab].label
	};
	let mut out = Vec::new();
	for (t, tab) in spec.tabs.iter().enumerate() {
		let parts = tab_path(d, t);
		let last = parts.len() - 1;
		let mut names = vec![Name {
			text: tab.label.clone(),
			part: last,
			alias: false,
		}];
		// a heading that only repeats the tab's title lends it its aliases
		if let Some(i) = (0..rows.len()).find(|&i| rows[i].tab == t && repeats_tab(i)) {
			names.extend(aliases_at(&rows[i].id, last));
		}
		out.push(Findable {
			to: Target::Tab(t),
			parts,
			names,
			kind: 0,
			place: (t, 0, 0),
		});
	}
	for (i, s) in rows.iter().enumerate() {
		if s.control == Control::None
			|| s.label.is_empty()
			|| s.id == dialog::ORDER
			|| repeats_tab(i)
			|| !d.shown(&s.id)
		{
			continue;
		}
		let heading = s.control == Control::Heading;
		let above = || (0..i).rev().take_while(|&j| rows[j].tab == s.tab);
		let mut parts = tab_path(d, s.tab);
		// the section's title, unless this is it
		let title = sections[i].and_then(|_| {
			(0..=i)
				.rev()
				.take_while(|&j| rows[j].tab == s.tab)
				.find(|&j| config::section_graph(&rows[j].id).is_some())
		});
		if let Some(j) = title.filter(|&j| j != i) {
			parts.push(rows[j].label.clone());
		}
		let mut names = Vec::new();
		if !heading {
			if let Some(h) = above().find(|&j| rows[j].control == Control::Heading)
				&& Some(h) != title
				&& !repeats_tab(h)
			{
				parts.push(rows[h].label.clone());
			}
			// the label column of a line of boxes names the line
			let lead = above()
				.find(|&j| !config::same_line(&rows[j + 1].id))
				.map_or(i, |j| j + 1);
			let lead = if config::same_line(&s.id) { lead } else { i };
			if let Some(text) = config::line_label(&rows[lead].id) {
				if lead == i {
					names.push(Name {
						text: text.to_string(),
						part: parts.len(),
						alias: false,
					});
				}
				parts.push(text.to_string());
			}
		}
		names.insert(
			0,
			Name {
				text: s.label.clone(),
				part: parts.len(),
				alias: false,
			},
		);
		names.extend(aliases_at(&s.id, parts.len()));
		parts.push(s.label.clone());
		let section = sections[i].map_or(0, |(g, _)| {
			1 + order.iter().position(|o| o == g).unwrap_or(order.len())
		});
		out.push(Findable {
			to: Target::Row(i),
			parts,
			names,
			kind: if heading { 1 } else { 2 },
			place: (s.tab, section, i),
		});
	}
	out
}

type Rank = (Tier, u8, usize, u8, (usize, usize, usize));

// How a name found something: its tier, then how well inside it, by 2
// numbers that sort best first, and the marks in the name.
type Found<'a> = (Tier, u8, usize, &'a Name, Vec<(usize, usize)>);

// The best way `f` is found by `q`, if any.
fn best_find<'a>(f: &'a Findable, q: &str) -> Option<Found<'a>> {
	let folded: Vec<(&Name, Folded)> = f.names.iter().map(|n| (n, fold(&n.text))).collect();
	let of = |alias: bool| folded.iter().filter(move |(n, _)| n.alias == alias);
	for alias in [false, true] {
		if let Some((how, n, mark)) = of(alias)
			.filter_map(|(n, t)| literal(t, q).map(|(how, mark)| (how, *n, mark)))
			.min_by_key(|&(how, ..)| how)
		{
			return Some((
				if alias { Tier::Alias } else { Tier::Label },
				how,
				0,
				n,
				vec![mark],
			));
		}
	}
	for alias in [false, true] {
		if let Some((rank, n, marks)) = of(alias)
			.filter_map(|(n, t)| in_order(t, q).map(|(rank, m)| (rank, *n, m)))
			.min_by_key(|&(rank, ..)| rank)
		{
			return Some((Tier::Loose, u8::from(alias), rank, n, marks));
		}
	}
	for alias in [false, true] {
		if let Some((d, n, mark)) = of(alias)
			.filter_map(|(n, t)| near(t, q).map(|(d, mark)| (d, *n, mark)))
			.min_by_key(|&(d, ..)| d)
		{
			return Some((Tier::Loose, 2 + u8::from(alias), d, n, vec![mark]));
		}
	}
	None
}

/// Everything `query` finds, best first: label finds, then alias finds,
/// then loose ones. Within a tier a whole match comes first, then a start,
/// a word's start, and a match inside a word, then tabs before headings
/// before rows, then the window's order.
pub fn find(d: &Dialog, query: &str) -> Vec<Hit> {
	let q = fold(&query.split_whitespace().collect::<Vec<_>>().join(" ")).text;
	if q.is_empty() {
		return Vec::new();
	}
	let mut found: Vec<(Rank, Hit)> = Vec::new();
	for f in findables(d) {
		let Some((tier, how, extra, name, mut marks)) = best_find(&f, &q) else {
			continue;
		};
		let mut parts = f.parts.clone();
		if name.alias {
			let subject = &mut parts[name.part];
			subject.push_str(" (");
			let from = subject.len();
			subject.push_str(&name.text);
			subject.push(')');
			for m in &mut marks {
				*m = (m.0 + from, m.1 + from);
			}
		}
		found.push((
			(tier, how, extra, f.kind, f.place),
			Hit {
				to: f.to,
				tier,
				parts,
				marked: name.part,
				marks,
			},
		));
	}
	found.sort_by_key(|a| a.0);
	found.into_iter().map(|(_, hit)| hit).collect()
}

#[cfg(test)]
mod tests {
	use super::*;

	fn open(name: &str) -> Dialog {
		let path = std::env::temp_dir().join(format!(
			"test_tukzmon-settings_{}_search_{name}_never_written.shcl",
			std::process::id()
		));
		Dialog::open(path).unwrap()
	}

	fn id_of(d: &Dialog, hit: &Hit) -> String {
		match hit.to {
			Target::Tab(t) => format!("tab {}", d.spec().tabs[t].label),
			Target::Row(i) => d.spec().settings[i].id.clone(),
		}
	}

	fn ids(d: &Dialog, query: &str) -> Vec<String> {
		find(d, query).iter().map(|h| id_of(d, h)).collect()
	}

	fn marked(hit: &Hit) -> Vec<&str> {
		hit.marks
			.iter()
			.map(|&(a, b)| &hit.parts[hit.marked][a..b])
			.collect()
	}

	// Test ID: dfxsr
	#[test]
	fn label_beats_alias_beats_loose() {
		let d = open("tiers");
		let hits = find(&d, "ram");
		let tiers: Vec<Tier> = hits.iter().map(|h| h.tier).collect();
		let mut sorted = tiers.clone();
		sorted.sort();
		assert_eq!(tiers, sorted);
		// Programs has "ram" inside a word, and Memory has it as an alias
		assert_eq!(id_of(&d, &hits[0]), "mem_user");
		assert_eq!(hits[0].tier, Tier::Label);
		let mem = hits.iter().find(|h| id_of(&d, h) == "show_memory").unwrap();
		assert_eq!(mem.tier, Tier::Alias);
		assert_eq!(mem.parts, ["Graphs", "Memory (ram)"]);
		assert_eq!(marked(mem), ["ram"]);
		let loose = find(&d, "smth scrl");
		assert_eq!(loose.first().map(|h| h.tier), Some(Tier::Loose));
		assert_eq!(id_of(&d, &loose[0]), "animate");
		assert_eq!(marked(&loose[0]), ["Sm", "th", "scr", "l"]);
		// a typo, with the heading before the row
		let typo: Vec<(Tier, String)> = find(&d, "temperatrue")
			.iter()
			.map(|h| (h.tier, id_of(&d, h)))
			.collect();
		assert_eq!(typo[0], (Tier::Loose, "tempsection".into()));
		assert!(
			typo.contains(&(Tier::Loose, "show_temp".into())),
			"{typo:?}"
		);
	}

	// Test ID: dfxss
	#[test]
	fn whole_then_start_then_word_then_inside() {
		let d = open("order");
		// "Border" whole, "Border px" by its start, "One border for every
		// graph" by a word, and nothing has it inside a word
		let got = ids(&d, "border");
		let at = |id: &str| got.iter().position(|g| g == id).unwrap();
		assert!(at("cpu_border_color") < at("border"), "{got:?}");
		assert!(at("border") < at("border_all"), "{got:?}");
		// Hover line by a word's start, then the Outline tab inside a word,
		// though a tab goes first on an equal find
		let got = ids(&d, "line");
		let word = got.iter().position(|g| g == "hover_color").unwrap();
		let inside = got.iter().position(|g| g == "tab Outline").unwrap();
		assert!(word < inside, "{got:?}");
		// tabs before headings before rows, for an equal find
		let got = ids(&d, "graphs");
		assert_eq!(got[0], "tab Graphs");
		let colors = ids(&d, "colors");
		assert_eq!(colors[0], "tab Colors");
		assert!(colors[1].ends_with("_mode"), "{colors:?}");
	}

	// Test ID: dfxst
	#[test]
	fn paths_skip_repeated_headings() {
		let d = open("paths");
		let parts = |query: &str, id: &str| {
			find(&d, query)
				.into_iter()
				.find(|h| id_of(&d, h) == id)
				.map(|h| h.parts)
				.unwrap()
		};
		assert_eq!(
			parts("io wait", "iowait"),
			["Themes", "Colors", "CPU", "From the bottom up", "I/O wait"]
		);
		assert_eq!(parts("cpu width", "cpu_width"), ["Graphs", "CPU width %"]);
		assert_eq!(
			parts("scale default", "vertical_axis"),
			["General", "Vertical axis", "Scale default"]
		);
		assert_eq!(
			parts("hours", "max_hours"),
			["General", "Timespan", "Max age in", "Hours"]
		);
		assert_eq!(parts("colors", "tab Colors"), ["Themes", "Colors"]);
		assert_eq!(
			parts("memory", "memsection"),
			["Themes", "Colors", "Memory"]
		);
		// the line label finds its line's first box, and is what's marked
		let lead = find(&d, "max age").into_iter().next().unwrap();
		assert_eq!(id_of(&d, &lead), "max_days");
		assert_eq!(marked(&lead), ["Max age"]);
		assert_eq!(lead.marked, 2);
		// the Graphs heading only repeats its tab, and lends it its aliases
		assert!(!ids(&d, "graphs").contains(&"graphshead".to_string()));
		assert_eq!(ids(&d, "monitors"), ["tab Graphs"]);
		assert!(!ids(&d, "order").contains(&dialog::ORDER.to_string()));
	}

	// Test ID: dfxsv
	#[test]
	fn hidden_rows_not_found() {
		let mut d = open("hidden");
		// CPU's Colors starts on Detailed, which shows I/O wait and hides Low
		assert!(ids(&d, "io wait").contains(&"iowait".to_string()));
		assert!(!ids(&d, "low").contains(&"cpu_low".to_string()));
		assert!(d.set_text("cpu_mode", "gradient"));
		assert!(!ids(&d, "io wait").contains(&"iowait".to_string()));
		assert!(ids(&d, "low").contains(&"cpu_low".to_string()));
		assert!(!ids(&d, "bottom up").contains(&"cpuhead".to_string()));
		assert!(d.set_text("cpu_mode", "detailed"));
		assert!(ids(&d, "bottom up").contains(&"cpuhead".to_string()));
		for h in find(&d, "a") {
			if let Target::Row(i) = h.to {
				assert!(d.shown(&d.spec().settings[i].id), "{h:?}");
			}
		}
	}

	// Test ID: dfxsw
	#[test]
	fn short_queries_not_loose() {
		let d = open("short");
		// "sm" is in no label as a run, and 2 letters never match loosely
		for q in ["sm", "zq", "  "] {
			assert!(find(&d, q).iter().all(|h| h.tier != Tier::Loose), "{q}");
		}
		assert!(find(&d, "").is_empty());
		assert!(find(&d, "zzqqxx").is_empty());
		assert!(find(&d, "smt").iter().any(|h| h.tier == Tier::Loose));
		// case and spacing don't matter
		assert_eq!(ids(&d, "  BORDER   px "), ids(&d, "border px"));
	}
}
