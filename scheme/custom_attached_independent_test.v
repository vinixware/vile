module scheme

import arena
import encoding.hex
import os

// Frozen55 custom-attached review. Self-contained, authored without execution.
fn cat_review_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cat_review_put(mut vm VM, p Value, text string) ! {
	vm.call(vm.lookup('put-string')!, [p, string_value(text)])!
}

fn cat_review_clean(vm &VM, p Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	if p.tag == .input_port {
		assert !p.input_pointer().busy && p.input_pointer().mark == -1
	} else {
		assert !p.output_pointer().busy
	}
}

fn cat_review_input(mut vm VM, bytes []u8, stride int, options Value) (Value, Value) {
	vm.define('cat-data', bytevector(bytes)) or { panic(err.msg()) }
	vm.define('cat-stride', integer(stride)) or { panic(err.msg()) }
	vm.eval('(define cat-calls 0) (define cat-closes 0) (define cat-buffer #f)') or { panic(err.msg()) }
	callback := vm.eval('(let ((data cat-data) (index 0) (stride cat-stride))
 (lambda (b s n) (if (not (bytevector? b)) (car 0))
  (set! cat-calls (+ cat-calls 1)) (set! cat-buffer b)
  (let ((count (min n stride (- (bytevector-length data) index))))
   (do ((i 0 (+ i 1))) ((= i count))
    (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ index i))))
   (set! index (+ index count)) count)))') or { panic(err.msg()) }
	closer := vm.eval('(lambda () (set! cat-closes (+ cat-closes 1)) (values 1 2))') or { panic(err.msg()) }
	raw := vm.make_custom_binary_input_port('attached-input-review', callback, boolean(false),
		boolean(false), closer,
		read_size: stride
	) or { panic(err.msg()) }
	return raw, vm.transcoded_port(raw, options) or { panic(err.msg()) }
}

fn cat_review_output(mut vm VM, options Value, partial bool) (Value, Value, Value) {
	sink := vm.open_output_bytevector() or { panic(err.msg()) }
	vm.define('cat-sink', sink) or { panic(err.msg()) }
	vm.define('cat-partial', boolean(partial)) or { panic(err.msg()) }
	vm.eval('(define cat-calls 0) (define cat-closes 0) (define cat-buffer #f)') or { panic(err.msg()) }
	callback := vm.eval('(lambda (b s n) (if (not (bytevector? b)) (car 0))
 (set! cat-calls (+ cat-calls 1)) (set! cat-buffer b)
 (let ((count (if cat-partial (min n 1) n)))
  (put-bytevector cat-sink b s count) count))') or { panic(err.msg()) }
	closer := vm.eval('(lambda () (set! cat-closes (+ cat-closes 1)) (values))') or { panic(err.msg()) }
	raw := vm.make_custom_binary_output_port('attached-output-review', callback, boolean(false), boolean(false), closer) or { panic(err.msg()) }
	return raw, vm.transcoded_port(raw, options) or { panic(err.msg()) }, sink
}

fn cat_review_events(mut vm VM, p Value, limit int) []string {
	mut events := []string{}
	for _ in 0 .. limit {
		if value := vm.read_char(p) {
			if value.tag == .eof {
				events << 'eof'
				return events
			}
			events << 'char:${value.whole()}'
		} else {
			events << 'error:${err.msg()}'
		}
	}
	panic('decoder did not terminate within the finite fixture bound')
}

struct CatReviewEncoded {
	bytes  []u8
	failed bool
}

fn cat_review_native_encoded(mut vm VM, text string, options Value) CatReviewEncoded {
	raw := vm.open_output_bytevector() or { panic(err.msg()) }
	p := vm.transcoded_port(raw, options) or { panic(err.msg()) }
	mut failed := false
	cat_review_put(mut vm, p, text) or { failed = true }
	vm.close_output_port(p) or { panic(err.msg()) }
	return CatReviewEncoded{ bytes: (vm.get_output_bytevector(raw) or { panic(err.msg()) }).bytevector_pointer().bytes.clone(), failed: failed }
}

fn cat_review_busy(mut vm VM, args []Value) !Value {
	p := args[0]
	if p.tag == .input_port {
		for name in ['get-char', 'get-datum', 'close-port'] {
			if _ := vm.call(vm.lookup(name)!, [p]) {
				return failure('attached input allowed reentry')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
		if !p.input_pointer().busy { return failure('attached input lost parent lease') }
	} else {
		for name in ['flush-output-port', 'close-port'] {
			if _ := vm.call(vm.lookup(name)!, [p]) {
				return failure('attached output allowed reentry')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
		if _ := vm.call(vm.lookup('put-string')!, [p, string_value('nested')]) {
			return failure('attached output allowed write reentry')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !p.output_pointer().busy { return failure('attached output lost parent lease') }
	}
	gc_collect()
	return boolean(true)
}

fn test_cat_review_all_independent_decode_fixtures_match_native_recovery_with_one_byte_callbacks() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/transcoder_decode.tsv') or { panic(err.msg()) }
	mut rows := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		assert fields.len == 5
		codec := unsafe { CodecKind(fields[0].int()) }
		eol := unsafe { EolStyle(fields[1].int()) }
		mode := unsafe { ErrorHandlingMode(fields[2].int()) }
		bytes := hex.decode(fields[3]) or { panic(err.msg()) }
		options := transcoder_value(codec, eol, mode)
		mut vm := new()
		native_raw := vm.open_input_bytevector(bytevector(bytes)) or { panic(err.msg()) }
		native := vm.transcoded_port(native_raw, options) or { panic(err.msg()) }
		expected := cat_review_events(mut vm, native, bytes.len * 3 + 32)
		raw, custom := cat_review_input(mut vm, bytes, 1, options)
		assert raw.input_pointer().closed
		assert cat_review_events(mut vm, custom, bytes.len * 3 + 32) == expected, line
		if fields[4] != 'error' {
			golden := hex.decode(fields[4]) or { panic(err.msg()) }
			mut golden_events := []string{}
			for scalar in golden.bytestr().runes() { golden_events << 'char:${i64(scalar)}' }
			golden_events << 'eof'
			assert expected == golden_events, line
		}
		cat_review_clean(vm, custom)
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(raw) or { panic(err.msg()) }
		assert (vm.lookup('cat-closes') or { panic(err.msg()) }).whole() == 1
		vm.close_input_port(native) or { panic(err.msg()) }
		rows++
	}
	assert rows > 2000
}

fn test_cat_review_all_output_codecs_eols_modes_preserve_native_prefixes_under_one_byte_acknowledgments() {
	for codec in [CodecKind.latin1, .utf8, .utf16] {
		for eol in [EolStyle.lf, .cr, .crlf, .nel, .crnel, .ls, .none] {
			for mode in [ErrorHandlingMode.ignore, .raise, .replace] {
				mut vm := new()
				options := transcoder_value(codec, eol, mode)
				text := 'A£\nB\rC\u0085Dλ😀\x00'
				expected := cat_review_native_encoded(mut vm, text, options)
				raw, p, sink := cat_review_output(mut vm, options, true)
				mut failed := false
				cat_review_put(mut vm, p, text) or { failed = true }
				assert failed == expected.failed
				vm.close_output_port(p) or { panic(err.msg()) }
				assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == expected.bytes
				vm.close_output_port(raw) or { panic(err.msg()) }
				assert (vm.lookup('cat-closes') or { panic(err.msg()) }).whole() == 1
				assert eqv(vm.port_transcoder(p) or { panic(err.msg()) }, options)
				cat_review_clean(vm, p)
			}
		}
	}
}

fn test_cat_review_preexisting_binary_lookahead_transfers_with_alias_closed_and_invalid_factory_has_no_effect() {
	mut vm := new()
	vm.eval('(define cat-calls 0)') or { panic(err.msg()) }
	reader := vm.eval('(lambda (b s n) (set! cat-calls (+ cat-calls 1)) (bytevector-u8-set! b s 206) (bytevector-u8-set! b (+ s 1) 187) 2)') or { panic(err.msg()) }
	raw := vm.make_custom_binary_input_port('prebuffered', reader, boolean(false), boolean(false),
		boolean(false),
		read_size: 2
	) or { panic(err.msg()) }
	assert (vm.peek_u8(raw) or { panic(err.msg()) }).whole() == 206
	if _ := vm.transcoded_port(raw, boolean(false)) {
		assert false
	}
	assert !raw.input_pointer().closed
	assert (vm.peek_u8(raw) or { panic(err.msg()) }).whole() == 206
	p := vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert raw.input_pointer().closed
	if _ := vm.read_u8(raw) {
		assert false
	}
	vm.close_input_port(raw) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() == 1
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cat_review_transferred_close_callback_captures_replays_and_preserves_controller_values_once() {
	mut vm := new()
	assert cat_review_eval(mut vm, '(define cat-close-k #f) (define cat-closes 0)
 (define cat-raw (make-custom-binary-input-port "close-input" (lambda (b s n) 0) #f #f
  (lambda () (set! cat-closes (+ cat-closes 1)) (call/cc (lambda (k) (set! cat-close-k k) (values))))))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (call-with-values (lambda () (call-with-port cat-p (lambda (q) (values 7 8)))) list)') == '(7 8)'
	assert cat_review_eval(mut vm, '(cat-close-k 1 2 3)') == '(7 8)'
	assert cat_review_eval(mut vm, '(close-port cat-raw) (close-port cat-p) cat-closes') == '1'
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	assert p.input_pointer().closed
	cat_review_clean(vm, p)
}

fn test_cat_review_input_callback_error_preserves_split_scalar_decoder_state_for_retry() {
	mut vm := new()
	vm.eval('(define cat-calls 0)
 (define cat-raw (make-custom-binary-input-port "split-error"
  (lambda (b s n) (set! cat-calls (+ cat-calls 1))
   (if (= cat-calls 2) (car 0)
    (begin (bytevector-u8-set! b s (if (= cat-calls 1) 206 187)) 1))) #f #f #f))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	if _ := vm.read_char(p) {
		assert false
	}
	cat_review_clean(vm, p)
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() == 3
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cat_review_output_short_write_error_flush_retries_only_unsent_encoded_suffix() {
	mut vm := new()
	assert cat_review_eval(mut vm, '(define cat-calls 0) (define cat-sink (open-output-bytevector))
 (define cat-raw (make-custom-binary-output-port "retry"
  (lambda (b s n) (if (not (bytevector? b)) (car 0)) (set! cat-calls (+ cat-calls 1))
   (if (= cat-calls 2) (car 0) (begin (put-bytevector cat-sink b s 1) 1))) #f #f #f))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 cat-calls') == '0'
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	if _ := cat_review_put(mut vm, p, 'Aλ😀B') {
		assert false
	}
	cat_review_clean(vm, p)
	sink := vm.lookup('cat-sink') or { panic(err.msg()) }
	assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == 'A'.bytes()
	vm.flush_output_port(p) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == 'Aλ😀B'.bytes()
	cat_review_put(mut vm, p, 'Z') or { panic(err.msg()) }
	vm.close_output_port(p) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == 'Aλ😀BZ'.bytes()
}

fn test_cat_review_zero_write_acknowledgments_retry_and_step_budget_releases_attached_lease() {
	mut vm := new_with_options(Options{ max_steps: 2500 }) or { panic(err.msg()) }
	vm.eval('(define cat-zero #t) (define cat-calls 0) (define cat-sink (open-output-bytevector))
 (define cat-raw (make-custom-binary-output-port "zero"
  (lambda (b s n) (set! cat-calls (+ cat-calls 1))
   (if cat-zero 0 (begin (put-bytevector cat-sink b s n) n))) #f #f #f))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	if _ := cat_review_put(mut vm, p, 'λ') {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	cat_review_clean(vm, p)
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() > 2
	vm.eval('(set! cat-zero #f)') or { panic(err.msg()) }
	vm.flush_output_port(p) or { panic(err.msg()) }
	sink := vm.lookup('cat-sink') or { panic(err.msg()) }
	assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == 'λ'.bytes()
	vm.close_output_port(p) or { panic(err.msg()) }
}

fn test_cat_review_readiness_never_invokes_scheme_and_positions_match_native_unsupported_capabilities() {
	mut vm := new()
	_, p := cat_review_input(mut vm, 'λ'.bytes(), 1, transcoder_value(.utf8, .none, .raise))
	for _ in 0 .. 3 { _ := vm.char_ready(p) or { false } }
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() == 0
	assert !(vm.port_has_position(p) or { panic(err.msg()) })
	assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
	if _ := vm.port_position(p) {
		assert false
	}
	assert (vm.peek_char(p) or { panic(err.msg()) }).whole() == `λ`
	before := (vm.lookup('cat-calls') or { panic(err.msg()) }).whole()
	assert vm.char_ready(p) or { panic(err.msg()) }
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() == before
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	assert (vm.read_char(p) or { panic(err.msg()) }).tag == .eof
	assert vm.char_ready(p) or { panic(err.msg()) }
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() == before + 1
	vm.close_input_port(p) or { panic(err.msg()) }
	assert !(vm.port_has_position(p) or { panic(err.msg()) })
	assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
}

fn test_cat_review_attached_read_line_into_and_datum_share_normalized_cursor_without_native_callbacks() {
	mut vm := new()
	_, p := cat_review_input(mut vm, 'λ\r\n(1 "😀")\r\u0085xy\n'.bytes(), 1, transcoder_value(.utf8, .lf, .raise))
	assert (vm.read_line(p) or { panic(err.msg()) }).text() == 'λ'
	assert write(vm.read(p) or { panic(err.msg()) }) or { panic(err.msg()) } == '(1 "😀")'
	assert (vm.read_line(p) or { panic(err.msg()) }).text() == ''
	target := string_value('ABCD')
	assert (vm.read_string_into(p, target, 1, 2) or { panic(err.msg()) }).whole() == 2
	assert target.text() == 'AxyD'
	assert (vm.read_line(p) or { panic(err.msg()) }).text() == ''
	assert (vm.read(p) or { panic(err.msg()) }).tag == .eof
	cat_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cat_review_same_attached_resource_reentry_rejected_from_byte_callbacks_and_gc_is_safe() {
	mut vm := new()
	vm.register('cat-busy', cat_review_busy) or { panic(err.msg()) }
	assert cat_review_eval(mut vm, '(define cat-p #f) (define cat-index 0)
 (define cat-raw (make-custom-binary-input-port "busy-input"
  (lambda (b s n) (cat-busy cat-p)
   (if (= cat-index 2) 0 (begin (bytevector-u8-set! b s (if (= cat-index 0) 206 187))
    (set! cat-index (+ cat-index 1)) 1))) #f #f #f))
 (set! cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (char->integer (get-char cat-p))') == '955'
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	cat_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
	assert cat_review_eval(mut vm, '(define cat-out #f) (define cat-sink (open-output-bytevector))
 (define cat-raw-out (make-custom-binary-output-port "busy-output"
  (lambda (b s n) (cat-busy cat-out) (put-bytevector cat-sink b s n) n) #f #f #f))
 (set! cat-out (transcoded-port cat-raw-out (make-transcoder (utf-16-codec) (eol-style none) (error-handling-mode raise))))
 (put-string cat-out "λ😀") (get-output-bytevector cat-sink)') == '#u8(3 187 216 61 222 0)'
	out := vm.lookup('cat-out') or { panic(err.msg()) }
	cat_review_clean(vm, out)
	vm.close_output_port(out) or { panic(err.msg()) }
}

fn test_cat_review_raw_callback_capture_replays_encoded_offset_without_reemitting_acknowledged_prefix() {
	mut vm := new()
	assert cat_review_eval(mut vm, '(define cat-saved #f) (define cat-first #t) (define cat-requests (quote ()))
 (define cat-raw (make-custom-binary-output-port "capture-output"
  (lambda (b s n) (set! cat-requests (cons (list (bytevector-u8-ref b s) n) cat-requests))
   (if cat-first (begin (set! cat-first #f) (call/cc (lambda (k) (set! cat-saved k) 1))) n)) #f #f #f))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (put-string cat-p "λ😀Z") (reverse cat-requests)') == '((206 7) (187 6))'
	assert cat_review_eval(mut vm, '(cat-saved 2)') == '((206 7) (187 6) (240 5))'
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	cat_review_clean(vm, p)
	vm.close_output_port(p) or { panic(err.msg()) }
}

fn test_cat_review_input_escape_mid_scalar_preserves_physical_decoder_state_and_pending_bytes() {
	mut vm := new()
	assert cat_review_eval(mut vm, '(define cat-phase 0) (define cat-saved #f) (define cat-leave #f) (define cat-events (quote ()))
 (define cat-raw (make-custom-binary-input-port "escape-input"
  (lambda (b s n) (set! cat-phase (+ cat-phase 1))
   (bytevector-u8-set! b s (if (= cat-phase 1) 206 187))
   (if (= cat-phase 2)
    (dynamic-wind
     (lambda () (set! cat-events (cons (quote before) cat-events)))
     (lambda () (call/cc (lambda (k) (set! cat-saved k) (cat-leave 17))))
     (lambda () (set! cat-events (cons (quote after) cat-events)))) 1)) #f #f #f))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (call/cc (lambda (escape) (set! cat-leave escape) (char->integer (get-char cat-p))))') == '17'
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	cat_review_clean(vm, p)
	assert cat_review_eval(mut vm, '(reverse cat-events)') == '(before after)'
	gc_collect()
	assert cat_review_eval(mut vm, '(cat-saved 1)') == '955'
	assert cat_review_eval(mut vm, '(reverse cat-events)') == '(before after before after)'
	cat_review_clean(vm, p)
	// The scalar completed on the shared decoder. Replaying an isolated0xBB
	// again must not silently rewind the physical UTF8 state to expect it.
	if _ := vm.eval('(cat-saved 1)') {
		assert false
	}
	cat_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cat_review_close_callback_error_still_closes_both_aliases_and_cannot_reopen_from_saved_write() {
	mut vm := new()
	vm.eval('(define cat-saved #f) (define cat-closes 0)
 (define cat-raw (make-custom-binary-output-port "close-error"
  (lambda (b s n) (call/cc (lambda (k) (set! cat-saved k) n))) #f #f
  (lambda () (set! cat-closes (+ cat-closes 1)) (car 0))))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (put-string cat-p "λ")') or { panic(err.msg()) }
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	mut failed := false
	vm.close_output_port(p) or { failed = true }
	assert failed && p.output_pointer().closed
	assert (vm.lookup('cat-raw') or { panic(err.msg()) }).output_pointer().closed
	if _ := vm.eval('(cat-saved 2)') {
		assert false
	}
	assert cat_review_eval(mut vm, 'cat-closes') == '1'
	cat_review_clean(vm, p)
}

fn test_cat_review_close_after_pending_flush_error_still_closes_transferred_scheme_resource_once() {
	mut vm := new()
	vm.eval('(define cat-closes 0)
 (define cat-raw (make-custom-binary-output-port "flush-close-error"
  (lambda (b s n) (car 0)) #f #f
  (lambda () (set! cat-closes (+ cat-closes 1)) (values))))
 (define cat-p (transcoded-port cat-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	p := vm.lookup('cat-p') or { panic(err.msg()) }
	if _ := cat_review_put(mut vm, p, 'λ') {
		assert false
	}
	mut failed := false
	vm.close_output_port(p) or { failed = true }
	assert failed && p.output_pointer().closed
	assert cat_review_eval(mut vm, '(close-port cat-raw) (close-port cat-p) cat-closes') == '1'
	cat_review_clean(vm, p)
}

fn test_cat_review_cold_borrowed_arena_buffers_are_closed_and_cleared_before_free() {
	mut vm := new()
	vm.eval('(define cat-buffer #f)') or { panic(err.msg()) }
	reader := vm.eval('(lambda (b s n) (set! cat-buffer b) (bytevector-u8-set! b s 65) 1)') or { panic(err.msg()) }
	writer := vm.eval('(lambda (b s n) (set! cat-buffer b) n)') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		raw_in := vm.make_custom_binary_input_port('borrowed-attached', reader, boolean(false),
			boolean(false), boolean(false),
			read_size: 1
		) or { panic(err.msg()) }
		p := vm.transcoded_port(raw_in, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		assert (vm.read_string(p, 3) or { panic(err.msg()) }).text() == 'AAA'
		raw_out := vm.make_custom_binary_output_port('borrowed-attached', writer, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		out := vm.transcoded_port(raw_out, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
		cat_review_put(mut vm, out, 'λ😀\n') or { panic(err.msg()) }
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_output_port(out) or { panic(err.msg()) }
		vm.define('cat-buffer', boolean(false)) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	gc_collect()
	_, p := cat_review_input(mut vm, 'λ'.bytes(), 1, transcoder_value(.utf8, .none, .raise))
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cat_review_prepared_output_batches_encoded_bytes_instead_of_calling_scheme_per_character() {
	mut vm := new()
	_, p, sink := cat_review_output(mut vm, transcoder_value(.utf8, .none, .raise), false)
	cat_review_put(mut vm, p, 'λ'.repeat(16384)) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(sink) or { panic(err.msg()) }).bytevector_pointer().bytes == 'λ'.repeat(16384).bytes()
	assert (vm.lookup('cat-calls') or { panic(err.msg()) }).whole() <= 64
	vm.close_output_port(p) or { panic(err.msg()) }
}
