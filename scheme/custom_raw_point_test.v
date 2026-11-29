module scheme

import arena

fn crp_check(condition bool, message string) {
	if !condition { panic(message) }
}

fn crp_point(base Value, offset int) CustomRawPoint {
	return custom_raw_point(base, offset) or { panic(err.msg()) }
}

fn crp_text(point CustomRawPoint) string {
	return write(point.absolute() or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_custom_raw_point_materializes_huge_positions_without_narrowing_or_mutating_anchor() {
	mut vm := new()
	base := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	point := crp_point(base, 7)
	crp_check(crp_text(point) == '1267650600228229401496703205383', 'exact huge endpoint')
	crp_check(crp_text(point.retreat(5) or { panic(err.msg()) }) == '1267650600228229401496703205378', 'bounded retreat')
	crp_check(crp_text(crp_point(base, 0)) == '1267650600228229401496703205376', 'unchanged origin')
	if _ := point.retreat(8) { panic('retreat crossed publication start') }
	if _ := point.retreat(-1) { panic('negative retreat accepted') }
	if _ := custom_raw_point(integer(-1), 0) { panic('negative origin accepted') }
	if _ := custom_raw_point(real(2), 0) { panic('inexact origin accepted') }
	if _ := custom_raw_point(integer(0), -1) { panic('negative offset accepted') }
	if _ := (CustomRawPoint{}).absolute() { panic('invalid endpoint materialized') }
}

fn test_custom_raw_initial_origin_is_shared_single_assignment_and_keeps_saved_points_valid() {
	mut anchor := &CustomRawAnchor{}
	first := custom_initial_raw_point(anchor, 0) or { panic(err.msg()) }
	saved := custom_initial_raw_point(anchor, 4) or { panic(err.msg()) }
	if _ := saved.absolute() { panic('invented an unknown initial origin') }
	anchor.resolve(integer(100)) or { panic(err.msg()) }
	crp_check(crp_text(first) == '100' && crp_text(saved) == '104', 'shared origin resolution')
	anchor.resolve(integer(100)) or { panic(err.msg()) }
	if _ := anchor.resolve(integer(101)) { panic('resolved origin was rebound') }
	crp_check(crp_text(saved) == '104', 'saved endpoint changed after rejected rebind')
}

fn test_custom_raw_map_keeps_noncontiguous_publications_and_rejects_interior_scalar_bytes() {
	mut vm := new()
	a := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	b := vm.eval('1267650600228229401496703205476') or { panic(err.msg()) }
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(a, 0))
	history.append(1, crp_point(a, 1))
	history.append(3, crp_point(b, 2))
	crp_check(crp_text(history.at(1) or { panic(err.msg()) }) == '1267650600228229401496703205377', 'old physical endpoint')
	crp_check(crp_text(history.at(4) or { panic(err.msg()) }) == '1267650600228229401496703205478', 'new physical endpoint')
	for offset in [2, 3] {
		if _ := history.at(offset) { panic('invented a boundary inside irregular scalar') }
	}
	history.prune(1) or { panic(err.msg()) }
	crp_check(crp_text(history.at(1) or { panic(err.msg()) }) == '1267650600228229401496703205377', 'retained base endpoint')
	if _ := history.at(0) { panic('pruned position remains accessible') }
}

fn test_custom_raw_map_error_commit_does_not_stretch_prior_published_run() {
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(integer(1000), 0))
	history.append(100, crp_point(integer(1000), 100))
	history.commit(crp_point(integer(2000), 0))
	history.commit(crp_point(integer(3000), 0))
	crp_check(history.spans.len == 2, 'error commits did not reuse zero-width record')
	crp_check(crp_text(history.at(99) or { panic(err.msg()) }) == '1099', 'published run was stretched')
	crp_check(crp_text(history.at(100) or { panic(err.msg()) }) == '3000', 'committed error frontier')
	history.append(3, crp_point(integer(3000), 2))
	crp_check(crp_text(history.at(100) or { panic(err.msg()) }) == '3000', 'error frontier changed after append')
	crp_check(crp_text(history.at(103) or { panic(err.msg()) }) == '3002', 'following scalar frontier')
	if _ := history.at(101) { panic('accepted a cursor inside a UTF16 scalar') }
	history.prune(100) or { panic(err.msg()) }
	crp_check(crp_text(history.at(100) or { panic(err.msg()) }) == '3000', 'pruned error frontier')
}

fn test_custom_raw_map_affine_run_has_no_per_scalar_arena_growth() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	base := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(base, 0))
	history.append(4, crp_point(base, 4))
	before := region.used()
	for i in 2 .. 10002 {
		history.append(4, crp_point(base, i * 4))
		history.prune(history.decoded_end - 4) or { panic(err.msg()) }
		point := history.at(history.decoded_end - 1) or { panic(err.msg()) }
		crp_check(point.offset == i * 4 - 1 && point.origin.pointer() == base.pointer(), 'affine lookup')
	}
	crp_check(history.spans.len == 1, 'affine run fragmented')
	crp_check(region.used() == before, 'per-scalar arena allocation')
}

// GC scans backing capacity, including records outside the logical window.
// Inspect only slots known to have existed in the still-owned allocation.
fn crp_retired_slot(history &TranscodedBoundaries[CustomRawPoint], index int) {
	crp_check(index >= 0 && index < history.spans.cap, 'invalid retired-slot probe')
	point := unsafe { history.spans[index].raw_end }
	crp_check(!point.valid && point.origin.tag == .unspecified && isnil(point.origin.pointer())
		&& isnil(point.initial), 'retired span retains GC roots')
}

fn test_custom_raw_map_releases_retired_roots_on_prune() {
	mut vm := new()
	a := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	b := vm.eval('2535301200456458802993406410752') or { panic(err.msg()) }
	mut initial := &CustomRawAnchor{}
	initial.resolve(b) or { panic(err.msg()) }
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(a, 0))
	history.append(1, crp_point(a, 1))
	history.append(1, custom_initial_raw_point(initial, 1) or { panic(err.msg()) })
	history.append(1, crp_point(a, 3))
	used := history.spans.len
	history.prune(1) or { panic(err.msg()) }
	crp_retired_slot(&history, 0)
	crp_check(crp_text(history.at(1) or { panic(err.msg()) }) == '1267650600228229401496703205377', 'prune discarded required base')
	history.prune(3) or { panic(err.msg()) }
	for index in 0 .. used { crp_retired_slot(&history, index) }
	crp_check(history.spans.len == 0, 'complete prune retained spans')
	crp_check(crp_text(history.at(3) or { panic(err.msg()) }) == '1267650600228229401496703205379', 'complete prune lost base')
}

fn test_custom_raw_map_releases_retired_roots_on_reset() {
	mut vm := new()
	a := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	mut initial := &CustomRawAnchor{}
	initial.resolve(a) or { panic(err.msg()) }
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(a, 0))
	history.append(1, crp_point(a, 1))
	history.append(1, custom_initial_raw_point(initial, 2) or { panic(err.msg()) })
	used := history.spans.len
	history.reset(crp_point(integer(0), 0))
	for index in 0 .. used { crp_retired_slot(&history, index) }
	crp_check(crp_text(history.at(0) or { panic(err.msg()) }) == '0', 'reset base')
}

fn test_custom_raw_map_releases_duplicate_roots_after_compaction() {
	mut vm := new()
	a := vm.eval('1267650600228229401496703205376') or { panic(err.msg()) }
	b := vm.eval('2535301200456458802993406410752') or { panic(err.msg()) }
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crp_point(a, 0))
	history.append(1, crp_point(b, 1))
	capacity := history.spans.cap
	for index in 1 .. capacity {
		history.append(1, crp_point(if index % 2 == 0 { b } else { a }, index + 1))
	}
	crp_check(history.spans.len == capacity, 'compaction fixture did not fill capacity')
	history.prune(capacity / 2) or { panic(err.msg()) }
	remaining := history.spans.len - history.head
	history.compact_if_full()
	crp_check(history.spans.len == remaining && history.head == 0, 'compacted window')
	for index in remaining .. capacity { crp_retired_slot(&history, index) }
	crp_check(crp_text(history.at(capacity) or { panic(err.msg()) }) == crp_text(crp_point(if (capacity - 1) % 2 == 0 {
		b
	} else {
		a
	}, capacity)), 'compaction lost live endpoint')
}
