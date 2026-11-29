module scheme

import arena

fn test_transcoded_boundary_map_merges_variable_utf8_widths_and_prunes_without_growth() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut history := TranscodedBoundaries[i64]{}
	history.reset(9)
	for i in 0 .. 1000 {
		for width in [1, 2, 3, 4] {
			history.append(width, history.raw_end + width)
			assert history.at(history.decoded_end) or { panic(err.msg()) } == 9 + history.decoded_end
		}
		assert history.spans.len == 1
		assert history.at(i * 10 + 1) or { panic(err.msg()) } == 9 + i * 10 + 1
		assert history.at(i * 10 + 3) or { panic(err.msg()) } == 9 + i * 10 + 3
	}
	before := region.used()
	for _ in 0 .. 1000 {
		history.prune(history.decoded_end - 4) or { panic(err.msg()) }
		history.append(4, history.raw_end + 4)
	}
	assert history.spans.len == 1
	assert region.used() == before
}

fn test_transcoded_boundary_map_committed_error_does_not_stretch_published_prefix() {
	mut history := TranscodedBoundaries[i64]{}
	history.reset(2)
	history.append(100, 102)
	history.commit(104)
	history.commit(106)
	assert history.spans.len == 2
	assert history.at(99) or { panic(err.msg()) } == 101
	assert history.at(100) or { panic(err.msg()) } == 106
	history.append(3, 108)
	assert history.at(99) or { panic(err.msg()) } == 101
	assert history.at(100) or { panic(err.msg()) } == 106
	assert history.at(103) or { panic(err.msg()) } == 108
	history.prune(100) or { panic(err.msg()) }
	assert history.at(100) or { panic(err.msg()) } == 106
	assert history.at(103) or { panic(err.msg()) } == 108
	if _ := history.at(101) {
		assert false
	}
}

fn test_transcoded_boundary_map_huge_ignored_gap_and_reused_irregular_window() {
	mut history := TranscodedBoundaries[i64]{}
	history.reset(0)
	history.append(1, i64(max_int) + 77)
	history.append(3, i64(max_int) + 79)
	assert history.at(0) or { panic(err.msg()) } == 0
	assert history.at(1) or { panic(err.msg()) } == i64(max_int) + 77
	assert history.at(4) or { panic(err.msg()) } == i64(max_int) + 79
	for i in 0 .. 10000 {
		history.append(1, history.raw_end + 1 + i % 3)
		history.prune(history.decoded_end - 1) or { panic(err.msg()) }
		assert history.spans.len <= 4
	}
}
