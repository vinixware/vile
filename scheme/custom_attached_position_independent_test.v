module scheme

import arena

// Standalone immutable137 review. No other _test.v helpers/constants required.
// Explicit checks remain active under -prod. Authored without execution.
const ap137_review_fixture = '
(define ap-data #f) (define ap-length 0) (define ap-index 0)
(define ap-base (expt 2 100)) (define ap-stride 1) (define ap-ack 128)
(define ap-reads 0) (define ap-writes 0) (define ap-gets 0) (define ap-sets 0)
(define ap-closes 0) (define ap-fail #f) (define ap-close-fail #f)
(define ap-buffer #f) (define ap-read-k #f) (define ap-read-at -1)
(define ap-read-escape #f) (define ap-leave #f)
(define ap-get-k #f) (define ap-get-token #f) (define ap-cap-get #f)
(define ap-get-escape #f) (define ap-set-k #f) (define ap-cap-set #f)
(define (ap-rx b s n)
 (set! ap-buffer b) (set! ap-reads (+ ap-reads 1))
 (let ((count (min n ap-stride (max 0 (- ap-length ap-index)))))
  (bytevector-copy! b s ap-data ap-index (+ ap-index count))
  (set! ap-index (+ ap-index count))
  (if (= ap-index ap-read-at)
   (begin (set! ap-read-at -1)
    (call/cc (lambda (k) (set! ap-read-k k)
     (if ap-read-escape (ap-leave 77) count)))) count)))
(define (ap-tx b s n)
 (set! ap-writes (+ ap-writes 1))
 (if (and ap-fail (> ap-writes 1)) (ap-writer-error)
  (let ((count (min n ap-ack)))
   (bytevector-copy! ap-data ap-index b s (+ s count))
   (set! ap-index (+ ap-index count))
   (set! ap-length (max ap-length ap-index)) count)))
(define (ap-get)
 (set! ap-gets (+ ap-gets 1))
 (let ((point (+ ap-base ap-index)))
  (if ap-cap-get
   (begin (set! ap-cap-get #f)
    (call/cc (lambda (k) (set! ap-get-k k) (set! ap-get-token point)
     (if ap-get-escape (ap-leave 77) point)))) point)))
(define (ap-set point)
 (set! ap-sets (+ ap-sets 1)) (set! ap-index (- point ap-base))
 (if ap-cap-set
  (begin (set! ap-cap-set #f)
   (call/cc (lambda (k) (set! ap-set-k k) (ap-leave 77)))))
 (values 1 2))
(define (ap-close)
 (set! ap-closes (+ ap-closes 1))
 (if ap-close-fail (ap-closer-error) (values 3 4)))'

fn ap137_check(ok bool, label string) {
	if !ok { panic(label) }
}

fn ap137_writer_error(mut _vm VM, _args []Value) !Value { return failure('ap137-writer-failed') }

fn ap137_closer_error(mut _vm VM, _args []Value) !Value { return failure('ap137-closer-failed') }

fn ap137_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn ap137_print(mut vm VM, source string) string {
	return write(ap137_eval(mut vm, source)) or { panic(err.msg()) }
}

fn ap137_error(mut vm VM, source string) {
	if _ := vm.eval(source) {
		panic('expected error: ${source}')
	} else {
		if is_control_transfer(err) { panic('unexpected control transfer: ${err.msg()}') }
	}
}

fn ap137_raw(mut vm VM, bytes []u8, stride int, read_size int, getter bool, setter bool) Value {
	vm.register('ap-writer-error', ap137_writer_error) or { panic(err.msg()) }
	vm.register('ap-closer-error', ap137_closer_error) or { panic(err.msg()) }
	vm.eval(ap137_review_fixture) or { panic(err.msg()) }
	mut backing := []u8{len: 128, init: 95}
	copy(mut backing, bytes)
	vm.define('ap-data', bytevector(backing)) or { panic(err.msg()) }
	vm.define('ap-length', integer(bytes.len)) or { panic(err.msg()) }
	vm.define('ap-stride', integer(stride)) or { panic(err.msg()) }
	raw := vm.make_custom_binary_input_output_port('ap137-source',
		vm.lookup('ap-rx') or { panic(err.msg()) }, vm.lookup('ap-tx') or { panic(err.msg()) },
		if getter { vm.lookup('ap-get') or { panic(err.msg()) } } else { boolean(false) },
		if setter { vm.lookup('ap-set') or { panic(err.msg()) } } else { boolean(false) },
		vm.lookup('ap-close') or { panic(err.msg()) },
		read_size: read_size
	) or { panic(err.msg()) }
	vm.define('ap-raw', raw) or { panic(err.msg()) }
	return raw
}

fn ap137_attach(mut vm VM, raw Value, codec CodecKind, eol EolStyle, mode ErrorHandlingMode) Value {
	vm.define('ap-transcoder', transcoder_value(codec, eol, mode)) or { panic(err.msg()) }
	p := vm.eval('(define ap-port (transcoded-port ap-raw ap-transcoder)) ap-port') or { panic(err.msg()) }
	ap137_check(raw.input_pointer().closed && raw.output_pointer().closed, 'old alias not closed')
	return p
}

fn ap137_bytes(mut vm VM) []u8 {
	return ap137_eval(mut vm, '(bytevector-copy ap-data 0 ap-length)').bytevector_items() or { panic(err.msg()) }
}

fn ap137_clean(vm &VM, p Value) {
	ap137_check(vm.active.len == 0, 'active Machine leaked')
	ap137_check(!p.input_pointer().busy && !p.output_pointer().busy, 'busy facet leaked')
}

fn ap137_be_ascii(text string) []u8 {
	mut bytes := []u8{cap: text.len * 2}
	for ch in text.bytes() {
		bytes << u8(0)
		bytes << ch
	}
	return bytes
}

fn test_ap137_review_acknowledged_getter_replay_starts_fresh_raw_read_after_cached_tail() {
	mut vm := new()
	raw := ap137_raw(mut vm, 'ABCDEFGH'.bytes(), 2, 2, true, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
	ap137_check(ap137_eval(mut vm, '(set! ap-cap-get #t) (get-string-n ap-port 1)').text() == 'A', 'first getter/read')
	ap137_check(ap137_eval(mut vm, '(ap-get-k ap-get-token)').text() == 'C', 'getter replay reused old decoded B instead of fresh C')
	ap137_eval(mut vm, '(put-string ap-port "!")')
	ap137_check(ap137_bytes(mut vm) == 'ABC!EFGH'.bytes(), 'getter replay labeled new reader with stale origin')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_getter_multishot_bulk_reads_follow_current_physical_cursor() {
	mut vm := new()
	raw := ap137_raw(mut vm, 'ABCDEFGHIJKL'.bytes(), 2, 2, true, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
	ap137_check(ap137_eval(mut vm, '(set! ap-cap-get #t) (get-string-n ap-port 4)').text() == 'ABCD', 'initial bulk')
	ap137_check(ap137_eval(mut vm, '(ap-get-k ap-get-token)').text() == 'EFGH', 'first bulk replay')
	ap137_check(ap137_eval(mut vm, '(ap-get-k ap-get-token)').text() == 'IJKL', 'second bulk replay')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_all_ignored_output_preserves_suspended_input_epoch_and_probe() {
	mut vm := new()
	raw := ap137_raw(mut vm, '#trX'.bytes(), 1, 1, true, true)
	p := ap137_attach(mut vm, raw, .latin1, .none, .ignore)
	ap137_check(ap137_print(mut vm, '(set! ap-read-at 3) (set! ap-read-escape #t)
 (call/cc (lambda (k) (set! ap-leave k) (get-datum ap-port)))') == '77', 'read escape')
	before := ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)')
	ap137_eval(mut vm, '(put-string ap-port "λ") (put-string ap-port "")')
	ap137_check(ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)') == before, 'ignored output called raw source/sink')
	ap137_check(ap137_eval(mut vm, '(bytevector-u8-set! ap-buffer 0 114) (ap-read-k 1)').is_true(), 'ignored output invalidated pending read')
	ap137_check((vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'rX', 'ignored output damaged probe lookahead')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_pending_output_zero_reads_and_readiness_are_observational_but_rx_drains() {
	mut vm := new()
	raw := ap137_raw(mut vm, '0123456789'.bytes(), 2, 2, true, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
	ap137_eval(mut vm, '(set! ap-ack 1) (set! ap-fail #t)')
	ap137_error(mut vm, '(put-string ap-port "λ")')
	before := ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)')
	ap137_check((vm.read_string(p, 0) or { panic(err.msg()) }).text() == '', 'zero host read')
	ap137_check(ap137_eval(mut vm, '(get-string-n ap-port 0)').text() == '', 'zero Scheme read')
	ap137_check(ap137_print(mut vm, '(define ap-target (string-copy "ZZ")) (get-string-n! ap-port ap-target 1 0)') == '0', 'zero into')
	if _ := vm.char_ready(p) { panic('pending output readiness unexpectedly succeeded') }
	ap137_check(ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)') == before, 'zero/ready drained pending output')
	ap137_error(mut vm, '(get-char ap-port)')
	ap137_check(ap137_print(mut vm, 'ap-reads') == '0', 'RX ran before failed pending drain')
	ap137_eval(mut vm, '(set! ap-fail #f)')
	ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `2`, 'drain-only read returned unspecified/stale byte')
	ap137_check(ap137_bytes(mut vm) == [u8(206), 187, 50, 51, 52, 53, 54, 55, 56, 57], 'pending suffix lost/duplicated')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_flush_and_empty_write_finish_retained_suffix_once() {
	for drain in ['(flush-output-port ap-port)', '(put-string ap-port "")'] {
		mut vm := new()
		raw := ap137_raw(mut vm, '012345'.bytes(), 1, 2, true, true)
		p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
		ap137_eval(mut vm, '(set! ap-ack 1) (set! ap-fail #t)')
		ap137_error(mut vm, '(put-string ap-port "λ")')
		ap137_eval(mut vm, '(set! ap-fail #f)')
		ap137_eval(mut vm, drain)
		before := ap137_print(mut vm, 'ap-writes')
		ap137_eval(mut vm, drain)
		ap137_check(ap137_print(mut vm, 'ap-writes') == before, 'drain repeated acknowledged suffix')
		ap137_check(ap137_bytes(mut vm) == [u8(206), 187, 50, 51, 52, 53], 'flush/empty suffix bytes')
		ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `2`, 'RX after explicit drain')
		ap137_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_ap137_review_failed_output_halfclose_then_final_input_close_drains_and_closes_once() {
	mut vm := new()
	raw := ap137_raw(mut vm, '012345'.bytes(), 1, 2, true, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
	ap137_eval(mut vm, '(set! ap-ack 1) (set! ap-fail #t)')
	ap137_error(mut vm, '(put-string ap-port "λ")')
	ap137_error(mut vm, '(close-output-port ap-port)')
	ap137_check(ap137_print(mut vm, '(list (input-port-open? ap-port) (output-port-open? ap-port) ap-closes)') == '(#t #f 0)', 'halfclose claimed physical closer')
	ap137_eval(mut vm, '(set! ap-fail #f)')
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	ap137_check(ap137_bytes(mut vm) == [u8(206), 187, 50, 51, 52, 53], 'final input close lost suffix')
	ap137_check(ap137_print(mut vm, 'ap-closes') == '1', 'physical closer count')
	ap137_clean(vm, p)
}

fn test_ap137_review_inherited_full_buffer_origin_survives_consumed_prefix_and_ready_without_callbacks() {
	for known in [false, true] {
		mut vm := new()
		raw := ap137_raw(mut vm, 'ABCDEFGH'.bytes(), 4, 4, true, true)
		if known {
			anchor := ap137_eval(mut vm, 'ap-base')
			vm.set_port_position(raw, anchor) or { panic(err.msg()) }
		}
		ap137_check((vm.read_u8(raw) or { panic(err.msg()) }).whole() == `A`, 'warm binary prefix')
		p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
		before := ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)')
		ap137_check(vm.char_ready(p) or { panic(err.msg()) }, 'inherited readiness')
		ap137_check(ap137_print(mut vm, '(list ap-reads ap-writes ap-gets ap-sets)') == before, 'readiness called Scheme getter')
		ap137_eval(mut vm, '(put-string ap-port "X")')
		ap137_check(ap137_bytes(mut vm) == 'AXCDEFGH'.bytes(), 'initial fullbuffer origin subtracted twice')
		ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `C`, 'warm RX after TX')
		ap137_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_ap137_review_bom_and_raised_error_commit_in_order_before_shared_write() {
	for stride in [1, 8] {
		mut vm := new()
		raw := ap137_raw(mut vm, [u8(254), 255, 216, 0, 0, 66, 0, 67], stride, 8, true, true)
		p := ap137_attach(mut vm, raw, .utf16, .none, .raise)
		if _ := vm.read_char(p) { panic('malformed high surrogate did not raise') }
		ap137_eval(mut vm, '(put-string ap-port "X")')
		ap137_check(ap137_bytes(mut vm) == [u8(254), 255, 216, 0, 0, 88, 0, 67], 'late BOM event rewound raised error frontier')
		ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `C`, 'prefetched valid word consumed beyond error')
		ap137_check(!(vm.port_has_position(p) or { panic(err.msg()) }) && !(vm.port_has_set_position(p) or { panic(err.msg()) }), 'attached public position policy')
		ap137_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_ap137_review_ignored_eof_moves_frontier_only_when_publicly_observed() {
	for cr in [false, true] {
		for observe in [false, true] {
			mut vm := new()
			first := if cr { u8(13) } else { u8(65) }
			raw := ap137_raw(mut vm, [first, 255, 255], 8, 8, true, true)
			p := ap137_attach(mut vm, raw, .utf8, if cr { EolStyle.lf } else { EolStyle.none }, .ignore)
			ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == if cr {
				i64(10)
			} else {
				i64(65)
			}, 'visible scalar before ignored suffix')
			ap137_check((vm.read_string(p, 0) or { panic(err.msg()) }).text() == '', 'zero read with prefetched EOF')
			if observe {
				ap137_check(ap137_eval(mut vm, '(port-eof? ap-port)').is_true(), 'explicit EOF query')
			}
			ap137_eval(mut vm, '(put-string ap-port "X")')
			expected := if observe { [first, u8(255), 255, 88] } else { [first, u8(88), 255] }
			ap137_check(ap137_bytes(mut vm) == expected, 'ignored suffix EOF committed too early/late')
			ap137_clean(vm, p)
			vm.close_port(p) or { panic(err.msg()) }
		}
	}
}

fn test_ap137_review_setter_only_unknown_can_switch_when_no_rewind_is_needed() {
	mut vm := new()
	raw := ap137_raw(mut vm, 'ABCD'.bytes(), 2, 2, false, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
	vm.peek_char(p) or { panic(err.msg()) }
	ap137_error(mut vm, '(put-string ap-port "X")')
	ap137_check((vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'AB', 'failed unknown rewind discarded RX')
	ap137_eval(mut vm, '(put-string ap-port "X")')
	ap137_check(ap137_bytes(mut vm) == 'ABXD'.bytes(), 'symbolic no-rewind transition rejected/corrupted')
	ap137_check(ap137_print(mut vm, '(list ap-gets ap-sets)') == '(0 0)', 'unknown source invented an absolute anchor')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_setter_only_ignored_eof_can_write_at_current_symbolic_frontier() {
	mut vm := new()
	raw := ap137_raw(mut vm, [u8(255), 255], 2, 8, false, true)
	p := ap137_attach(mut vm, raw, .utf8, .none, .ignore)
	ap137_check((vm.read_char(p) or { panic(err.msg()) }).tag == .eof, 'ignored input EOF')
	ap137_eval(mut vm, '(put-string ap-port "X")')
	ap137_check(ap137_bytes(mut vm) == [u8(255), 255, 88], 'zero acknowledgment invented a different symbolic EOF point')
	ap137_check(ap137_print(mut vm, '(list ap-gets ap-sets)') == '(0 0)', 'EOF no-rewind called missing getter')
	ap137_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_ap137_review_stale_getter_and_setter_results_do_not_drop_newer_read_ahead() {
	for setter in [false, true] {
		mut vm := new()
		raw := ap137_raw(mut vm, 'ABCDEFGH'.bytes(), 4, 4, true, true)
		p := ap137_attach(mut vm, raw, .utf8, .none, .raise)
		if setter {
			vm.read_char(p) or { panic(err.msg()) }
			ap137_check(ap137_print(mut vm, '(set! ap-cap-set #t)
 (call/cc (lambda (k) (set! ap-leave k) (put-string ap-port "X")))') == '77', 'setter escape')
			ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `B`, 'intervening cachedB')
			vm.peek_char(p) or { panic(err.msg()) }
			ap137_error(mut vm, '(ap-set-k 0)')
			ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `C`, 'stale setter clobbered newer cache')
		} else {
			ap137_check(ap137_print(mut vm, '(set! ap-cap-get #t) (set! ap-get-escape #t)
 (call/cc (lambda (k) (set! ap-leave k) (get-char ap-port)))') == '77', 'getter escape')
			ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `A`, 'intervening freshA')
			ap137_error(mut vm, '(ap-get-k ap-get-token)')
			ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `B`, 'stale getter clobbered newer cache')
		}
		ap137_check(ap137_print(mut vm, 'ap-writes') == '0', 'stale continuation performed TX')
		ap137_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_ap137_review_noncontiguous_datum_probe_has_per_character_raw_origins() {
	for utf16 in [false, true] {
		mut vm := new()
		unit := if utf16 { 2 } else { 1 }
		bytes := if utf16 { ap137_be_ascii('#truXuY') } else { '#truXuY'.bytes() }
		raw := ap137_raw(mut vm, bytes, unit, unit, true, true)
		p := ap137_attach(mut vm, raw, if utf16 { CodecKind.utf16 } else { CodecKind.utf8 }, .none, .raise)
		vm.define('ap-read-at', integer(3 * unit)) or { panic(err.msg()) }
		ap137_check(ap137_eval(mut vm, '(get-datum ap-port)').is_true(), 'first alias')
		if utf16 {
			ap137_eval(mut vm, '(bytevector-u8-set! ap-buffer 0 0) (bytevector-u8-set! ap-buffer 1 114)')
		} else {
			ap137_eval(mut vm, '(bytevector-u8-set! ap-buffer 0 114)')
		}
		vm.define('ap-count', integer(unit)) or { panic(err.msg()) }
		ap137_check(ap137_eval(mut vm, '(ap-read-k ap-count)').is_true(), 'replayed alias')
		gc_collect()
		ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `r`, 'returned prefixr')
		ap137_eval(mut vm, '(put-string ap-port "!")')
		expected := if utf16 { ap137_be_ascii('#truX!Y') } else { '#truX!Y'.bytes() }
		ap137_check(ap137_bytes(mut vm) == expected, 'probe point pruned or interpolated across unrelated origin')
		ap137_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_ap137_review_whole_vm_arena_keeps_inherited_raw_points_and_codec_carry_alive() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	raw := ap137_raw(mut vm, [u8(254), 255, 9, 5, 216, 61, 222, 0, 0, 66], 1, 1, true, true)
	vm.peek_u8(raw) or { panic(err.msg()) }
	p := ap137_attach(mut vm, raw, .utf16, .none, .raise)
	gc_collect()
	ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == 0x905, 'inherited BOM/carry origin')
	ap137_eval(mut vm, '(put-string ap-port "😀")')
	vm.close_output_port(p) or { panic(err.msg()) }
	gc_collect()
	ap137_check((vm.read_char(p) or { panic(err.msg()) }).whole() == `B`, 'same-width supplementary overwrite/remaining endpoint')
	vm.close_port(p) or { panic(err.msg()) }
	ap137_check(ap137_print(mut vm, 'ap-closes') == '1', 'arena closer once')
	ap137_clean(vm, p)
	region.pop()
	region.free()
}
