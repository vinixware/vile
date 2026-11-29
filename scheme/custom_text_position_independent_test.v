module scheme

import arena

// Prospective positioned custom text duplex tests. Frozen115 has no such
// feature; this fixture was authored without compiling/executing or consulting
// a mutable successor. All positions in the SOURCE algorithm are characters.
// VM positions remain opaque; even structurally equal pair copies are rejected.
const tpr_review_fixture = '
(define tpr-text "") (define tpr-cursor 0) (define tpr-stride 1)
(define tpr-reads 0) (define tpr-writes 0) (define tpr-gets 0) (define tpr-sets 0)
(define tpr-closes 0) (define tpr-tokens (quote ())) (define tpr-serial 0)
(define tpr-buffer #f) (define tpr-last-get -1) (define tpr-read-origins (quote ()))
(define tpr-check-origin #f) (define tpr-stale-origin #f)
(define tpr-raw-false #f) (define tpr-false-sets 0)
(define tpr-fail-set #f) (define tpr-read-problem 0) (define tpr-after-seek #f)
(define tpr-cap-read-at -1) (define tpr-read-k #f) (define tpr-read-escape #f)
(define tpr-cap-get #f) (define tpr-get-k #f) (define tpr-get-token #f)
(define tpr-leave #f)
(define (tpr-rx b s n)
 (set! tpr-buffer b)
 (cond ((and tpr-after-seek (= tpr-read-problem 1)) (car 0))
  ((and tpr-after-seek (= tpr-read-problem 2)) 0)
  (else
   (set! tpr-reads (+ tpr-reads 1))
   (if (and tpr-check-origin (not (= tpr-last-get tpr-cursor)))
    (set! tpr-stale-origin #t))
   (set! tpr-read-origins (cons tpr-cursor tpr-read-origins))
   (let ((count (min n tpr-stride (- (string-length tpr-text) tpr-cursor))))
    (string-copy! b s tpr-text tpr-cursor (+ tpr-cursor count))
    (set! tpr-cursor (+ tpr-cursor count))
    (if (= tpr-cursor tpr-cap-read-at)
     (begin (set! tpr-cap-read-at -1)
      (call/cc (lambda (k) (set! tpr-read-k k)
       (if tpr-read-escape (tpr-leave 77) count)))) count)))))
(define (tpr-tx b s n)
 (set! tpr-writes (+ tpr-writes 1))
 (string-copy! tpr-text tpr-cursor b s (+ s n))
 (set! tpr-cursor (+ tpr-cursor n)) n)
(define (tpr-get)
 (set! tpr-gets (+ tpr-gets 1))
 (set! tpr-last-get tpr-cursor)
 (set! tpr-serial (+ tpr-serial 1))
 (let ((token (if (and tpr-raw-false (= tpr-cursor 0)) #f
               (cons tpr-cursor tpr-serial))))
  (set! tpr-tokens (cons token tpr-tokens))
  (if tpr-cap-get
   (begin (set! tpr-cap-get #f)
    (call/cc (lambda (k) (set! tpr-get-k k) (set! tpr-get-token token) token)))
   token)))
(define (tpr-set token)
 (if (not (memq token tpr-tokens)) (car 0))
 (set! tpr-sets (+ tpr-sets 1))
 (if tpr-fail-set (car 0))
 (if (eq? token #f) (set! tpr-false-sets (+ tpr-false-sets 1)))
 (set! tpr-cursor (if (eq? token #f) 0 (car token)))
 (set! tpr-after-seek #t) (values 10 20))
(define (tpr-close) (set! tpr-closes (+ tpr-closes 1)))'

fn tpr_review_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn tpr_review_print(mut vm VM, source string) string {
	return write(tpr_review_eval(mut vm, source)) or { panic(err.msg()) }
}

fn tpr_review_make(mut vm VM, source string, stride int, read_size int, getter bool, setter bool) Value {
	vm.eval(tpr_review_fixture) or { panic(err.msg()) }
	vm.define('tpr-text', string_value(source)) or { panic(err.msg()) }
	vm.define('tpr-stride', integer(stride)) or { panic(err.msg()) }
	vm.eval('(set! tpr-text (string-copy tpr-text))') or { panic(err.msg()) }
	p := vm.make_custom_textual_input_output_port('tpr-independent',
		vm.lookup('tpr-rx') or { panic(err.msg()) }, vm.lookup('tpr-tx') or { panic(err.msg()) },
		if getter { vm.lookup('tpr-get') or { panic(err.msg()) } } else { boolean(false) },
		if setter { vm.lookup('tpr-set') or { panic(err.msg()) } } else { boolean(false) },
		vm.lookup('tpr-close') or { panic(err.msg()) },
		read_size: read_size
	) or { panic(err.msg()) }
	vm.define('tpr-p', p) or { panic(err.msg()) }
	return p
}

fn tpr_review_clean(vm &VM, p Value) {
	assert vm.active.len == 0
	assert !p.input_pointer().busy && !p.output_pointer().busy
	resource := custom_port_resource(p)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn test_tpr_review_unicode_peek_and_shared_writes_use_character_origins() {
	for read_size in [1, 7] {
		mut vm := new()
		p := tpr_review_make(mut vm, 'Aअ😀BCD', 2, read_size, true, true)
		assert vm.port_has_position(p) or { panic(err.msg()) }
		assert vm.port_has_set_position(p) or { panic(err.msg()) }
		assert (vm.peek_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		tpr_review_eval(mut vm, '(put-string tpr-p "Ω")')
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `😀`
		tpr_review_eval(mut vm, '(put-string tpr-p "λ")')
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `C`
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AΩ😀λCD'
		tpr_review_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_tpr_review_raw_false_is_a_valid_origin_and_setter_receives_original_token() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'ABCD', 2, 2, true, true)
	tpr_review_eval(mut vm, '(set! tpr-raw-false #t)')
	assert (vm.peek_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
	tpr_review_eval(mut vm, '(put-string tpr-p "X")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'XBCD'
	assert (vm.lookup('tpr-false-sets') or { panic(err.msg()) }).whole() > 0
	// Every setter invocation checked memq identity against original getter
	// results. Treating raw#f as an absent origin would fail before this write.
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_reusable_snapshot_survives_output_halfclose_and_live_buffer_mutation() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'Aअ😀B', 2, 2, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	saved := vm.port_position(p) or { panic(err.msg()) }
	tpr_review_eval(mut vm, '(string-set! tpr-buffer 1 #\\X)')
	assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `X`
	vm.close_output_port(p) or { panic(err.msg()) }
	for _ in 0 .. 2 {
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		gc_collect()
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `अ`
	}
	assert tpr_review_print(mut vm, '(list (input-port-open? tpr-p) (output-port-open? tpr-p) tpr-closes)') == '(#t #f 0)'
	vm.close_port(p) or { panic(err.msg()) }
	assert tpr_review_print(mut vm, 'tpr-closes') == '1'
	tpr_review_clean(vm, p)
}

fn test_tpr_review_old_input_snapshot_restores_logical_cursor_on_surviving_output_facade() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'Aअ😀BCD', 2, 2, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	saved := vm.port_position(p) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	tpr_review_eval(mut vm, '(put-string tpr-p "X")')
	for replacement in ['Y', 'Z'] {
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		tpr_review_eval(mut vm, '(put-string tpr-p "${replacement}")')
	}
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AZ😀BCD'
	assert tpr_review_print(mut vm, '(list (input-port-open? tpr-p) (output-port-open? tpr-p) tpr-closes)') == '(#f #t 0)'
	assert vm.port_has_position(p) or { panic(err.msg()) }
	assert vm.port_has_set_position(p) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert tpr_review_print(mut vm, 'tpr-closes') == '1'
	tpr_review_clean(vm, p)
}

fn test_tpr_review_partial_capabilities_are_independent_and_wholeclose_needs_no_rewind() {
	for getter in [false, true] {
		for setter in [false, true] {
			mut vm := new()
			p := tpr_review_make(mut vm, 'ABCD', 2, 2, getter, setter)
			assert (vm.port_has_position(p) or { panic(err.msg()) }) == getter
			assert (vm.port_has_set_position(p) or { panic(err.msg()) }) == setter
			assert tpr_review_print(mut vm, '(list tpr-gets tpr-sets tpr-reads tpr-writes)') == '(0 0 0 0)'
			vm.peek_char(p) or { panic(err.msg()) }
			if getter && !setter {
				vm.port_position(p) or { panic(err.msg()) }
				if _ := vm.eval('(put-string tpr-p "X")') {
					assert false
				}
				if _ := vm.close_input_port(p) {
					assert false
				}
				assert tpr_review_print(mut vm, '(list tpr-writes (input-port-open? tpr-p))') == '(0 #t)'
			}
			if setter && !getter {
				if _ := vm.port_position(p) {
					assert false
				}
				// Setter capability does not create a legal opaque position token.
				if _ := vm.set_port_position(p, integer(0)) {
					assert false
				}
				if _ := vm.eval('(put-string tpr-p "X")') {
					assert false
				}
				assert tpr_review_print(mut vm, '(list tpr-gets tpr-sets tpr-writes)') == '(0 0 0)'
			}
			vm.close_port(p) or { panic(err.msg()) }
			vm.close_port(p) or { panic(err.msg()) }
			assert tpr_review_print(mut vm, '(list tpr-closes (input-port-open? tpr-p) (output-port-open? tpr-p))') == '(1 #f #f)'
			assert !(vm.port_has_position(p) or { panic(err.msg()) })
			assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
			tpr_review_clean(vm, p)
		}
	}
}

fn test_tpr_review_samelease_probe_replay_tracks_noncontiguous_character_origins() {
	mut vm := new()
	p := tpr_review_make(mut vm, '#truXuY', 1, 1, true, true)
	assert tpr_review_eval(mut vm, '(set! tpr-cap-read-at 3) (get-datum tpr-p)').is_true()
	// Initial result consumed original u/index3 and mismatch X/index4. Old
	// r/index2 callback now republishes r, then fresh callbacks read u5/Y6.
	assert tpr_review_eval(mut vm, '(string-set! tpr-buffer 0 #\\r) (tpr-read-k 1)').is_true()
	assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `r`
	tpr_review_eval(mut vm, '(put-string tpr-p "!")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == '#truX!Y'
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_replayed_preread_getter_refreshes_origin_before_new_reader_and_tx() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'ABCDEFGH', 2, 2, true, true)
	assert tpr_review_eval(mut vm, '(set! tpr-check-origin #t) (set! tpr-cap-get #t)
 (get-string-n tpr-p 1)').text() == 'A'
	assert tpr_review_eval(mut vm, '(tpr-get-k tpr-get-token)').text() == 'C'
	assert tpr_review_print(mut vm, '(list (reverse tpr-read-origins) tpr-stale-origin)') == '((0 2) #f)'
	tpr_review_eval(mut vm, '(set! tpr-check-origin #f) (put-string tpr-p "!")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'ABC!EFGH'
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_preread_getter_multishot_keeps_bulk_private_reads_at_current_backend() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'ABCDEFGHIJKL', 2, 2, true, true)
	assert tpr_review_eval(mut vm, '(set! tpr-check-origin #t) (set! tpr-cap-get #t)
 (get-string-n tpr-p 4)').text() == 'ABCD'
	assert tpr_review_eval(mut vm, '(tpr-get-k tpr-get-token)').text() == 'EFGH'
	assert tpr_review_eval(mut vm, '(tpr-get-k tpr-get-token)').text() == 'IJKL'
	assert tpr_review_print(mut vm, '(list (reverse tpr-read-origins) tpr-stale-origin)') == '((0 2 4 6 8 10) #f)'
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_failed_seek_preserves_unread_and_input_open_before_halfclose_commit() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'Aअ😀B', 2, 2, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	saved := vm.port_position(p) or { panic(err.msg()) }
	tpr_review_eval(mut vm, '(set! tpr-fail-set #t)')
	if _ := vm.eval('(put-string tpr-p "X")') {
		assert false
	}
	if _ := vm.close_input_port(p) {
		assert false
	}
	assert tpr_review_print(mut vm, '(list tpr-writes (input-port-open? tpr-p) (output-port-open? tpr-p))') == '(0 #t #t)'
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'Aअ😀B'
	assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `अ`
	tpr_review_eval(mut vm, '(set! tpr-fail-set #f)')
	vm.set_port_position(p, saved) or { panic(err.msg()) }
	tpr_review_eval(mut vm, '(put-string tpr-p "X")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AX😀B'
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_failed_hidden_prefix_replay_or_early_eof_never_calls_writer() {
	for problem in [1, 2] {
		mut vm := new()
		p := tpr_review_make(mut vm, 'Aअ😀B', 2, 2, true, true)
		vm.read_char(p) or { panic(err.msg()) }
		saved := vm.port_position(p) or { panic(err.msg()) }
		vm.define('tpr-read-problem', integer(problem)) or { panic(err.msg()) }
		if _ := vm.eval('(put-string tpr-p "X")') {
			assert false
		}
		assert tpr_review_print(mut vm, '(list tpr-writes (input-port-open? tpr-p) (output-port-open? tpr-p))') == '(0 #t #t)'
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'Aअ😀B'
		tpr_review_clean(vm, p)
		tpr_review_eval(mut vm, '(set! tpr-read-problem 0)')
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `अ`
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_tpr_review_snapshot_carries_comments_directives_and_unicode_datum_tail() {
	mut vm := new()
	p := tpr_review_make(mut vm, '#;("अ😀") #t #!no-fold-case NAME', 1, 1, true, true)
	assert tpr_review_eval(mut vm, '(get-datum tpr-p)').is_true()
	saved := vm.port_position(p) or { panic(err.msg()) }
	for _ in 0 .. 2 {
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		assert tpr_review_eval(mut vm, '(symbol->string (get-datum tpr-p))').text() == 'NAME'
	}
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_pure_getter_during_pending_alias_callback_preserves_probe_ownership() {
	mut vm := new()
	p := tpr_review_make(mut vm, '#trX', 1, 1, true, true)
	assert tpr_review_print(mut vm, '(set! tpr-cap-read-at 3) (set! tpr-read-escape #t)
 (call/cc (lambda (k) (set! tpr-leave k) (get-datum tpr-p)))') == '77'
	vm.port_position(p) or { panic(err.msg()) }
	assert tpr_review_eval(mut vm, '(string-set! tpr-buffer 0 #\\r) (tpr-read-k 1)').is_true()
	assert (vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'rX'
	tpr_review_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_foreign_tokens_and_raw_values_fail_before_source_setter() {
	mut vm := new()
	p := tpr_review_make(mut vm, 'ABCD', 2, 2, true, true)
	vm.peek_char(p) or { panic(err.msg()) }
	q := vm.make_custom_textual_input_output_port('different-facade',
		vm.lookup('tpr-rx') or { panic(err.msg()) }, vm.lookup('tpr-tx') or { panic(err.msg()) },
		vm.lookup('tpr-get') or { panic(err.msg()) }, vm.lookup('tpr-set') or { panic(err.msg()) },
		boolean(false),
		read_size: 2
	) or { panic(err.msg()) }
	wrong := vm.port_position(q) or { panic(err.msg()) }
	saved := vm.port_position(p) or { panic(err.msg()) }
	if _ := vm.set_port_position(p, wrong) {
		assert false
	}
	if _ := vm.set_port_position(p, integer(0)) {
		assert false
	}
	if _ := vm.set_port_position(p, boolean(false)) {
		assert false
	}
	mut foreign := new()
	if _ := foreign.set_port_position(p, saved) {
		assert false
	}
	assert tpr_review_print(mut vm, '(list tpr-sets tpr-writes)') == '(0 0)'
	assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
	tpr_review_clean(vm, p)
	vm.close_port(q) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_tpr_review_cold_whole_vm_arena_owns_opaque_origins_snapshots_and_halfclose_state() {
	for input_first in [false, true] {
		mut region := arena.new()
		region.push()
		mut vm := new()
		p := tpr_review_make(mut vm, 'Aअ😀BC', 2, 2, true, true)
		vm.peek_char(p) or { panic(err.msg()) }
		saved := vm.port_position(p) or { panic(err.msg()) }
		vm.read_char(p) or { panic(err.msg()) }
		gc_collect()
		vm.set_port_position(p, saved) or { panic(err.msg()) }
		assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		if input_first {
			vm.close_input_port(p) or { panic(err.msg()) }
			tpr_review_eval(mut vm, '(put-string tpr-p "X")')
		} else {
			tpr_review_eval(mut vm, '(put-string tpr-p "X")')
			vm.close_output_port(p) or { panic(err.msg()) }
			assert (vm.read_char(p) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `😀`
		}
		vm.close_port(p) or { panic(err.msg()) }
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AX😀BC'
		assert tpr_review_print(mut vm, 'tpr-closes') == '1'
		tpr_review_clean(vm, p)
		region.pop()
		region.free()
	}
}
