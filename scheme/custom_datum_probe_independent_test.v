module scheme

import lexer

// Frozen53 probe/replay review. Self-contained; no child compilation/execution.
fn cdp_review_port(mut vm VM, text string, capture_at int) Value {
	vm.define('cdp-text', string_value(text)) or { panic(err.msg()) }
	vm.define('cdp-capture-at', integer(capture_at)) or { panic(err.msg()) }
	callback := vm.eval('(define cdp-index 0) (define cdp-saved #f) (define cdp-leave #f) (define cdp-buffer #f)
 (lambda (b s n) (set! cdp-buffer b)
  (if (= cdp-index (string-length cdp-text)) 0
   (begin (string-set! b s (string-ref cdp-text cdp-index))
    (set! cdp-index (+ cdp-index 1))
    (if (= cdp-index cdp-capture-at)
     (call/cc (lambda (k) (set! cdp-saved k) (cdp-leave 17))) 1))))') or { panic(err.msg()) }
	getter := vm.eval('(lambda () cdp-index)') or { panic(err.msg()) }
	setter := vm.eval('(lambda (x) (set! cdp-index x) (values))') or { panic(err.msg()) }
	p := vm.make_custom_textual_input_port('probe-review', callback, getter, setter, boolean(false),
		read_size: 1
	) or { panic(err.msg()) }
	vm.define('cdp-p', p) or { panic(err.msg()) }
	return p
}

fn cdp_review_point(p Value) InputLocation {
	return p.input_pointer().input_location(p.input_pointer().position)
}

fn cdp_review_same_point(actual InputLocation, expected InputLocation) {
	assert actual.offset == expected.offset
	assert actual.line == expected.line && actual.column == expected.column
	assert actual.previous_cr == expected.previous_cr
}

fn cdp_review_checkpoint(mut vm VM, p Value) &CustomTextPosition {
	return checked_custom_text_position(p, vm.port_position(p) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn cdp_review_clean(vm &VM, p Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert !p.input_pointer().busy && p.input_pointer().mark == -1
	resource := custom_input_resource(p)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn cdp_review_escape(mut vm VM, operation string) {
	value := vm.eval('(call/cc (lambda (escape) (set! cdp-leave escape) (${operation} cdp-p)))') or { panic(err.msg()) }
	assert value.whole() == 17
}

fn cdp_review_lexical_error(mut vm VM, p Value) string {
	if _ := vm.read(p) {
		panic('malformed quoted datum succeeded')
	} else {
		assert err is lexer.LexError, err.msg()
		if err is lexer.LexError { return '${err.offset}:${err.msg()}' }
		panic(err.msg())
	}
}

fn test_cdp_review_normal_alias_probe_preserves_both_checkpoint_segments_and_byte_history() {
	mut vm := new()
	p := cdp_review_port(mut vm, '#trX\nλ ', 0)
	assert (vm.read(p) or { panic(err.msg()) }).is_true()
	point := cdp_review_point(p)
	assert point.offset == 2 && point.line == 1 && point.column == 3
	token := vm.port_position(p) or { panic(err.msg()) }
	assert checked_custom_text_position(p, token) or { panic(err.msg()) }.unread == 'rX'.bytes()
	assert (vm.read_string(p, 3) or { panic(err.msg()) }).text() == 'rX\n'
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	after := cdp_review_point(p)
	assert after.offset == 7 && after.line == 2 && after.column == 3
	vm.set_port_position(p, token) or { panic(err.msg()) }
	assert (vm.read_string(p, 3) or { panic(err.msg()) }).text() == 'rX\n'
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	cdp_review_same_point(cdp_review_point(p), after)
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_normal_word_hash_atmosphere_probe_preserves_delimiter_and_folding() {
	for index, text in ['λ#!no-fold-case X ', 'λ#;discard Y ', 'λ#|comment|# Z '] {
		mut vm := new()
		p := cdp_review_port(mut vm, text, 0)
		assert (vm.read(p) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
		first := cdp_review_checkpoint(mut vm, p)
		assert first.point.offset == 2 && first.point.line == 1 && first.point.column == 3
		assert first.unread == ['#!', '#;', '#|'][index].bytes()
		assert (vm.read(p) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == [
			'X',
			'y',
			'z',
		][index]
		assert (vm.read(p) or { panic(err.msg()) }).tag == .eof
		assert cdp_review_point(p).offset == text.len
		cdp_review_clean(vm, p)
		vm.close_input_port(p) or { panic(err.msg()) }
	}
}

fn test_cdp_review_alias_mismatch_after_escape_and_intervening_line_unicode_does_not_rewind_history() {
	mut vm := new()
	p := cdp_review_port(mut vm, '#trX\nλY ', 4)
	cdp_review_escape(mut vm, 'get-datum')
	cdp_review_clean(vm, p)
	// Do not constrain ownership of the old speculative r while escaped.
	vm.read_line(p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	before := cdp_review_checkpoint(mut vm, p)
	assert before.point.offset == 6 && before.point.line == 2 && before.point.column == 3
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).is_true()
	cdp_review_same_point(cdp_review_point(p), before.point)
	after := cdp_review_checkpoint(mut vm, p)
	assert eqv(after.raw, before.raw)
	// Replaying that same old callback again must not restore the stale point.
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).is_true()
	cdp_review_same_point(cdp_review_point(p), before.point)
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_word_hash_mismatch_after_escape_keeps_intervening_line_and_unicode_history() {
	mut vm := new()
	p := cdp_review_port(mut vm, 'λ#!skip\nΩZ ', 3)
	cdp_review_escape(mut vm, 'get-datum')
	cdp_review_clean(vm, p)
	vm.read_line(p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `Ω`
	before := cdp_review_checkpoint(mut vm, p)
	assert before.point.offset == 10 && before.point.line == 2 && before.point.column == 3
	// The captured callback buffer is live; make its new acknowledgment match
	// word_hash's atmosphere branch without changing already-consumed history.
	vm.eval('(string-set! cdp-buffer 0 #\\!)') or { panic(err.msg()) }
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
	cdp_review_same_point(cdp_review_point(p), before.point)
	assert eqv(cdp_review_checkpoint(mut vm, p).raw, before.raw)
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_alias_eof_replay_after_intervening_reads_does_not_restore_an_old_probe_point() {
	mut vm := new()
	p := cdp_review_port(mut vm, '#trX\nλY ', 4)
	cdp_review_escape(mut vm, 'get-datum')
	vm.read_line(p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	before := cdp_review_point(p)
	assert before.offset == 6 && before.line == 2 && before.column == 3
	// Zero is a valid input callback EOF acknowledgment. The EOF scanner path
	// also returns speculative aliases and needs the same stale-cursor guard.
	assert (vm.eval('(cdp-saved 0)') or { panic(err.msg()) }).is_true()
	cdp_review_same_point(cdp_review_point(p), before)
	assert p.input_pointer().ended
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_intervening_peek_invalidates_old_alias_probe_even_without_advancing_location() {
	mut vm := new()
	p := cdp_review_port(mut vm, '#trX\nλ ', 4)
	cdp_review_escape(mut vm, 'get-datum')
	assert (vm.peek_char(p) or { panic(err.msg()) }).whole() == `\n`
	before := cdp_review_point(p)
	assert before.offset == 3 && before.line == 1 && before.column == 4
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).is_true()
	cdp_review_same_point(cdp_review_point(p), before)
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_position_getter_alone_does_not_invalidate_normal_alias_probe_return() {
	mut vm := new()
	p := cdp_review_port(mut vm, '#trXY ', 4)
	cdp_review_escape(mut vm, 'get-datum')
	point := cdp_review_checkpoint(mut vm, p)
	assert point.point.offset == 3 && point.raw.whole() == 4
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).is_true()
	returned := cdp_review_checkpoint(mut vm, p)
	assert returned.point.offset == 2 && returned.point.line == 1 && returned.point.column == 3
	assert returned.unread == 'rX'.bytes()
	assert (vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'rX'
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_resumed_buffer_publication_discards_replay_metadata_from_an_intervening_read() {
	mut vm := new()
	p := cdp_review_port(mut vm, 'A#trXY ', 1)
	cdp_review_escape(mut vm, 'get-char')
	assert (vm.read(p) or { panic(err.msg()) }).is_true()
	assert cdp_review_checkpoint(mut vm, p).unread == 'rX'.bytes()
	resource := custom_input_resource(p)
	assert resource.replay_active
	// The old pending StringData is shared and now contains X. Publishing its
	// acknowledgment must install one fresh live view, not an old prefix+tail.
	assert (vm.eval('(cdp-saved 1)') or { panic(err.msg()) }).whole() == `X`
	assert !resource.replay_active && resource.replay_tail.len == 0
	cdp_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdp_review_invalid_replayed_count_preserves_existing_segments_and_close_clears_them() {
	mut vm := new()
	p := cdp_review_port(mut vm, 'A#trXY ', 1)
	cdp_review_escape(mut vm, 'get-char')
	assert (vm.read(p) or { panic(err.msg()) }).is_true()
	before := cdp_review_checkpoint(mut vm, p)
	assert before.unread == 'rX'.bytes()
	if _ := vm.eval('(cdp-saved 2)') {
		assert false
	}
	cdp_review_clean(vm, p)
	after := cdp_review_checkpoint(mut vm, p)
	cdp_review_same_point(after.point, before.point)
	assert after.unread == before.unread && eqv(after.raw, before.raw)
	resource := custom_input_resource(p)
	vm.close_input_port(p) or { panic(err.msg()) }
	assert resource.closed && resource.read_buffer.tag == .unspecified
	assert resource.text_view.tag == .unspecified && !resource.replay_active && resource.replay_tail.len == 0
	if _ := vm.eval('(cdp-saved 1)') {
		assert false
	}
	cdp_review_clean(vm, p)
}

fn test_cdp_review_error_after_drain_of_normal_probe_segments_matches_native_and_releases_lease() {
	mut vm := new()
	text := '#tr"bad\\q"'
	custom := cdp_review_port(mut vm, text, 0)
	native := vm.open_input_string(text) or { panic(err.msg()) }
	for p in [custom, native] {
		assert (vm.read(p) or { panic(err.msg()) }).is_true()
		assert (vm.read(p) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'r'
	}
	assert cdp_review_lexical_error(mut vm, custom) == cdp_review_lexical_error(mut vm, native)
	cdp_review_same_point(cdp_review_point(custom), cdp_review_point(native))
	resource := custom_input_resource(custom)
	assert !resource.replay_active && resource.replay_tail.len == 0
	cdp_review_clean(vm, custom)
	vm.close_input_port(custom) or { panic(err.msg()) }
	vm.close_input_port(native) or { panic(err.msg()) }
}
