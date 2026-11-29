module scheme

const text_position_parent_fixture = '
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

fn text_parent_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn text_parent_print(mut vm VM, source string) string {
	return write(text_parent_eval(mut vm, source)) or { panic(err.msg()) }
}

fn text_parent_make(mut vm VM, source string, stride int, read_size int, getter bool, setter bool) Value {
	vm.eval(text_position_parent_fixture) or { panic(err.msg()) }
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

fn text_parent_clean(vm &VM, p Value) {
	assert vm.active.len == 0
	assert !p.input_pointer().busy && !p.output_pointer().busy
	resource := custom_port_resource(p)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn test_text_position_each_boolean_prefix_boundary_restores_before_shared_write() {
	for consumed in 0 .. 4 {
		mut vm := new()
		p := text_parent_make(mut vm, '#falsX_', 1, 1, true, true)
		assert !text_parent_eval(mut vm, '(get-datum tpr-p)').is_true()
		vm.read_string(p, consumed) or { panic(err.msg()) }
		token := vm.port_position(p) or { panic(err.msg()) }
		// Restoring repeatedly must keep both the prefix map and the live tail.
		for _ in 0 .. 2 {
			vm.set_port_position(p, token) or { panic(err.msg()) }
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == '#falsX_'[2 + consumed]
		}
		vm.set_port_position(p, token) or { panic(err.msg()) }
		text_parent_eval(mut vm, '(put-string tpr-p "!")')
		mut expected := '#falsX_'.bytes()
		expected[2 + consumed] = u8(`!`)
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == expected.bytestr()
		text_parent_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_text_position_word_hash_rollback_keeps_the_hash_and_live_tail_coordinates() {
	for consumed in [0, 1] {
		mut vm := new()
		p := text_parent_make(mut vm, 'a#!no-fold-case BCD', 1, 1, true, true)
		assert text_parent_print(mut vm, '(get-datum tpr-p)') == 'a'
		vm.read_string(p, consumed) or { panic(err.msg()) }
		token := vm.port_position(p) or { panic(err.msg()) }
		vm.read_char(p) or { panic(err.msg()) }
		vm.set_port_position(p, token) or { panic(err.msg()) }
		text_parent_eval(mut vm, '(put-string tpr-p "X")')
		mut expected := 'a#!no-fold-case BCD'.bytes()
		expected[1 + consumed] = u8(`X`)
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == expected.bytestr()
		text_parent_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_text_position_eof_probe_switches_to_eof_origin_after_prefix_consumption() {
	for consume in [false, true] {
		mut vm := new()
		p := text_parent_make(mut vm, '#tr', 1, 1, true, true)
		assert text_parent_eval(mut vm, '(get-datum tpr-p)').is_true()
		if consume {
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `r`
		}
		// Extend backing storage after EOF to make a write at the end visible.
		text_parent_eval(mut vm, '(set! tpr-text (string-append tpr-text "Q")) (put-string tpr-p "!")')
		assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == if consume {
			'#tr!'
		} else {
			'#t!Q'
		}
		text_parent_clean(vm, p)
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_text_position_live_utf8_width_change_uses_source_characters_for_alignment() {
	mut vm := new()
	p := text_parent_make(mut vm, 'Aअ😀BCD', 4, 4, true, true)
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
	text_parent_eval(mut vm, '(string-set! tpr-buffer 1 #\\λ)')
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	text_parent_eval(mut vm, '(put-string tpr-p "X")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AअXBCD'
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `B`
	text_parent_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_text_position_failed_hidden_read_can_observe_and_explicitly_recover_physical_frontier() {
	mut vm := new()
	p := text_parent_make(mut vm, 'Aअ😀B', 2, 2, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	text_parent_eval(mut vm, '(set! tpr-read-problem 1)')
	if _ := vm.eval('(put-string tpr-p "X")') {
		assert false
	}
	if _ := vm.read_char(p) {
		assert false
	}
	if _ := vm.eval('(put-string tpr-p "Y")') {
		assert false
	}
	// The seek succeeded at origin0; its first hidden read failed. A getter can
	// observe that current physical frontier, but only explicit set recovers IO.
	recovery := vm.port_position(p) or { panic(err.msg()) }
	text_parent_eval(mut vm, '(set! tpr-read-problem 0)')
	vm.set_port_position(p, recovery) or { panic(err.msg()) }
	text_parent_eval(mut vm, '(put-string tpr-p "Z")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'Zअ😀B'
	assert text_parent_print(mut vm, 'tpr-writes') == '1'
	text_parent_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_text_position_bad_getter_arity_releases_busy_and_preserves_cached_character() {
	for result in ['(values)', '(values 1 2)'] {
		mut vm := new()
		p := text_parent_make(mut vm, 'ABCD', 2, 2, true, true)
		// A fresh port uses the invalid getter; cache is not fabricated on error.
		bad := vm.eval('(lambda () ${result})') or { panic(err.msg()) }
		q := vm.make_custom_textual_input_output_port('bad-arity',
			vm.lookup('tpr-rx') or { panic(err.msg()) },
			vm.lookup('tpr-tx') or { panic(err.msg()) }, bad,
			vm.lookup('tpr-set') or { panic(err.msg()) }, boolean(false),
			read_size: 2
		) or { panic(err.msg()) }
		if _ := vm.port_position(q) {
			assert false
		}
		if _ := vm.peek_char(q) {
			assert false
		}
		assert text_parent_print(mut vm, '(list tpr-reads tpr-writes tpr-sets)') == '(0 0 0)'
		text_parent_clean(vm, q)
		assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
		vm.close_port(q) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_text_position_stale_getter_after_seek_cannot_publish_old_snapshot() {
	mut vm := new()
	p := text_parent_make(mut vm, 'ABCD', 2, 2, true, true)
	vm.peek_char(p) or { panic(err.msg()) }
	token := vm.port_position(p) or { panic(err.msg()) }
	text_parent_eval(mut vm, '(set! tpr-cap-get #t) (port-position tpr-p)')
	vm.set_port_position(p, token) or { panic(err.msg()) }
	vm.peek_char(p) or { panic(err.msg()) }
	if _ := vm.eval('(tpr-get-k tpr-get-token)') {
		assert false
	}
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
	text_parent_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn text_parent_depth(mut vm VM, _args []Value) !Value {
	return integer(vm.active.len)
}

fn test_text_position_origin_alignment_and_writer_callbacks_share_one_machine() {
	mut vm := new()
	vm.register('position-depth', text_parent_depth) or { panic(err.msg()) }
	original := text_parent_make(mut vm, 'Aअ😀BC', 2, 2, true, true)
	vm.close_port(original) or { panic(err.msg()) }
	vm.eval('(define maximum-depth 0)
 (define (record-depth) (set! maximum-depth (max maximum-depth (position-depth))))') or { panic(err.msg()) }
	rx := vm.eval('(lambda (b s n) (record-depth) (tpr-rx b s n))') or { panic(err.msg()) }
	tx := vm.eval('(lambda (b s n) (record-depth) (tpr-tx b s n))') or { panic(err.msg()) }
	get := vm.eval('(lambda () (record-depth) (tpr-get))') or { panic(err.msg()) }
	set := vm.eval('(lambda (pos) (record-depth) (tpr-set pos))') or { panic(err.msg()) }
	p := vm.make_custom_textual_input_output_port('depth', rx, tx, get, set, boolean(false),
		read_size: 2
	) or { panic(err.msg()) }
	vm.define('depth-p', p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
	text_parent_eval(mut vm, '(put-string depth-p "X")')
	assert text_parent_print(mut vm, '(list maximum-depth tpr-text)') == '(1 "AX😀BC")'
	text_parent_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_text_position_hidden_read_callback_multishot_retains_private_future_writes() {
	mut vm := new()
	p := text_parent_make(mut vm, 'ABCDEFGH', 4, 4, true, true)
	vm.read_char(p) or { panic(err.msg()) }
	// Rewind to origin0 and capture AFTER the hidden raw read physically accepts
	// A. Replaying its acknowledgment repeats future writes at the current end.
	text_parent_eval(mut vm, '(set! tpr-cap-read-at 1) (put-string tpr-p "X")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXCDEFGH'
	text_parent_eval(mut vm, '(tpr-read-k 1)')
	text_parent_eval(mut vm, '(tpr-read-k 1)')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXXXEFGH'
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `E`
	text_parent_eval(mut vm, '(put-string tpr-p "Y")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXXXEYGH'
	text_parent_clean(vm, p)
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_text_position_hidden_setter_callback_multishot_does_not_rewind_its_physical_seek() {
	mut vm := new()
	p := text_parent_make(mut vm, 'ABCDEFGHIJ', 4, 4, true, true)
	// Build a second facade before reading so its checked setter captures after
	// the actual external seek, as an ordinary Scheme callback is allowed to do.
	set := vm.eval('(lambda (pos) (tpr-set pos)
 (call/cc (lambda (k) (set! tpr-get-k k) 0)))') or { panic(err.msg()) }
	q := vm.make_custom_textual_input_output_port('setter-replay',
		vm.lookup('tpr-rx') or { panic(err.msg()) }, vm.lookup('tpr-tx') or { panic(err.msg()) },
		vm.lookup('tpr-get') or { panic(err.msg()) }, set, boolean(false),
		read_size: 4
	) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	vm.define('setter-p', q) or { panic(err.msg()) }
	vm.read_char(q) or { panic(err.msg()) }
	text_parent_eval(mut vm, '(put-string setter-p "X")')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXCDEFGHIJ'
	// Same setter request's callback result is replayed; the future raw prefix
	// read and writer run again from current backend2, then4.
	text_parent_eval(mut vm, '(tpr-get-k 0)')
	text_parent_eval(mut vm, '(tpr-get-k 0)')
	assert (vm.lookup('tpr-text') or { panic(err.msg()) }).text() == 'AXCXEXGHIJ'
	assert (vm.read_char(q) or { panic(err.msg()) }).whole() == `G`
	text_parent_clean(vm, q)
	vm.close_port(q) or { panic(err.msg()) }
}
