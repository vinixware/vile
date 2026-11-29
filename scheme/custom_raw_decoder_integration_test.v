module scheme

fn crdi_check(condition bool, message string) {
	if !condition { panic(message) }
}

fn crdi_point(base Value, offset int) CustomRawPoint {
	return custom_raw_point(base, offset) or { panic(err.msg()) }
}

fn crdi_absolute(point CustomRawPoint) i64 {
	return (point.absolute() or { panic(err.msg()) }).as_integer() or { panic(err.msg()) }
}

fn crdi_text(point CustomRawPoint) string {
	return write(point.absolute() or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_raw_decoder_recreated_tail_views_start_at_current_raw_offset() {
	for stride in [1, 2, 3, 4096] {
		mut cursor := TranscoderDecoder{ mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
		mut track := CustomRawBoundaryDecoder{}
		bytes := 'xxAλBC'.bytes()
		mut position := 2
		mut emitted := 0
		mut finished := false
		for _ in 0 .. bytes.len * 4 + 16 {
			track.begin(crdi_point(integer(1000), position), cursor.decoder.count) or { panic(err.msg()) }
			end := int_min(bytes.len, position + stride)
			mut input := codec_input(bytes[position..end], end == bytes.len)
			step := track.next(mut cursor, mut input) or { panic(err.msg()) }
			position += input.position
			if step.kind == .need_input { continue }
			if step.kind == .finished {
				finished = true
				break
			}
			expected := [rune(`A`), `λ`, `B`, `C`]
			ends := [1003, 1005, 1006, 1007]
			crdi_check(emitted < expected.len && step.scalar == expected[emitted]
				&& crdi_absolute(track.scalar_end) == ends[emitted], 'recreated-view scalar or coordinate')
			emitted++
		}
		crdi_check(finished && emitted == 4 && crdi_absolute(track.frontier()) == 1007, 'recreated-view EOF')
	}
}

fn test_raw_decoder_bom_event_precedes_raised_error_frontier_and_cannot_rewind_it_later() {
	mut vm := new()
	base := vm.eval('(expt 2 100)') or { panic(err.msg()) }
	mut cursor := TranscoderDecoder{ mode: .raise, decoder: CodecDecoder{ codec: .utf16 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crdi_point(base, 0), 0) or { panic(err.msg()) }
	mut input := codec_input([u8(0xfe), 0xff, 0xd8, 0, 0, 66], true)
	if _ := track.next(mut cursor, mut input) { panic('expected malformed surrogate') }
	crdi_check(track.header_pending, 'BOM event lost when next returned an error')
	header := track.take_header()
	crdi_check(crdi_text(header) == '1267650600228229401496703205378', 'BOM endpoint')
	crdi_check(crdi_text(track.scalar_end) == '1267650600228229401496703205380', 'raised error endpoint')
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crdi_point(base, 0))
	history.commit(header)
	history.commit(track.scalar_end)
	crdi_check(crdi_text(history.at(0) or { panic(err.msg()) }) == '1267650600228229401496703205380', 'error frontier not committed after BOM')
	crdi_check(!track.take_header().valid, 'BOM could be committed twice')
	letter := track.next(mut cursor, mut input) or { panic(err.msg()) }
	crdi_check(letter.scalar == `B` && crdi_text(track.scalar_end) == '1267650600228229401496703205382', 'prefetched word after raised error')
}

fn test_raw_decoder_inherited_readiness_coordinates_resolve_without_redecoding() {
	mut anchor := &CustomRawAnchor{}
	mut cursor := TranscoderDecoder{ mode: .raise, decoder: CodecDecoder{ codec: .utf16 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(custom_initial_raw_point(anchor, 0) or { panic(err.msg()) }, 0) or { panic(err.msg()) }
	mut input := codec_input([u8(0xfe), 0xff, 0, 65], true)
	step := track.next(mut cursor, mut input) or { panic(err.msg()) }
	crdi_check(step.scalar == `A` && !anchor.known, 'readiness unexpectedly resolved source origin')
	header := track.take_header()
	visible := track.scalar_end
	if _ := visible.absolute() { panic('invented inherited source origin') }
	gc_collect()
	mut vm := new()
	base := vm.eval('(expt 2 100)') or { panic(err.msg()) }
	anchor.resolve(base) or { panic(err.msg()) }
	crdi_check(crdi_text(header) == '1267650600228229401496703205378'
		&& crdi_text(visible) == '1267650600228229401496703205380', 'inherited points did not share late resolution')
}

fn test_raw_decoder_new_cohort_ascii_run_records_first_endpoint_before_affine_tail() {
	mut history := TranscodedBoundaries[CustomRawPoint]{}
	history.reset(crdi_point(integer(100), 0))
	history.append(1, crdi_point(integer(100), 1))
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crdi_point(integer(1000), 0), 0) or { panic(err.msg()) }
	end := track.observe(0, 20, 0)
	history.append(1, crdi_point(integer(1000), 1))
	history.append(19, end)
	crdi_check(crdi_absolute(history.at(1) or { panic(err.msg()) }) == 101, 'old publication endpoint')
	for offset in 2 .. 22 {
		crdi_check(crdi_absolute(history.at(offset) or { panic(err.msg()) }) == 999 + offset, 'new ASCII affine boundary')
	}
	crdi_check(track.trail.len == 1 && crdi_absolute(track.frontier()) == 1020, 'ASCII frontier/carry')
}

fn test_raw_decoder_noncontiguous_utf8_noncontinuation_keeps_pending_unit_endpoint() {
	mut cursor := TranscoderDecoder{ mode: .replace, decoder: CodecDecoder{ codec: .utf8 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crdi_point(integer(100), 0), 0) or { panic(err.msg()) }
	mut prefix := codec_input([u8(0xe2), 0x82], false)
	first := track.next(mut cursor, mut prefix) or { panic(err.msg()) }
	crdi_check(first.kind == .need_input && cursor.decoder.count == 2, 'UTF8 prefix carry')
	track.begin(crdi_point(integer(1000), 0), 2) or { panic(err.msg()) }
	mut next := codec_input([u8(88)], true)
	replacement := track.next(mut cursor, mut next) or { panic(err.msg()) }
	crdi_check(replacement.scalar == 0xfffd && next.position == 0
		&& crdi_absolute(track.scalar_end) == 102, 'malformed UTF8 prefix endpoint')
	letter := track.next(mut cursor, mut next) or { panic(err.msg()) }
	crdi_check(letter.scalar == `X` && crdi_absolute(track.scalar_end) == 1001, 'unconsumed noncontinuation endpoint')
}

fn test_raw_decoder_backwards_cohort_after_cr_queues_its_own_endpoint_without_clamping() {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crdi_point(integer(100), 0), 0) or { panic(err.msg()) }
	mut prefix := codec_input([u8(13)], false)
	first := track.next(mut cursor, mut prefix) or { panic(err.msg()) }
	crdi_check(first.kind == .need_input && cursor.pending_cr, 'pending CR')
	track.begin(crdi_point(integer(10), 0), 0) or { panic(err.msg()) }
	mut next := codec_input([u8(88)], true)
	line := track.next(mut cursor, mut next) or { panic(err.msg()) }
	crdi_check(line.scalar == `\n` && crdi_absolute(track.scalar_end) == 101
		&& crdi_absolute(track.queued_end) == 11, 'CR and queued endpoints were conflated')
	letter := track.next(mut cursor, mut next) or { panic(err.msg()) }
	crdi_check(letter.scalar == `X` && crdi_absolute(track.scalar_end) == 11
		&& !track.cr_end.valid && !track.queued_end.valid, 'queued backwards endpoint or root retirement')
}
