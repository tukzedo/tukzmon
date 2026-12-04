// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

//! Samples kept in tiers of coarser and coarser buckets. See design.md,
//! History.
//!
//! A sample is a share of the time between 2 reads, so it's added over that
//! whole interval, and each bucket keeps how many seconds of data it has and
//! where in the bucket they are.

use std::collections::VecDeque;

/// Bucket length and how long the buckets are kept, in seconds, finest
/// first. Each fine tier keeps enough for a linear graph at the widest width
/// setting, at any sample rate the next tier is too coarse for.
pub const TIERS: [(f64, f64); 6] = [(0.05, 256.0), (0.25, 2048.0), (2.0, 3.0 * 3600.0), (30.0, 3.0 * 86400.0), (300.0, 90.0 * 86400.0), (3600.0, f64::INFINITY)];

/// One span of time at a tier's resolution.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bucket<const N: usize> {
	/// Each value times the seconds it lasted.
	pub sum: [f32; N],
	/// The least of each value.
	pub min: [f32; N],
	/// The most of each value.
	pub max: [f32; N],
	/// Seconds of data in the bucket. 0 is a gap.
	pub secs: f32,
	/// Where the data starts and ends, in seconds from the bucket's start.
	pub lo: f64,
	/// See `lo`.
	pub hi: f64,
}

impl<const N: usize> Default for Bucket<N> {
	fn default() -> Self {
		Bucket { sum: [0.0; N], min: [f32::INFINITY; N], max: [f32::NEG_INFINITY; N], secs: 0.0, lo: f64::INFINITY, hi: 0.0 }
	}
}

impl<const N: usize> Bucket<N> {
	fn add(&mut self, lo: f64, hi: f64, v: &[f32; N]) {
		let w = (hi - lo) as f32;
		for (i, &x) in v.iter().enumerate() {
			self.sum[i] += x * w;
			self.min[i] = self.min[i].min(x);
			self.max[i] = self.max[i].max(x);
		}
		self.secs += w;
		self.lo = self.lo.min(lo);
		self.hi = self.hi.max(hi);
	}
	// as add makes them, or an untouched gap
	fn sane(&self) -> bool {
		if *self == Bucket::default() {
			return true;
		}
		let finite = |xs: &[f32]| xs.iter().all(|x| x.is_finite());
		self.secs > 0.0 && finite(&self.sum) && finite(&self.min) && finite(&self.max) && self.secs.is_finite() && self.lo.is_finite() && self.hi.is_finite() && self.lo <= self.hi
	}
	/// The time-weighted mean of value `i`, or 0 for a gap.
	pub fn mean(&self, i: usize) -> f32 {
		if self.secs > 0.0 { self.sum[i] / self.secs } else { 0.0 }
	}
}

/// The number of buckets in a block at each level of [`Tier::blocks`], as a
/// power of 2, so finding a bucket's block is a shift. Each level's blocks
/// are made of whole blocks of the level below.
const BLOCK_BITS: [u32; 2] = [3, 6];
/// The number of buckets in a block at each level.
const BLOCKS: [i64; 2] = [1 << BLOCK_BITS[0], 1 << BLOCK_BITS[1]];

/// What [`History::span`] adds up over buckets it covers whole.
#[derive(Clone, Copy, Debug)]
struct Total<const N: usize> {
	weight: f64,
	sums: [f64; N],
	max: [f32; N],
	min: [f32; N],
}

impl<const N: usize> Total<N> {
	fn zero() -> Total<N> {
		Total { weight: 0.0, sums: [0.0; N], max: [f32::NEG_INFINITY; N], min: [f32::INFINITY; N] }
	}

	fn join(&mut self, other: &Total<N>) {
		self.weight += other.weight;
		for s in 0..N {
			self.sums[s] += other.sums[s];
			self.max[s] = self.max[s].max(other.max[s]);
			self.min[s] = self.min[s].min(other.min[s]);
		}
	}
}

/// The totals of one size of block.
#[derive(Clone, Debug, Default)]
struct Level<const N: usize> {
	totals: VecDeque<Total<N>>,
	/// Block number of `totals[0]`, counted from time 0.
	first: i64,
}

#[derive(Clone, Debug)]
struct Tier<const N: usize> {
	len: f64,
	keep: f64,
	/// Bucket number of `buckets[0]`, counted from time 0.
	first: i64,
	buckets: VecDeque<Bucket<N>>,
	/// A total per block at each size in [`BLOCKS`], so a wide span reads
	/// the biggest blocks it covers whole, then smaller ones, and only the
	/// buckets at its ends one at a time. Only a block whose buckets are all
	/// still kept is read.
	blocks: [Level<N>; BLOCKS.len()],
}

impl<const N: usize> Tier<N> {
	fn new(len: f64, keep: f64) -> Tier<N> {
		Tier { len, keep, first: 0, buckets: VecDeque::new(), blocks: Default::default() }
	}

	/// Adds buckets `a0` to `a1` one by one, each over its whole data. Bucket
	/// numbers are counted from time 0. Without `SUMS`, only the weight and
	/// max are added.
	fn add_buckets<const SUMS: bool>(&self, a0: i64, a1: i64, out: &mut Total<N>) {
		let range = (a0 - self.first) as usize..(a1 - self.first) as usize;
		for (a, bucket) in (a0..).zip(self.buckets.range(range)) {
			if bucket.secs <= 0.0 {
				continue;
			}
			let start = a as f64 * self.len;
			let (lo, hi) = (start + bucket.lo, start + bucket.hi);
			if hi <= lo {
				continue;
			}
			// the bucket's mean, weighted by its data, as a span weighs it
			let secs = f64::from(bucket.secs);
			let w = secs.min(hi - lo);
			out.weight += w;
			if !SUMS {
				for s in 0..N {
					out.max[s] = out.max[s].max(bucket.max[s]);
				}
				continue;
			}
			let k = w / secs;
			for s in 0..N {
				out.sums[s] += k * f64::from(bucket.sum[s]);
				out.max[s] = out.max[s].max(bucket.max[s]);
				out.min[s] = out.min[s].min(bucket.min[s]);
			}
		}
	}

	/// Adds buckets `a0` to `a1`, reading whole blocks from the lowest
	/// `levels` of [`Self::blocks`], biggest first. `SUMS` as in
	/// [`Self::add_buckets`].
	fn gather<const SUMS: bool>(&self, levels: usize, a0: i64, a1: i64, out: &mut Total<N>) {
		let Some(level) = levels.checked_sub(1) else {
			self.add_buckets::<SUMS>(a0, a1, out);
			return;
		};
		let (bits, blocks) = (BLOCK_BITS[level], &self.blocks[level]);
		let size = 1 << bits;
		let (b0, b1) = ((a0 + size - 1) >> bits, a1 >> bits);
		if b1 <= b0 {
			self.gather::<SUMS>(level, a0, a1, out);
			return;
		}
		self.gather::<SUMS>(level, a0, b0 * size, out);
		let at = |b: i64| (b - blocks.first) as usize;
		for t in blocks.totals.range(at(b0)..at(b1)) {
			if SUMS {
				out.join(t);
			} else {
				out.weight += t.weight;
				for s in 0..N {
					out.max[s] = out.max[s].max(t.max[s]);
				}
			}
		}
		self.gather::<SUMS>(level, b1 * size, a1, out);
	}

	/// The total of buckets `i0` to `i1`, as [`Self::add_buckets`] adds them.
	fn total_over(&self, i0: usize, i1: usize) -> Total<N> {
		let mut out = Total::zero();
		self.gather::<true>(BLOCKS.len(), self.first + i0 as i64, self.first + i1 as i64, &mut out);
		out
	}

	/// The max of buckets `i0` to `i1`, or None when none has data, as
	/// [`Self::total_over`] gives it.
	fn max_over(&self, i0: usize, i1: usize) -> Option<[f32; N]> {
		let mut out = Total::zero();
		self.gather::<false>(BLOCKS.len(), self.first + i0 as i64, self.first + i1 as i64, &mut out);
		(out.weight > 0.0).then_some(out.max)
	}

	/// Rebuilds the blocks from the ones that contain bucket `from` onward.
	fn reindex(&mut self, from: usize) {
		if self.buckets.is_empty() {
			for level in &mut self.blocks {
				level.totals.clear();
			}
			return;
		}
		let end = self.first + self.buckets.len() as i64;
		for (level, &bits) in BLOCK_BITS.iter().enumerate() {
			let size = 1 << bits;
			let mut b0 = (self.first + from as i64) >> bits;
			let blocks = &mut self.blocks[level];
			if from == 0 || blocks.totals.is_empty() {
				blocks.totals.clear();
				blocks.first = b0;
			}
			// buckets pushed for a gap come before the ones a sample touched
			b0 = b0.min(blocks.first + blocks.totals.len() as i64);
			blocks.totals.truncate((b0 - blocks.first) as usize);
			for b in b0..=(end - 1) >> bits {
				let mut t = Total::zero();
				// from the level below, done first
				let (a0, a1) = ((b * size).max(self.first), ((b + 1) * size).min(end));
				self.gather::<true>(level, a0, a1, &mut t);
				self.blocks[level].totals.push_back(t);
			}
		}
	}

	fn pop_front(&mut self) {
		self.buckets.pop_front();
		self.first += 1;
		for (level, &size) in self.blocks.iter_mut().zip(&BLOCKS) {
			while !level.totals.is_empty() && (level.first + 1) * size <= self.first {
				level.totals.pop_front();
				level.first += 1;
			}
		}
	}

	// a deque keeps its room when emptied, so a shorter max age would
	// leave it all held
	fn fit(&mut self) {
		let fit = |cap: usize, len: usize| cap > 64 && cap > 4 * len;
		if fit(self.buckets.capacity(), self.buckets.len()) {
			self.buckets.shrink_to(2 * self.buckets.len());
		}
		for level in &mut self.blocks {
			if fit(level.totals.capacity(), level.totals.len()) {
				level.totals.shrink_to(2 * level.totals.len());
			}
		}
	}

	fn cap(&self) -> i64 {
		if self.keep.is_finite() { ceil_i(self.keep / self.len) + 1 } else { i64::MAX }
	}

	/// As [`History::add_within`]. `within` caps only a tier kept forever.
	fn add(&mut self, t0: f64, t1: f64, v: &[f32; N], within: f64) {
		let at0 = floor_i(t0 / self.len);
		let at1 = (ceil_i(t1 / self.len) - 1).max(at0);
		// without it a clock set years ahead makes a bucket for every hour skipped
		let cap = if self.keep.is_finite() || !within.is_finite() { self.cap() } else { ceil_i(within.max(0.0) / self.len).saturating_add(1) };
		// only the newest `cap` buckets stay, so don't make older ones
		let keep_from = at1.saturating_sub(cap - 1);
		if self.buckets.is_empty() || self.first + self.buckets.len() as i64 <= keep_from {
			// nothing kept would survive the gap
			self.buckets.clear();
			self.first = at0.max(keep_from);
		}
		while self.first + (self.buckets.len() as i64) <= at1 {
			self.buckets.push_back(Bucket::default());
		}
		for at in at0.max(self.first)..=at1 {
			let start = at as f64 * self.len;
			let lo = t0.max(start) - start;
			let hi = t1.min(start + self.len) - start;
			if hi > lo {
				self.buckets[(at - self.first) as usize].add(lo, hi, v);
			}
		}
		self.reindex((at0.max(self.first) - self.first) as usize);
		while self.buckets.len() as i64 > cap {
			self.pop_front();
		}
	}

	fn start(&self) -> f64 {
		self.first as f64 * self.len
	}

	// each bucket's max, weighted by how much of it is from `a` to `b`, so it
	// agrees with the max of the buckets wholly in, or None for no data
	fn tops_over(&self, a: f64, b: f64) -> Option<[f32; N]> {
		let i0 = (floor_i(a / self.len) - self.first).max(0);
		let i1 = (ceil_i(b / self.len) - self.first).min(self.buckets.len() as i64);
		let mut sums = [0.0f64; N];
		let mut weight = 0.0f64;
		for i in i0..i1 {
			let bucket = &self.buckets[i as usize];
			if bucket.secs <= 0.0 {
				continue;
			}
			let start = (self.first + i) as f64 * self.len;
			let (lo, hi) = (start + bucket.lo, start + bucket.hi);
			let overlap = b.min(hi) - a.max(lo);
			if overlap <= 0.0 {
				continue;
			}
			let w = overlap * (f64::from(bucket.secs) / (hi - lo)).min(1.0);
			weight += w;
			for (sum, top) in sums.iter_mut().zip(bucket.max) {
				*sum += w * f64::from(top);
			}
		}
		(weight > 0.0).then(|| sums.map(|x| (x / weight) as f32))
	}

	// the most `tops_over` gives for `run` secs starting at each bucket edge
	// from `x0` to `x1`
	fn densest(&self, x0: f64, x1: f64, run: f64) -> Option<[f32; N]> {
		let mut best: Option<[f32; N]> = None;
		let count = self.buckets.len() as i64;
		let bucket = |j: i64| (0..count).contains(&j).then(|| &self.buckets[j as usize]);
		let whole = floor_i(run / self.len);
		let frac = run - whole as f64 * self.len;
		let k0 = (ceil_i(x0 / self.len) - self.first).max(0);
		let k1 = (floor_i(x1 / self.len) - self.first).min(count);
		// a window's whole buckets, kept as it slides a bucket at a time
		let mut win = (0.0f64, [0.0f64; N]);
		// a gap's max is -inf, and 0 secs times that is NaN
		let take = |win: &mut (f64, [f64; N]), j: i64, sign: f64| {
			if let Some(bk) = bucket(j).filter(|bk| bk.secs > 0.0) {
				let secs = f64::from(bk.secs);
				win.0 += sign * secs;
				for (sum, top) in win.1.iter_mut().zip(bk.max) {
					*sum += sign * secs * f64::from(top);
				}
			}
		};
		for j in k0..k0 + whole {
			take(&mut win, j, 1.0);
		}
		for k in k0..=k1 {
			if k > k0 {
				take(&mut win, k - 1, -1.0);
				take(&mut win, k - 1 + whole, 1.0);
			}
			let (mut weight, mut total) = win;
			if let Some(bk) = bucket(k + whole).filter(|bk| frac > 0.0 && bk.secs > 0.0) {
				let start = (self.first + k + whole) as f64 * self.len;
				let (lo, hi) = (start + bk.lo, start + bk.hi);
				let overlap = (start + frac).min(hi) - lo;
				if overlap > 0.0 {
					let w = overlap * (f64::from(bk.secs) / (hi - lo)).min(1.0);
					weight += w;
					for (sum, top) in total.iter_mut().zip(bk.max) {
						*sum += w * f64::from(top);
					}
				}
			}
			if weight > 0.0 {
				let v = total.map(|x| (x / weight) as f32);
				// as `most` takes them, without its iterator
				match &mut best {
					Some(b) => {
						for (b, v) in b.iter_mut().zip(v) {
							*b = b.max(v);
						}
					}
					None => best = Some(v),
				}
			}
		}
		best
	}

	// bucket `i`'s older and newer sample, and the share of its data from the
	// older one. A bucket no longer than half a sample has at most 2 samples,
	// which are its min and max, and the bucket beside it shows which side
	// each is on. None when it has one value, or there's nothing beside it.
	fn samples_in(&self, i: usize) -> Option<([f32; N], [f32; N], f64)> {
		let bucket = self.buckets.get(i)?;
		let spread = |s: usize| bucket.max[s] - bucket.min[s];
		let widest = (0..N).max_by(|&x, &y| spread(x).total_cmp(&spread(y)))?;
		if spread(widest) <= 0.0 {
			return None;
		}
		let beside = |j: Option<usize>| j.and_then(|j| self.buckets.get(j)).filter(|bk| bk.secs > 0.0).map(|bk| std::array::from_fn::<f32, N, _>(|s| bk.mean(s)));
		let nearer_min = |to: [f32; N], s: usize| (bucket.min[s] - to[s]).abs() <= (bucket.max[s] - to[s]).abs();
		let older_is_min: [bool; N] = match (beside(i.checked_sub(1)), beside(Some(i + 1))) {
			(Some(older), _) => std::array::from_fn(|s| nearer_min(older, s)),
			(None, Some(newer)) => std::array::from_fn(|s| !nearer_min(newer, s)),
			(None, None) => return None,
		};
		let pick = |min: bool, s: usize| if min { bucket.min[s] } else { bucket.max[s] };
		let older: [f32; N] = std::array::from_fn(|s| pick(older_is_min[s], s));
		let newer: [f32; N] = std::array::from_fn(|s| pick(!older_is_min[s], s));
		let s = widest;
		let share = (f64::from(newer[s] - bucket.mean(s)) / f64::from(newer[s] - older[s])).clamp(0.0, 1.0);
		Some((older, newer, share))
	}

	// the most any `run` secs from `a` to `b` averages, from windows near the
	// ends, where a sample can be cut, and from the buckets' max in between,
	// which is also returned alone. A bucket wholly past `clear` from either
	// end can't contain a sample that end cut, even one a late tick made
	// longer.
	fn spike_over(&self, a: f64, b: f64, run: f64) -> (Option<[f32; N]>, Option<[f32; N]>) {
		let clear = 1.5 * run;
		let anchored = [self.tops_over(a, a + run), self.tops_over(b - run, b)];
		if b - a <= 2.0 * clear + run {
			let spike = most(anchored.into_iter().chain([self.densest(a, b - run, run)]));
			return (spike, None);
		}
		// far enough in that a sample starting later has a bucket past `clear`
		let near = clear - run + self.len;
		let j0 = (ceil_i((a + clear) / self.len) - self.first).max(0);
		let j1 = (floor_i((b - clear) / self.len) - self.first).min(self.buckets.len() as i64);
		let inner = (j1 > j0).then(|| self.max_over(j0 as usize, j1 as usize)).flatten();
		let spike = most(anchored.into_iter().chain([self.densest(a, a + near, run), self.densest(b - run - near, b - run, run), inner]));
		(spike, inner)
	}

	// for a column up to 4 samples wide, the most any `run` secs within half
	// a column of each point averages, averaged over the column, so a narrow
	// gap keeps its ink as it slides (design.md Drawing). Also returns the
	// highest of those. None for no data, or too many buckets.
	fn spread_over(&self, a: f64, b: f64, run: f64) -> Option<([f32; N], [f32; N])> {
		const CAP: usize = 128;
		let len = self.len;
		// window starts in reach of a point, in buckets from its first one
		let reach = (b - a - run) / len + 1.0;
		if !(1.0..=(CAP - 2) as f64).contains(&reach) {
			return None;
		}
		let x0 = (a - f64::midpoint(b - a, len)) / len - self.first as f64;
		let x_end = x0 + (b - a) / len;
		let mut ring = [[(0u32, 0.0f32); CAP]; N];
		let (mut head, mut size) = ([0usize; N], [0usize; N]);
		// the first window in reach of x0
		let mut next = floor_i(x0) + 1;
		let base = next;
		// as `densest` slides its window, the whole buckets of the one
		// starting at bucket `next`
		let count = self.buckets.len() as i64;
		let bucket = |j: i64| (0..count).contains(&j).then(|| &self.buckets[j as usize]);
		let whole = floor_i(run / len);
		let frac = run - whole as f64 * len;
		// a gap's max is -inf, and 0 secs times that is NaN
		let take = |win: &mut (f64, [f64; N]), j: i64, sign: f64| {
			if let Some(bk) = bucket(j).filter(|bk| bk.secs > 0.0) {
				let secs = f64::from(bk.secs);
				win.0 += sign * secs;
				for (sum, top) in win.1.iter_mut().zip(bk.max) {
					*sum += sign * secs * f64::from(top);
				}
			}
		};
		let window = |win: &(f64, [f64; N]), k: i64| {
			let (mut weight, mut total) = *win;
			if let Some(bk) = bucket(k + whole).filter(|bk| frac > 0.0 && bk.secs > 0.0) {
				let start = (self.first + k + whole) as f64 * len;
				let (lo, hi) = (start + bk.lo, start + bk.hi);
				let overlap = (start + frac).min(hi) - lo;
				if overlap > 0.0 {
					let w = overlap * (f64::from(bk.secs) / (hi - lo)).min(1.0);
					weight += w;
					for (sum, top) in total.iter_mut().zip(bk.max) {
						*sum += w * f64::from(top);
					}
				}
			}
			(weight > 0.0).then(|| total.map(|x| (x / weight) as f32))
		};
		let mut win = (0.0f64, [0.0f64; N]);
		for j in next..next + whole {
			take(&mut win, j, 1.0);
		}
		let (mut sums, mut weight) = ([0.0f64; N], 0.0f64);
		let mut peak = [f32::NEG_INFINITY; N];
		// in each whole unit of x from m, windows m + 1 to m + whole_reach
		// are in reach, then one more for the last `extra` of it, when x +
		// reach passes a whole number
		let whole_reach = floor_i(reach);
		let extra = reach - whole_reach as f64;
		let m0 = floor_f(x0);
		for u in 0..ceil_i(x_end - m0).max(0) {
			let m = m0 + u as f64;
			let (from, to) = (x0.max(m), x_end.min(m + 1.0));
			let cut = m + 1.0 - extra;
			let lo = m as i64 + 1;
			for s in 0..N {
				while size[s] > 0 && i64::from(ring[s][head[s]].0) + base < lo {
					head[s] = (head[s] + 1) % CAP;
					size[s] -= 1;
				}
			}
			let parts = [(cut.min(to) - from, lo + whole_reach - 1), (to - cut.max(from), lo + whole_reach)];
			for (w, hi) in parts {
				if w <= 0.0 {
					continue;
				}
				while next <= hi {
					let v = window(&win, next);
					take(&mut win, next, -1.0);
					take(&mut win, next + whole, 1.0);
					if let Some(v) = v {
						for s in 0..N {
							while size[s] > 0 && ring[s][(head[s] + size[s] - 1) % CAP].1 <= v[s] {
								size[s] -= 1;
							}
							ring[s][(head[s] + size[s]) % CAP] = ((next - base) as u32, v[s]);
							size[s] += 1;
						}
					}
					next += 1;
				}
				// every series has data in the same windows
				if size.iter().any(|&n| n > 0) {
					weight += w;
					for s in 0..N {
						let top = ring[s][head[s]].1;
						sums[s] += w * f64::from(top);
						peak[s] = peak[s].max(top);
					}
				}
			}
		}
		(weight > 0.0).then(|| (sums.map(|v| (v / weight) as f32), peak))
	}
}

// `v.floor() as i64`, and so on below, without the libm call that floor
// and ceil are on a baseline x86-64 build, which has no instruction for them
fn floor_i(v: f64) -> i64 {
	let t = v as i64;
	t.saturating_sub(i64::from(t as f64 > v))
}

fn ceil_i(v: f64) -> i64 {
	let t = v as i64;
	t.saturating_add(i64::from((t as f64) < v))
}

// any f64 this big is already whole
const WHOLE_FROM: f64 = 4_503_599_627_370_496.0;

fn floor_f(v: f64) -> f64 {
	if v.abs() < WHOLE_FROM { floor_i(v) as f64 } else { v }
}

// each value's most over every one given, or None for none
fn most<const N: usize>(all: impl Iterator<Item = Option<[f32; N]>>) -> Option<[f32; N]> {
	all.flatten().reduce(|x, y| std::array::from_fn(|s| x[s].max(y[s])))
}

/// What a span of time averaged out to.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Span<const N: usize> {
	/// Time-weighted mean of each value.
	pub mean: [f32; N],
	/// The most of each value.
	pub max: [f32; N],
	/// As `max`, but a bucket only partly in the span lifts it above the mean
	/// by that part, so a spike grows into a column as it slides in rather
	/// than filling it at once. See design.md Drawing.
	pub spike: [f32; N],
	/// The top that `spike` is drawn toward, so at least `max`. For a column
	/// up to 4 samples wide it also takes in a spike up to half a column past
	/// either end.
	pub peak: [f32; N],
	/// The least of each value.
	pub min: [f32; N],
	/// The means of the oldest and newest buckets in the span, so a span no
	/// longer than a sample has the 2 samples it can contain.
	pub ends: [[f32; N]; 2],
	/// As `max`, but only from buckets far enough in from both ends that a
	/// sample cut by an end can't overlap them. None when there aren't any.
	pub uncut: Option<[f32; N]>,
	/// Share of the span that had data, 0 to 1.
	pub covered: f32,
}

/// One graph's samples, at a finer resolution for recent ones.
#[derive(Clone, Debug)]
pub struct History<const N: usize> {
	tiers: Vec<Tier<N>>,
	first: Option<f64>,
	last: Option<f64>,
}

impl<const N: usize> Default for History<N> {
	fn default() -> Self {
		History { tiers: TIERS.iter().map(|&(len, keep)| Tier::new(len, keep)).collect(), first: None, last: None }
	}
}

impl<const N: usize> History<N> {
	/// Adds values that held from `t0` to `t1`. Every tier gets them, so no
	/// tier waits on a roll-up. Time already covered is skipped.
	pub fn add(&mut self, t0: f64, t1: f64, v: &[f32; N]) {
		self.add_within(t0, t1, v, f64::INFINITY);
	}

	/// As [`Self::add`], but the tier kept forever makes no bucket that ends
	/// more than `within` seconds before `t1`, since a trim to that age would
	/// drop it. The finite tiers keep what they always do.
	pub fn add_within(&mut self, t0: f64, t1: f64, v: &[f32; N], within: f64) {
		let t0 = self.last.map_or(t0, |l| t0.max(l));
		if t1 <= t0 || !t0.is_finite() || !t1.is_finite() {
			return;
		}
		for tier in &mut self.tiers {
			tier.add(t0, t1, v, within);
		}
		self.first.get_or_insert(t0);
		self.last = Some(t1);
	}

	/// Start of the oldest data.
	pub fn first(&self) -> Option<f64> {
		self.first
	}

	/// End of the newest data.
	pub fn last(&self) -> Option<f64> {
		self.last
	}

	/// The most each value reached in all the history kept, or None with no
	/// data. A bucket's max is of the samples themselves, however long the
	/// bucket. Each stretch is read from the finest tier that has it, so only
	/// the bucket across a trim's cut, in the finest tier that reaches back to
	/// it, can have a sample older than the cut.
	pub fn highest(&self) -> Option<[f32; N]> {
		let first = self.first?;
		let mut until = f64::INFINITY;
		let mut out = None;
		for tier in self.tiers.iter().filter(|t| !t.buckets.is_empty()) {
			let end = if until.is_finite() { (ceil_i(until / tier.len) - tier.first).clamp(0, tier.buckets.len() as i64) as usize } else { tier.buckets.len() };
			out = most([out, tier.max_over(0, end)].into_iter());
			// a coarser bucket across the cut keeps the max of what was trimmed
			if tier.start() <= first {
				break;
			}
			until = until.min(tier.start());
		}
		out
	}

	/// The finest tier that still has time `a`, or the coarsest one.
	fn tier_for(&self, a: f64) -> &Tier<N> {
		self.tiers.iter().find(|t| !t.buckets.is_empty() && t.start() <= a).unwrap_or(&self.tiers[self.tiers.len() - 1])
	}

	/// The time from `a` to `b`, each bucket weighted by how much of its data
	/// falls in the span. Gaps count for nothing.
	pub fn span(&self, a: f64, b: f64) -> Span<N> {
		self.span_for(a, b, 0.0)
	}

	/// As [`Self::span`], for drawing a column, with samples `sample` seconds
	/// apart. Where buckets are shorter than that, `spike` is the most any
	/// stretch of a sample's length in the span averages, so a sample cut by
	/// the span's ends counts by how much of it is in.
	pub fn span_for(&self, a: f64, b: f64, sample: f64) -> Span<N> {
		let mut out = Span { mean: [0.0; N], max: [0.0; N], spike: [0.0; N], peak: [0.0; N], min: [0.0; N], ends: [[0.0; N]; 2], uncut: None, covered: 0.0 };
		if b <= a {
			return out;
		}
		let tier = self.tier_for(a);
		if tier.buckets.is_empty() {
			return out;
		}
		let i0 = (floor_i(a / tier.len) - tier.first).max(0);
		let i1 = (ceil_i(b / tier.len) - tier.first).min(tier.buckets.len() as i64);
		let mut weight = 0.0f64;
		let mut sums = [0.0f64; N];
		let mut max = [f32::NEG_INFINITY; N];
		let mut min = [f32::INFINITY; N];
		// only the end buckets can be cut by the span
		if i1 - i0 > 2 {
			let whole = tier.total_over(i0 as usize + 1, i1 as usize - 1);
			(weight, sums, max, min) = (whole.weight, whole.sums, whole.max, whole.min);
			if whole.weight > 0.0 {
				out.uncut = Some(whole.max);
			}
		}
		let mut spike = max;
		// each end's max, and how much of it is in, until the mean is known
		let mut cut = [(0.0f32, [0.0f32; N]); 2];
		// each end bucket's values where the span starts and ends in it
		let mut end_values: [Option<[[f32; N]; 2]>; 2] = [None; 2];
		let splits = sample >= 2.0 * tier.len;
		let ends = if i1 - i0 > 1 { [i0, i1 - 1] } else { [i0, i1] };
		for (end, i) in ends.into_iter().enumerate().filter(|&(_, i)| i < i1) {
			let bucket = &tier.buckets[i as usize];
			if bucket.secs <= 0.0 {
				continue;
			}
			let start = (tier.first + i) as f64 * tier.len;
			let (lo, hi) = (start + bucket.lo, start + bucket.hi);
			let overlap = b.min(hi) - a.max(lo);
			if overlap <= 0.0 {
				continue;
			}
			// a bucket with a hole in it is taken as evenly thin
			let thin = (bucket.secs as f64 / (hi - lo)).min(1.0);
			let w = overlap * thin;
			weight += w;
			// a sample's edge in the bucket leaves only the part that's in,
			// rather than its mean, which mixes in the sample outside
			let (from, to) = (a.max(lo), b.min(hi));
			// one value is all older
			let means = std::array::from_fn(|s| bucket.mean(s));
			let (older, newer, share) = splits.then(|| tier.samples_in(i as usize)).flatten().unwrap_or((means, means, 1.0));
			let edge = lo + share * (hi - lo);
			let older_w = (to.min(edge) - from).max(0.0) * thin;
			for s in 0..N {
				sums[s] += older_w * f64::from(older[s]) + (w - older_w) * f64::from(newer[s]);
			}
			let values = [if from < edge { older } else { newer }, if to > edge { newer } else { older }];
			for s in 0..N {
				max[s] = max[s].max(bucket.max[s]);
				min[s] = min[s].min(bucket.min[s]);
			}
			// a span inside one bucket counts the bucket in full
			let part = (overlap / (hi - lo).min(b - a)).min(1.0) as f32;
			cut[end] = (part, bucket.max);
			end_values[end] = Some(values);
		}
		if weight > 0.0 {
			for s in 0..N {
				let mean = (sums[s] / weight) as f32;
				for (part, end_max) in cut {
					spike[s] = spike[s].max(mean + (end_max[s] - mean) * part);
				}
				out.mean[s] = mean;
				out.max[s] = max[s];
				out.spike[s] = spike[s];
				out.peak[s] = max[s];
				out.min[s] = min[s];
			}
			out.covered = (weight / (b - a)).min(1.0) as f32;
			let [older, newer] = end_values;
			out.ends = [older.or(newer).map_or(out.mean, |v| v[0]), newer.or(older).map_or(out.mean, |v| v[1])];
			// a sample at least a column wide needs no lift to show
			if b - a <= sample {
				out.spike = out.mean;
				out.uncut = None;
			} else if let Some((spike, peak)) = (splits && b - a <= 4.0 * sample).then(|| tier.spread_over(a, b, sample)).flatten() {
				out.spike = spike;
				out.peak = std::array::from_fn(|s| out.max[s].max(peak[s]));
				out.uncut = None;
			} else if splits {
				let (spike, inner) = tier.spike_over(a, b, sample);
				out.spike = spike.unwrap_or(out.mean);
				out.uncut = inner;
			}
		}
		out
	}

	/// Drops every bucket that ends by `before`, in every tier.
	pub fn trim(&mut self, before: f64) {
		if self.last.is_none_or(|l| l <= before) {
			*self = History::default();
			return;
		}
		for tier in &mut self.tiers {
			while !tier.buckets.is_empty() && tier.start() + tier.len <= before {
				tier.pop_front();
			}
			tier.fit();
		}
		self.first = self.first.map(|f| f.max(before));
	}

	/// What [`History::encode`] adds, in bytes.
	pub fn encoded_len(&self) -> usize {
		24 + self.tiers.iter().map(|t| 20 + t.buckets.len() * (12 * N + 20)).sum::<usize>()
	}

	/// Appends the history as bytes, for [`History::decode`].
	pub fn encode(&self, out: &mut Vec<u8>) {
		out.reserve(self.encoded_len());
		let f64s = |out: &mut Vec<u8>, x: f64| out.extend_from_slice(&x.to_le_bytes());
		let f32s = |out: &mut Vec<u8>, xs: &[f32]| {
			for x in xs {
				out.extend_from_slice(&x.to_le_bytes());
			}
		};
		out.extend_from_slice(&(N as u32).to_le_bytes());
		f64s(out, self.first.unwrap_or(f64::NAN));
		f64s(out, self.last.unwrap_or(f64::NAN));
		out.extend_from_slice(&(self.tiers.len() as u32).to_le_bytes());
		for tier in &self.tiers {
			f64s(out, tier.len);
			out.extend_from_slice(&tier.first.to_le_bytes());
			out.extend_from_slice(&(tier.buckets.len() as u32).to_le_bytes());
			for b in &tier.buckets {
				f32s(out, &b.sum);
				f32s(out, &b.min);
				f32s(out, &b.max);
				f32s(out, &[b.secs]);
				f64s(out, b.lo);
				f64s(out, b.hi);
			}
		}
	}

	/// None for anything [`History::encode`] wouldn't have written with
	/// today's tiers, or with today's minus the finest ones, so a stale or
	/// broken file starts fresh. Also None for a different series count. A
	/// count of 0 means a section from before counts were saved, which only
	/// its layout can rule out.
	///
	/// Times out of order, or buckets outside them, are None too. A bucket
	/// with a value that isn't finite comes back as a gap.
	pub fn decode(bytes: &[u8]) -> Option<History<N>> {
		let mut reader = Reader(bytes);
		let series = reader.u32()? as usize;
		if series != 0 && series != N {
			return None;
		}
		let first = Some(reader.f64()?).filter(|x| x.is_finite());
		let last = Some(reader.f64()?).filter(|x| x.is_finite());
		let span = match (first, last) {
			(Some(f), Some(l)) if (0.0..=l).contains(&f) && l < LATEST => Some((f, l)),
			(None, None) => None,
			_ => return None,
		};
		let mut h = History::<N> { first, last, ..History::default() };
		// a file from before a finer tier went in has none of it
		let count = reader.u32()? as usize;
		let skip = h.tiers.len().checked_sub(count)?;
		for tier in &mut h.tiers[skip..] {
			if reader.f64()? != tier.len {
				return None;
			}
			tier.first = reader.i64()?;
			let count = reader.u32()? as i64;
			if count > tier.cap() {
				return None;
			}
			// every bucket is between first and last, give or take one for rounding
			if count > 0 {
				let (f, l) = span?;
				let from = floor_i(f / tier.len) - 1;
				let to = ceil_i(l / tier.len) + 1;
				if tier.first < from || tier.first.checked_add(count)? > to {
					return None;
				}
			}
			for _ in 0..count {
				let b = Bucket { sum: reader.f32s()?, min: reader.f32s()?, max: reader.f32s()?, secs: reader.f32s::<1>()?[0], lo: reader.f64()?, hi: reader.f64()? };
				tier.buckets.push_back(if b.sane() { b } else { Bucket::default() });
			}
			tier.reindex(0);
		}
		reader.0.is_empty().then_some(h)
	}
}

/// Unix seconds past this mean a broken file. The limit also keeps every
/// bucket number far inside an i64. It's in the year 5138.
const LATEST: f64 = 1e11;

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
	fn take<const K: usize>(&mut self) -> Option<[u8; K]> {
		let (head, rest) = self.0.split_first_chunk::<K>()?;
		self.0 = rest;
		Some(*head)
	}
	fn f64(&mut self) -> Option<f64> {
		self.take().map(f64::from_le_bytes)
	}
	fn i64(&mut self) -> Option<i64> {
		self.take().map(i64::from_le_bytes)
	}
	fn u32(&mut self) -> Option<u32> {
		self.take().map(u32::from_le_bytes)
	}
	fn f32s<const K: usize>(&mut self) -> Option<[f32; K]> {
		let mut v = [0.0; K];
		for x in &mut v {
			*x = f32::from_le_bytes(self.take()?);
		}
		Some(v)
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn close(a: f32, b: f32) -> bool {
		(a - b).abs() < 1e-5
	}

	// Test ID: dfejh
	#[test]
	fn highest_of_all_kept() {
		let mut h = History::<2>::default();
		assert_eq!(h.highest(), None);
		h.add(1000.0, 1060.0, &[1.0, 2.0]);
		// a 50 ms spike, an hour's bucket away from anything finer
		h.add(1060.0, 1060.05, &[9.0, 0.5]);
		h.add(1060.05, 1100.0, &[1.0, 2.0]);
		// a day's gap, then lower
		h.add(90_000.0, 90_060.0, &[3.0, 1.0]);
		assert_eq!(h.highest(), Some([9.0, 2.0]));
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		assert_eq!(bytes.len(), h.encoded_len());
		let back = History::<2>::decode(&bytes).expect("a whole history decodes");
		assert_eq!(back.highest(), Some([9.0, 2.0]));
		h.trim(80_000.0);
		assert_eq!(h.highest(), Some([3.0, 1.0]));
		h.trim(100_000.0);
		assert_eq!(h.highest(), None);
	}

	// Test ID: dg3qc
	#[test]
	#[cfg_attr(miri, ignore = "too slow under Miri")]
	fn highest_stops_at_trim() {
		let hour = 3600.0_f64;
		// max age, sample length, and the finest tier that reaches back that far
		for (age, step, finest) in [(600.0, 1.0, 0.25), (7200.0, 2.0, 2.0), (2.0 * 86400.0, 30.0, 30.0)] {
			let mut h = History::<1>::default();
			let now = (1.76e9 / hour).floor() * hour + 3500.0;
			let cut: f64 = now - age;
			// in the same coarse bucket as the cut, so only a finer tier tells them apart
			let spike = ((cut - 2.0 * finest) / step).floor() * step - step;
			let mut t = (cut / 86400.0).floor() * 86400.0 - 3600.0;
			while t < now {
				let v = if (t - spike).abs() < step / 2.0 { 0.9 } else { 0.1 };
				h.add(t, t + step, &[v]);
				t += step;
			}
			assert_eq!(h.highest(), Some([0.9]), "{age} s: the spike went in");
			h.trim(cut);
			assert_eq!(h.highest(), Some([0.1]), "{age} s");
			let mut bytes = Vec::new();
			h.encode(&mut bytes);
			assert_eq!(History::<1>::decode(&bytes).unwrap().highest(), Some([0.1]), "{age} s, read back");
		}
	}

	// Test ID: dg3qe
	#[test]
	fn forever_tier_bounded() {
		let t = 1.76e9;
		let years = 74.0 * 365.25 * 86400.0;
		let within = 28.0 * 86400.0;
		let mut h = History::<3>::default();
		h.add_within(t, t + 1.0, &[0.5; 3], within);
		h.add_within(t + years, t + years + 1.0, &[0.5; 3], within);
		let cap = (within / 3600.0) as usize + 2;
		let last = &h.tiers[h.tiers.len() - 1];
		assert!(last.buckets.len() <= cap && last.buckets.capacity() <= 2 * cap, "{} buckets, room for {}", last.buckets.len(), last.buckets.capacity());
		assert!(h.span(t + years, t + years + 1.0).covered > 0.999);
		// a shorter max age gives back the room
		let mut h = History::<3>::default();
		h.add(t, t + 400.0 * 86400.0, &[0.5; 3]);
		h.trim(t + 399.0 * 86400.0);
		for tier in &h.tiers {
			assert!(tier.buckets.capacity() <= 64.max(4 * tier.buckets.len()), "{} s tier", tier.len);
			for level in &tier.blocks {
				assert!(level.totals.capacity() <= 64.max(4 * level.totals.len()), "{} s tier", tier.len);
			}
		}
		assert!(h.span(t + 399.5 * 86400.0, t + 400.0 * 86400.0).covered > 0.999);
	}

	// Test ID: dejcp
	#[test]
	fn wide_span_spike_needs_bucket() {
		let mut h = History::<1>::default();
		let t0 = 1000.0;
		let spike = t0 + 100.0;
		let mut t = t0;
		let step = |h: &mut History<1>, t: &mut f64| {
			let v = if (*t - spike).abs() < 0.01 { 0.9 } else { 0.1 };
			h.add(*t, *t + 0.05, &[v]);
			*t += 0.05;
		};
		while t < t0 + 200.0 {
			step(&mut h, &mut t);
		}
		assert!(close(h.span(t0 + 10.0, t0 + 190.0).max[0], 0.9));
		assert!(close(h.span(t0 + 101.0, t0 + 190.0).max[0], 0.1));
		// partway into the blocks at either end
		assert!(close(h.span(t0 + 10.0, spike + 0.2).max[0], 0.9));
		assert!(close(h.span(spike - 0.2, t0 + 190.0).max[0], 0.9));
		// the fine tier lets the spike go, but keeps the rest of its blocks
		let at = (spike / 0.05).round() as i64;
		while h.tiers[0].first <= at {
			step(&mut h, &mut t);
		}
		let kept = h.tiers[0].buckets.len() as i64;
		for (level, &size) in h.tiers[0].blocks.iter().zip(&BLOCKS) {
			assert_eq!(h.tiers[0].first.div_euclid(size), at.div_euclid(size));
			// what the tier lets go, its blocks go with
			assert!(level.totals.len() as i64 <= kept / size + 2);
		}
		let a = h.tiers[0].start();
		assert!(close(h.span(a, a + 60.0).max[0], 0.1));
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		let back = History::<1>::decode(&bytes).unwrap();
		assert!(close(back.span(a, a + 60.0).max[0], 0.1));
		assert!(close(back.span(a, a + 60.0).mean[0], 0.1));
		// a new spike after a gap the fine tier can't keep
		t += 1000.0;
		let spike = t + 30.0;
		for _ in 0..1200 {
			let v = if (t - spike).abs() < 0.01 { 0.9 } else { 0.1 };
			h.add(t, t + 0.05, &[v]);
			t += 0.05;
		}
		let a = h.tiers[0].start();
		assert!(close(h.span(a, a + 50.0).max[0], 0.9));
		assert!(close(h.span(a, a + 29.0).max[0], 0.1));
	}

	// Test ID: debhw
	#[test]
	fn span_mean_and_max() {
		let mut h = History::<1>::default();
		for (i, v) in [0.2f32, 0.4, 0.6, 0.8].iter().enumerate() {
			let t = 100.0 + i as f64 * 0.25;
			h.add(t, t + 0.25, &[*v]);
		}
		let s = h.span(100.0, 101.0);
		assert!(close(s.mean[0], 0.5));
		assert!(close(s.max[0], 0.8));
		assert!(close(s.covered, 1.0));
	}

	// Test ID: debhx
	#[test]
	fn long_sample_fills_buckets() {
		// half-second samples on quarter-second buckets leave no holes
		let mut h = History::<1>::default();
		h.add(10.0, 10.5, &[0.3]);
		h.add(10.5, 11.0, &[0.7]);
		for k in 0..4 {
			let a = 10.0 + k as f64 * 0.25;
			let s = h.span(a, a + 0.05);
			assert!(close(s.covered, 1.0), "bucket {k}");
		}
		assert!(close(h.span(10.0, 11.0).mean[0], 0.5));
	}

	// Test ID: debhy
	#[test]
	fn part_buckets_part_count() {
		let mut h = History::<1>::default();
		h.add(10.0, 10.25, &[0.0]);
		h.add(10.25, 10.5, &[1.0]);
		// a quarter of the first bucket, all of the second
		let s = h.span(10.1875, 10.5);
		assert!(close(s.mean[0], 0.8));
	}

	// Test ID: debhz
	#[test]
	fn newest_part_bucket_full() {
		let mut h = History::<1>::default();
		h.add(10.0, 10.1, &[0.4]);
		let s = h.span(10.05, 10.1);
		assert!(close(s.covered, 1.0));
		assert!(close(s.mean[0], 0.4));
		assert_eq!(h.span(10.1, 10.2).covered, 0.0);
	}

	// Test ID: debj0
	#[test]
	fn gaps_not_zero() {
		let mut h = History::<1>::default();
		h.add(0.0, 0.25, &[0.5]);
		h.add(9.0, 9.25, &[0.5]);
		let s = h.span(0.0, 9.25);
		assert!(close(s.mean[0], 0.5));
		assert!(s.covered < 0.1);
		assert_eq!(h.span(3.0, 4.0).covered, 0.0);
		// the 2 s tier keeps the gap as empty buckets
		let s = h.tiers[2].buckets.len();
		assert_eq!(s, 5);
		// a 2 s bucket with a hole in it, read once the finer tiers let it go
		let mut holed = History::<1>::default();
		holed.add(0.0, 0.25, &[0.5]);
		holed.add(1.5, 1.75, &[0.5]);
		holed.add(3000.0, 3000.25, &[0.5]);
		assert!(holed.tiers[1].start() > 2.0);
		let s = holed.span(0.0, 1.75);
		assert!(close(s.mean[0], 0.5));
		assert!(close(s.covered, 0.5 / 1.75), "{}", s.covered);
	}

	// spread_over the slow way: each step's windows from the ceil to the
	// floor of its middle, and each window summed afresh
	fn spread_plain(t: &Tier<2>, a: f64, b: f64, run: f64) -> Option<([f32; 2], [f32; 2])> {
		let len = t.len;
		let reach = (b - a - run) / len + 1.0;
		let x0 = (a - f64::midpoint(b - a, len)) / len - t.first as f64;
		let x_end = x0 + (b - a) / len;
		let whole = (run / len).floor() as i64;
		let frac = run - whole as f64 * len;
		let n = t.buckets.len() as i64;
		let window = |k: i64| {
			let (mut weight, mut sums) = (0.0f64, [0.0f64; 2]);
			for j in (k..k + whole).filter(|j| (0..n).contains(j)) {
				let bk = &t.buckets[j as usize];
				if bk.secs <= 0.0 {
					continue;
				}
				weight += f64::from(bk.secs);
				for (sum, top) in sums.iter_mut().zip(bk.max) {
					*sum += f64::from(bk.secs) * f64::from(top);
				}
			}
			let j = k + whole;
			if let Some(bk) = (0..n).contains(&j).then(|| &t.buckets[j as usize]).filter(|bk| frac > 0.0 && bk.secs > 0.0) {
				let start = (t.first + j) as f64 * len;
				let (lo, hi) = (start + bk.lo, start + bk.hi);
				let overlap = (start + frac).min(hi) - lo;
				if overlap > 0.0 {
					let w = overlap * (f64::from(bk.secs) / (hi - lo)).min(1.0);
					weight += w;
					for (sum, top) in sums.iter_mut().zip(bk.max) {
						*sum += w * f64::from(top);
					}
				}
			}
			(weight > 0.0).then(|| sums.map(|x| x / weight))
		};
		// where x or x + reach is a whole number
		let mut cuts = vec![x0, x_end];
		for first in [x0.floor() + 1.0, (x0 + reach).floor() + 1.0 - reach] {
			let mut c = first;
			while c < x_end {
				cuts.push(c);
				c += 1.0;
			}
		}
		cuts.sort_by(f64::total_cmp);
		let (mut weight, mut sums, mut peak) = (0.0, [0.0f64; 2], [f32::NEG_INFINITY; 2]);
		for pair in cuts.windows(2) {
			let (x, x_next) = (pair[0], pair[1]);
			if x_next <= x {
				continue;
			}
			let mid = f64::midpoint(x, x_next);
			let best = (mid.ceil() as i64..=(mid + reach).floor() as i64).filter_map(window).reduce(|p, q| [p[0].max(q[0]), p[1].max(q[1])]);
			if let Some(top) = best {
				weight += x_next - x;
				for s in 0..2 {
					sums[s] += (x_next - x) * top[s];
					peak[s] = peak[s].max(top[s] as f32);
				}
			}
		}
		(weight > 0.0).then(|| (sums.map(|v| (v / weight) as f32), peak))
	}

	// Test ID: dfehq
	#[test]
	fn spread_over_as_plain() {
		let mut seed = 0x51f1_5eed_c0ff_ee11_u64;
		let mut rand = move || {
			seed ^= seed << 13;
			seed ^= seed >> 7;
			seed ^= seed << 17;
			(seed >> 11) as f64 / (1u64 << 53) as f64
		};
		let mut h = History::<2>::default();
		let mut t = 1.76e9;
		for _ in 0..1200 {
			// a late tick now and then
			let step = if rand() < 0.1 { 0.5 + rand() } else { 0.5 };
			h.add(t, t + step, &[rand() as f32, (rand() * 0.2) as f32]);
			t += step;
		}
		let tier = &h.tiers[0];
		let rounds = if cfg!(miri) { 20 } else { 400 };
		for round in 0..rounds {
			let run = 0.1 + rand() * 0.9;
			let (a, mut w) = (t - 200.0 + rand() * 190.0, run * (1.0 + 3.0 * rand()));
			// now and then a whole number of buckets past a sample, so the
			// windows in reach don't change in the middle of a bucket
			if round % 4 == 0 {
				w = run + tier.len * (1.0 + (rand() * 30.0).floor());
			}
			let got = tier.spread_over(a, a + w, run);
			let want = spread_plain(tier, a, a + w, run);
			let near = |x: [f32; 2], y: [f32; 2]| (0..2).all(|s| (x[s] - y[s]).abs() <= 1e-5);
			match (got, want) {
				(Some(g), Some(p)) => assert!(near(g.0, p.0) && near(g.1, p.1), "{a} to {} at {run}: {g:?}, want {p:?}", a + w),
				(None, None) => {}
				_ => panic!("{a} to {} at {run}: {got:?}, want {want:?}", a + w),
			}
		}
	}

	// Test ID: dfej7
	#[test]
	fn gap_adds_nothing_to_window() {
		let mut h = History::<2>::default();
		let t0 = 1.76e9;
		let mut t = t0;
		for k in 0..400 {
			// a 0.5 s gap after sample 200
			if k == 200 {
				t += 0.5;
			}
			let v = if k % 7 == 0 { 0.9 } else { 0.3 };
			h.add(t, t + 0.25, &[v, v * 0.5]);
			t += 0.25;
		}
		let gap = t0 + 50.0;
		let finite = |x: [f32; 2]| x.iter().all(|v| v.is_finite());
		for step in 0..40 {
			let a = gap - 2.0 + 0.1 * f64::from(step);
			for w in [0.3, 0.6, 0.9] {
				let span = h.span_for(a, a + w, 0.25);
				assert!(finite(span.spike) && finite(span.peak), "{w} s from {}: {span:?}", a - gap);
				if span.covered > 0.0 {
					assert!((0.3..=0.9).contains(&span.spike[0]), "{span:?}");
				}
			}
			let tier = &h.tiers[0];
			if let Some(top) = tier.densest(a, a + 1.0, 0.25) {
				assert!(finite(top), "densest from {}: {top:?}", a - gap);
			}
		}
	}

	// Test ID: dfegt
	#[test]
	fn whole_numbers_as_libm() {
		let mut seed = 0x2545_f491_4f6c_dd1d_u64;
		let mut rand = move || {
			seed ^= seed << 13;
			seed ^= seed >> 7;
			seed ^= seed << 17;
			f64::from_bits(seed)
		};
		let edges = [0.0, -0.0, 0.5, -0.5, 1.0, -1.0, 2.5, -2.5, 1.0 - f64::EPSILON, -1.0 + f64::EPSILON, WHOLE_FROM - 0.5, -WHOLE_FROM + 0.5, WHOLE_FROM, WHOLE_FROM * 3.0, 9.3e18, -9.3e18, f64::MAX, f64::MIN, f64::INFINITY, f64::NEG_INFINITY, f64::NAN];
		let n = if cfg!(miri) { 200 } else { 20_000 };
		let sums = (0..n).map(|i| f64::from(i) * 0.05 - 300.0);
		for v in edges.into_iter().chain(sums).chain((0..n).map(|_| rand())) {
			assert_eq!(floor_i(v), v.floor() as i64, "{v:e}");
			assert_eq!(ceil_i(v), v.ceil() as i64, "{v:e}");
			let f = floor_f(v);
			assert!(f == v.floor() || (f.is_nan() && v.is_nan()), "{v:e}");
		}
	}

	// Test ID: debj1
	#[test]
	fn fine_tier_ages_out() {
		let mut h = History::<1>::default();
		for i in 0..10000 {
			let t = i as f64 * 0.25;
			h.add(t, t + 0.25, &[0.5]);
		}
		assert!(h.tiers[1].buckets.len() as f64 <= 2048.0 / 0.25 + 1.0);
		// an old span falls through to the 2 s tier and still reads
		let s = h.span(1.0, 3.0);
		assert!(close(s.mean[0], 0.5));
		assert!(close(s.covered, 1.0));
	}

	// Test ID: debj2
	#[test]
	fn long_gap_resets_tier() {
		let mut h = History::<1>::default();
		h.add(0.0, 0.5, &[0.1]);
		let t = 86400.0 * 10.0;
		h.add(t, t + 0.5, &[0.9]);
		assert_eq!(h.tiers[1].buckets.len(), 2);
		assert_eq!(h.tiers[3].buckets.len(), 1);
		// the 1 hour tier keeps the gap as empty buckets
		assert_eq!(h.tiers[5].buckets.len(), 241);
		assert_eq!(h.first(), Some(0.0));
	}

	// Test ID: debj3
	#[test]
	fn overlap_and_backwards_dropped() {
		let mut h = History::<1>::default();
		h.add(4.0, 5.0, &[0.1]);
		h.add(3.0, 4.5, &[0.9]);
		assert_eq!(h.last(), Some(5.0));
		h.add(4.5, 5.5, &[0.9]);
		assert!(close(h.span(4.0, 5.0).max[0], 0.1));
		assert!(close(h.span(5.0, 5.5).mean[0], 0.9));
	}

	// Test ID: defp6
	#[test]
	fn widest_linear_sample_per_column() {
		let (_, widest) = crate::config::slider_range("width").unwrap();
		let columns = widest as usize;
		// up to the rate where the 2 s tier would do anyway
		for rate in [0.05, 0.1, 0.2, 0.5, 1.0, 1.75] {
			let mut h = History::<1>::default();
			for i in 0..columns {
				let t = i as f64 * rate;
				h.add(t, t + rate, &[(i % 2) as f32]);
			}
			for i in [0, 1, 2, columns / 2] {
				let t = i as f64 * rate;
				let s = h.span(t, t + rate);
				assert!(close(s.mean[0], (i % 2) as f32), "{rate} s, column {i}");
			}
		}
	}

	fn a_day_of_samples() -> History<2> {
		let mut h = History::<2>::default();
		let t0 = 1.76e9;
		for i in 0..2000 {
			let t = t0 + i as f64 * 0.5;
			h.add(t, t + 0.5, &[(i % 7) as f32 / 7.0, 0.25]);
		}
		// an hour off, then a day later
		h.add(t0 + 4600.0, t0 + 4601.0, &[0.9, 0.1]);
		h.add(t0 + 90000.0, t0 + 90002.0, &[0.3, 0.3]);
		h
	}

	// Test ID: decbg
	#[test]
	fn history_round_trip() {
		let h = a_day_of_samples();
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		let back = History::<2>::decode(&bytes).unwrap();
		let mut again = Vec::new();
		back.encode(&mut again);
		assert_eq!(bytes, again);
		assert_eq!((back.first(), back.last()), (h.first(), h.last()));
		let t0 = 1.76e9;
		for (a, b) in [(0.0, 1.0), (100.0, 400.0), (0.0, 90002.0), (4000.0, 5000.0)] {
			assert_eq!(back.span(t0 + a, t0 + b), h.span(t0 + a, t0 + b));
		}
		assert!(History::<2>::decode(&[]).is_none());
		let mut empty = Vec::new();
		History::<2>::default().encode(&mut empty);
		let e = History::<2>::decode(&empty).unwrap();
		assert_eq!((e.first(), e.last()), (None, None));
	}

	// Test ID: decbh
	#[test]
	fn decode_refuses_unwritable() {
		let h = a_day_of_samples();
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		// cut short, a byte over, or saved with another series count
		for n in [0, 7, 16, 20, 100, bytes.len() - 1] {
			assert!(History::<2>::decode(&bytes[..n]).is_none(), "cut at {n}");
		}
		let mut long = bytes.clone();
		long.push(0);
		assert!(History::<2>::decode(&long).is_none());
		assert!(History::<3>::decode(&bytes).is_none());
		// tiers that don't match today's
		let mut other = bytes.clone();
		other[24..32].copy_from_slice(&0.5f64.to_le_bytes());
		assert!(History::<2>::decode(&other).is_none());
		// a bucket count past what the file has
		let mut over = bytes.clone();
		over[40..44].copy_from_slice(&9000u32.to_le_bytes());
		assert!(History::<2>::decode(&over).is_none());
		// one bucket past what a full tier keeps, though the file has it
		let mut full = History::<2>::default();
		for i in 0..600 {
			let t = 1.76e9 + f64::from(i) * 0.5;
			full.add(t, t + 0.5, &[0.5, 0.25]);
		}
		assert_eq!(full.tiers[0].buckets.len() as i64, full.tiers[0].cap());
		assert!((full.tiers[1].buckets.len() as i64) < full.tiers[1].cap());
		let mut bytes = Vec::new();
		full.encode(&mut bytes);
		assert!(History::<2>::decode(&one_more(&bytes, 0)).is_none());
		assert!(History::<2>::decode(&one_more(&bytes, 1)).is_some());
	}

	// a copy of tier `k`'s first bucket put in front of it, and the
	// history's start moved back to cover it
	fn one_more(bytes: &[u8], k: usize) -> Vec<u8> {
		const BUCKET: usize = 4 * (3 * 2 + 1) + 2 * 8;
		let u32_at = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap());
		let mut at = 24;
		for _ in 0..k {
			at += 20 + u32_at(at + 16) as usize * BUCKET;
		}
		let first = i64::from_le_bytes(bytes[at + 8..at + 16].try_into().unwrap());
		let mut out = bytes.to_vec();
		out[4..12].copy_from_slice(&0.0f64.to_le_bytes());
		out[at + 8..at + 16].copy_from_slice(&(first - 1).to_le_bytes());
		out[at + 16..at + 20].copy_from_slice(&(u32_at(at + 16) + 1).to_le_bytes());
		let copy = bytes[at + 20..at + 20 + BUCKET].to_vec();
		out.splice(at + 20..at + 20, copy);
		out
	}

	// Test ID: demwf
	#[test]
	fn series_count_mismatch() {
		// no buckets, so nothing but the count tells 3 series from 5
		let mut bytes = Vec::new();
		History::<3>::default().encode(&mut bytes);
		assert_eq!(bytes[..4], 3u32.to_le_bytes());
		assert!(History::<5>::decode(&bytes).is_none());
		assert!(History::<3>::decode(&bytes).is_some());
		// a version 1 file's section has no count, and goes by its layout
		let mut old = bytes.clone();
		old[..4].copy_from_slice(&0u32.to_le_bytes());
		assert!(History::<5>::decode(&old).is_some());
		let h = a_day_of_samples();
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		bytes[..4].copy_from_slice(&0u32.to_le_bytes());
		let back = History::<2>::decode(&bytes).unwrap();
		assert_eq!((back.first(), back.last()), (h.first(), h.last()));
		assert!(History::<3>::decode(&bytes).is_none());
	}

	// Test ID: defp7
	#[test]
	fn pre_finest_tier_file_loads() {
		let h = a_day_of_samples();
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		// cut tier 0 out, as a file from when there was one less
		let count = u32::from_le_bytes(bytes[40..44].try_into().unwrap()) as usize;
		let mut old = bytes[..20].to_vec();
		old.extend_from_slice(&(TIERS.len() as u32 - 1).to_le_bytes());
		old.extend_from_slice(&bytes[44 + count * 44..]);
		let back = History::<2>::decode(&old).unwrap();
		assert!(back.tiers[0].buckets.is_empty());
		assert_eq!((back.first(), back.last()), (h.first(), h.last()));
		let t0 = 1.76e9;
		for (a, b) in [(100.0, 400.0), (0.0, 90002.0), (4000.0, 5000.0)] {
			assert_eq!(back.span(t0 + a, t0 + b), h.span(t0 + a, t0 + b));
		}
		// a tier more than today's isn't
		let mut more = bytes.clone();
		more[20..24].copy_from_slice(&(TIERS.len() as u32 + 1).to_le_bytes());
		assert!(History::<2>::decode(&more).is_none());
	}

	// Test ID: decbj
	#[test]
	fn trim_drops_older_only() {
		let mut h = a_day_of_samples();
		let t0 = 1.76e9;
		let before = h.span(t0 + 4600.0, t0 + 90002.0);
		h.trim(t0 + 1000.0);
		assert_eq!(h.first(), Some(t0 + 1000.0));
		// a coarse bucket across the cut keeps its part, so look before it
		assert_eq!(h.span(t0, t0 + 399.0).covered, 0.0);
		assert_eq!(h.span(t0 + 4600.0, t0 + 90002.0), before);
		assert!(h.tiers.iter().all(|t| t.buckets.is_empty() || t.start() + t.len > t0 + 1000.0));
		h.trim(t0 + 1e6);
		assert_eq!((h.first(), h.last()), (None, None));
	}

	// Test ID: deqqq
	#[test]
	fn long_add_bucket_cap() {
		let mut h = History::<4>::default();
		let t1 = 1.76e9;
		h.add(t1 - 3.0 * 86400.0, t1, &[0.5; 4]);
		for t in h.tiers.iter().filter(|t| t.keep.is_finite()) {
			let cap = t.cap() as usize;
			assert!(t.buckets.len() <= cap, "{} s tier", t.len);
			assert!(t.buckets.capacity() <= 2 * cap, "{} s tier", t.len);
			for (level, &size) in t.blocks.iter().zip(&BLOCKS) {
				assert!(level.totals.capacity() <= 2 * cap / size as usize + 2);
			}
		}
		let s = h.span(t1 - 200.0, t1);
		assert!(s.covered > 0.999 && (s.mean[0] - 0.5).abs() < 1e-6, "{s:?}");
		assert!(h.span(t1 - 2.0 * 86400.0, t1 - 86400.0).covered > 0.999);
	}

	// Test ID: deqs5
	#[test]
	fn out_of_order_and_nonfinite() {
		let h = a_day_of_samples();
		let mut bytes = Vec::new();
		h.encode(&mut bytes);
		let at = |b: &[u8], i: usize| f64::from_le_bytes(b[i..i + 8].try_into().unwrap());
		let (first, last) = (at(&bytes, 4), at(&bytes, 12));
		let with = |i: usize, x: &[u8]| {
			let mut b = bytes.clone();
			b[i..i + x.len()].copy_from_slice(x);
			History::<2>::decode(&b)
		};
		// last before first, a high bit flipped in it, first before 1970
		assert!(with(12, &(first - 1.0).to_le_bytes()).is_none());
		let flipped = f64::from_bits(last.to_bits() ^ (1 << 62));
		assert!(with(12, &flipped.to_le_bytes()).is_none());
		assert!(with(4, &(-1.0f64).to_le_bytes()).is_none());
		// tier 0's buckets past last, well before first, or near the top of i64
		let t0 = i64::from_le_bytes(bytes[32..40].try_into().unwrap());
		for bad in [t0 + 10, t0 - 3_000_000, i64::MAX - 3] {
			assert!(with(32, &bad.to_le_bytes()).is_none(), "{bad}");
		}
		// tier 0's first bucket, with a NaN mean or an inf max
		for (i, x) in [(44, f32::NAN), (44 + 16 + 4, f32::INFINITY)] {
			let back = with(i, &x.to_le_bytes()).unwrap();
			assert_eq!(back.tiers[0].buckets[0], Bucket::default());
			assert_eq!(back.tiers[0].buckets[1], h.tiers[0].buckets[1]);
			let a = back.tiers[0].start();
			let s = back.span(a, a + 1.0);
			assert!(s.mean.iter().chain(&s.max).all(|x| x.is_finite()), "{s:?}");
		}
		// a history with no times has no buckets
		let mut empty = Vec::new();
		History::<2>::default().encode(&mut empty);
		let mut one = History::<2>::default();
		one.add(first, first + 0.05, &[0.5; 2]);
		let mut timed = Vec::new();
		one.encode(&mut timed);
		timed[4..20].copy_from_slice(&empty[4..20]);
		assert!(History::<2>::decode(&timed).is_none());
	}

	fn same_total(a: &Total<2>, b: &Total<2>) -> bool {
		let near = |x: f64, y: f64| (x - y).abs() <= 1e-9 * (1.0 + x.abs().max(y.abs()));
		near(a.weight, b.weight) && (0..2).all(|s| near(a.sums[s], b.sums[s]) && a.max[s] == b.max[s])
	}

	// every block a tier still has whole matches its buckets, and so does any
	// run of buckets read through the blocks
	fn blocks_match_buckets(h: &History<2>, rand: &mut impl FnMut() -> f64) {
		for t in &h.tiers {
			let end = t.first + t.buckets.len() as i64;
			let plain = |a0: i64, a1: i64| {
				let mut out = Total::zero();
				t.add_buckets::<true>(a0, a1, &mut out);
				out
			};
			for (level, &size) in t.blocks.iter().zip(&BLOCKS) {
				if !t.buckets.is_empty() {
					let last = level.first + level.totals.len() as i64 - 1;
					assert_eq!(last, (end - 1).div_euclid(size), "{} s tier, {size}", t.len);
				}
				// what the tier lets go, its blocks go with
				assert!(level.totals.len() as i64 <= t.buckets.len() as i64 / size + 2);
				for (b, total) in (level.first..).zip(&level.totals) {
					if b * size >= t.first {
						let want = plain(b * size, ((b + 1) * size).min(end));
						assert!(same_total(total, &want), "{} s tier, block {b} of {size}", t.len);
					}
				}
			}
			let n = t.buckets.len();
			for _ in 0..20.min(n) {
				let i0 = (rand() * n as f64) as usize;
				let i1 = i0 + (rand() * (n - i0) as f64) as usize;
				let want = plain(t.first + i0 as i64, t.first + i1 as i64);
				assert!(same_total(&t.total_over(i0, i1), &want), "{} s tier, {i0} to {i1}", t.len);
				assert_eq!(t.max_over(i0, i1), (want.weight > 0.0).then_some(want.max), "{} s tier, {i0} to {i1}", t.len);
			}
		}
	}

	// Test ID: der45
	#[test]
	fn block_totals_match_buckets() {
		let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
		let mut rand = move || {
			seed ^= seed << 13;
			seed ^= seed >> 7;
			seed ^= seed << 17;
			(seed >> 11) as f64 / (1u64 << 53) as f64
		};
		let mut h = History::<2>::default();
		let mut t = 1.76e9;
		// 140 still checks, trims and reloads, and 600 take Miri hours
		let rounds = if cfg!(miri) { 140 } else { 600 };
		for round in 0..rounds {
			// mostly short samples, now and then a long one or a gap
			let r = rand();
			let len = if r < 0.9 { 0.03 + rand() * 0.5 } else { rand() * 3000.0 };
			if r > 0.97 {
				t += rand() * 20000.0;
			}
			h.add(t, t + len, &[rand() as f32, rand() as f32]);
			t += len;
			if round % 40 == 39 {
				blocks_match_buckets(&h, &mut rand);
			}
			if round % 100 == 99 {
				h.trim(t - rand() * 3000.0);
				blocks_match_buckets(&h, &mut rand);
			}
			if round % 130 == 129 {
				let mut bytes = Vec::new();
				h.encode(&mut bytes);
				h = History::<2>::decode(&bytes).unwrap();
				blocks_match_buckets(&h, &mut rand);
			}
		}
	}

	// where each count, time and length field of an encoded history sits,
	// and its width
	fn fields_of(bytes: &[u8], series: usize) -> Vec<(usize, usize)> {
		let mut fields = vec![(0, 4), (4, 8), (12, 8), (20, 4)];
		let mut at = 24;
		while at + 20 <= bytes.len() {
			fields.extend([(at, 8), (at + 8, 8), (at + 16, 4)]);
			let count = u32::from_le_bytes(bytes[at + 16..at + 20].try_into().unwrap());
			at += 20 + count as usize * (series * 12 + 20);
		}
		fields
	}

	// Test ID: df4f1
	#[test]
	fn fuzz_decode_any_bytes() {
		let encoded = |h: &History<2>| {
			let mut out = Vec::new();
			h.encode(&mut out);
			out
		};
		let tally = crate::fuzz::run("history decode", |dice| {
			let mut bytes = encoded(&crate::fuzz::history::<2>(dice));
			if dice.one_in(4) {
				let back = History::<2>::decode(&bytes).expect("a whole history decodes");
				assert_eq!(encoded(&back), bytes, "and encodes back the same");
			} else if dice.one_in(2) {
				let fields = fields_of(&bytes, 2);
				let &(at, width) = dice.pick(&fields);
				crate::fuzz::lie(dice, &mut bytes, at, width);
			} else {
				crate::fuzz::mangle(dice, &mut bytes);
			}
			// a history with no buckets whose series count was changed to 3
			// is a real 3-series file
			assert!(History::<3>::decode(&bytes).is_none_or(|_| matches!(bytes[..4], [0 | 3, 0, 0, 0])));
			let Some(got) = History::<2>::decode(&bytes) else {
				return false;
			};
			let once = encoded(&got);
			let again = History::<2>::decode(&once).expect("what decode took, it takes again");
			assert_eq!(encoded(&again), once);
			if let (Some(a), Some(b)) = (got.first(), got.last()) {
				let w = (b - a) / 8.0;
				for k in -1..9 {
					let x = a + w * f64::from(k);
					let _ = got.span(x, x + w);
					let _ = got.span_for(x, x + w, w / 3.0);
				}
			}
			true
		});
		tally.assert_mixed();
	}
}
