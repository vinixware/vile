module scheme

import arena
import lexer
import reader

// Independent io48 review fixture for the forthcoming resumable datum driver.
// Authored without compiling/running. No helper from another test file is used.
fn cdm_review_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cdm_review_symbol_names(mut vm VM, source string) []string {
	mut value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	mut names := []string{}
	for _ in 0 .. 3 {
		if value.tag == .nil { return names }
		assert value.tag == .pair
		names << value.pair_pointer().car.symbol_name() or { panic(err.msg()) }
		value = value.pair_pointer().cdr
	}
	panic('expected a proper list of at most2 symbols')
}

fn cdm_review_port(mut vm VM, source string, stride int, read_size int, forbid_eof bool) Value {
	vm.define('cdm-text', string_value(source)) or { panic(err.msg()) }
	vm.define('cdm-stride', integer(stride)) or { panic(err.msg()) }
	vm.define('cdm-forbid-eof', boolean(forbid_eof)) or { panic(err.msg()) }
	vm.define('cdm-calls', integer(0)) or { panic(err.msg()) }
	vm.define('cdm-buffer', boolean(false)) or { panic(err.msg()) }
	callback := vm.eval('(let ((text cdm-text) (stride cdm-stride) (forbid cdm-forbid-eof) (index 0))
 (lambda (b s n) (set! cdm-calls (+ cdm-calls 1)) (set! cdm-buffer b)
  (let ((count (min n stride (- (string-length text) index))))
   (if (and forbid (= count 0)) (car 0))
   (string-copy! b s text index (+ index count))
   (set! index (+ index count)) count)))') or { panic(err.msg()) }
	return vm.make_custom_textual_input_port('independent-datum', callback, boolean(false),
		boolean(false), boolean(false),
		read_size: read_size
	) or { panic(err.msg()) }
}

fn cdm_review_read(mut vm VM, port Value, entry int) !Value {
	if entry == 0 { return vm.read(port) }
	return vm.call(vm.lookup(if entry == 1 { 'get-datum' } else { 'read' })!, [port])
}

fn cdm_review_clean(vm &VM, port Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert !port.input_pointer().busy && port.input_pointer().mark == -1
	resource := custom_input_resource(port)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn cdm_review_all(mut vm VM, port Value, entry int) []string {
	mut out := []string{}
	for _ in 0 .. 128 {
		value := cdm_review_read(mut vm, port, entry) or { panic(err.msg()) }
		if value.tag == .eof { return out }
		out << write_shared(value) or { panic(err.msg()) }
	}
	panic('datum fixture unexpectedly produced more than128 forms')
}

struct CdmReviewError {
	kind       string
	message    string
	offset     int
	line       int
	column     int
	incomplete bool
}

fn cdm_review_error_info(err IError) CdmReviewError {
	if err is lexer.LexError {
		return CdmReviewError{'lexer', err.message, err.offset, err.line, err.column, err.incomplete}
	}
	if err is reader.ReadError {
		return CdmReviewError{'reader', err.message, err.offset, err.line, err.column, err.incomplete}
	}
	if err is EvalError {
		return CdmReviewError{'eval', err.message, err.offset, err.line, err.column, false}
	}
	return CdmReviewError{ kind: 'other', message: err.msg() }
}

fn cdm_review_failure(mut vm VM, port Value, entry int) CdmReviewError {
	if _ := cdm_review_read(mut vm, port, entry) {
		panic('malformed input unexpectedly succeeded')
	} else {
		return cdm_review_error_info(err)
	}
}

fn cdm_review_busy(mut vm VM, args []Value) !Value {
	for name in ['read', 'get-datum', 'read-char', 'close-port'] {
		if _ := vm.call(vm.lookup(name)!, [args[0]]) {
			return failure('datum callback reentered same resource through ${name}')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !args[0].input_pointer().busy { return failure('nested error released datum lease') }
	}
	return boolean(true)
}

fn test_cdm_review_one_character_chunks_match_native_memory_port_for_all_datum_shapes() {
	for source in [
		'42 #e1.50 #xdead #e1/3 ',
		'() (a b . c) #() #(1 "λ😀" (a . b)) #u8(0 255 #x41) #vu8(1 2)',
		"'(a) `(a ,b ,@c) #'x #`(x #,y #,@z)",
		r'#\space #\λ #\x1f600 #\) #\( #\; #\" ',
		r'|λ\x1f600;\|x| a\x3bb;b αβ 𐐀 ',
		'#!no-fold-case A #!fold-case B #!no-fold-case |MiXeD|',
		'; ignored ) " #t\r\n (a #t#f) #| outer #| inner |# end |# 9 ',
	] {
		for entry in 0 .. 3 {
			mut vm := new()
			native := vm.open_input_string(source) or { panic(err.msg()) }
			expected := cdm_review_all(mut vm, native, entry)
			custom := cdm_review_port(mut vm, source, 1, 3, false)
			assert cdm_review_all(mut vm, custom, entry) == expected, '${source}: entry${entry}'
			cdm_review_clean(vm, custom)
			vm.close_input_port(custom) or { panic(err.msg()) }
			vm.close_input_port(native) or { panic(err.msg()) }
		}
	}
}

fn test_cdm_review_quoted_escapes_inline_hex_nul_unicode_and_backslash_parity() {
	mut vm := new()
	for left in 0 .. 5 {
		for right in 0 .. 4 {
			text := '\\'.repeat(left) + '"λ😀\x00\n' + '\\'.repeat(right)
			source := (write(string_value(text)) or { panic(err.msg()) }) + '#t '
			port := cdm_review_port(mut vm, source, 1, 1, false)
			assert (vm.read(port) or { panic(err.msg()) }).text() == text
			assert (vm.call(vm.lookup('get-datum') or { panic(err.msg()) }, [port]) or { panic(err.msg()) }).is_true()
			assert (vm.read(port) or { panic(err.msg()) }).tag == .eof
			vm.close_input_port(port) or { panic(err.msg()) }
		}
	}
	for source in [r'"\x3bb;\x1f600;\x0;"', '"a\\\n   b"', '"a\\\r\n\t b"'] {
		native := vm.open_input_string(source) or { panic(err.msg()) }
		custom := cdm_review_port(mut vm, source, 1, 2, false)
		assert (vm.read(custom) or { panic(err.msg()) }).text() == (vm.read(native) or { panic(err.msg()) }).text()
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(native) or { panic(err.msg()) }
	}
}

fn test_cdm_review_short_boolean_adjacency_and_bounded_long_alias_lookahead() {
	mut vm := new()
	port := cdm_review_port(mut vm, '#t#foo #Trux #fa #TRUE #False ', 1, 1, false)
	assert cdm_review_all(mut vm, port, 0) == ['#t', '#f', 'oo', '#t', 'rux', '#f', 'a', '#t',
		'#f']
	cdm_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
	for source in ['#truex ', '#false#t ', '#TRUEλ '] {
		native := vm.open_input_string(source) or { panic(err.msg()) }
		custom := cdm_review_port(mut vm, source, 1, 1, false)
		assert cdm_review_failure(mut vm, custom, 0) == cdm_review_failure(mut vm, native, 0)
		cdm_review_clean(vm, custom)
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(native) or { panic(err.msg()) }
	}
}

fn test_cdm_review_complete_self_delimiting_data_do_not_read_past_required_lookahead() {
	for source in ['()', '(1 2)', '#(1)', '"λ😀"', "'(a)", '#t ', '#F ', '#true ', '42 ', 'name ',
		r'#\space '] {
		mut vm := new()
		port := cdm_review_port(mut vm, source, 1, 1, true)
		assert (vm.read(port) or { panic('${source}: ${err.msg()}') }).tag != .eof
		assert (vm.lookup('cdm-calls') or { panic(err.msg()) }).whole() == unicode_length(source)
		cdm_review_clean(vm, port)
		vm.close_input_port(port) or { panic(err.msg()) }
	}
}

fn test_cdm_review_nested_atmosphere_comments_and_label_namespaces_match_native() {
	for source in [
		'#;#;a b kept',
		'#;(#1# #1=(x)) kept #;#u8(1 2) 9 ',
		'#1=(a #;#1=(ignored) . #1#) #1=#(#1#)',
		"#!no-fold-case #;#'#;discard Gone #'#;skip KePt 99 #,@#;x Y 100",
		'#| " ; #| nested λ |# still ignored |# ; discard\u2029 (a #;(b . c) d)',
	] {
		mut vm := new()
		native := vm.open_input_string(source) or { panic(err.msg()) }
		expected := cdm_review_all(mut vm, native, 0)
		custom := cdm_review_port(mut vm, source, 1, 1, false)
		assert cdm_review_all(mut vm, custom, 1) == expected, source
		cdm_review_clean(vm, custom)
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(native) or { panic(err.msg()) }
	}
}

fn test_cdm_review_directives_inside_discarded_packets_persist_between_reads() {
	mut vm := new()
	port := cdm_review_port(mut vm, '#!no-fold-case A #;#!fold-case B C #!no-fold-case |MiXeD| D ', 1, 1, false)
	for expected in ['A', 'c', 'MiXeD', 'D'] {
		assert (vm.read(port) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == expected
	}
	assert port.input_pointer().no_fold
	assert (vm.read(port) or { panic(err.msg()) }).tag == .eof
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cdm_review_atmosphere_only_and_discarded_datums_return_eof_with_final_fold_state() {
	for source in ['', ' \t\r\n', '; EOF λ', '#| outer #| inner |# done |#', '#!no-fold-case #;ignored',
		'#;#;a b'] {
		mut vm := new()
		native := vm.open_input_string(source) or { panic(err.msg()) }
		custom := cdm_review_port(mut vm, source, 1, 1, false)
		assert (vm.read(native) or { panic(err.msg()) }).tag == .eof
		assert (vm.read(custom) or { panic(err.msg()) }).tag == .eof
		assert custom.input_pointer().no_fold == native.input_pointer().no_fold
		reads := (vm.lookup('cdm-calls') or { panic(err.msg()) }).whole()
		assert (vm.read(custom) or { panic(err.msg()) }).tag == .eof
		assert (vm.lookup('cdm-calls') or { panic(err.msg()) }).whole() == reads
		cdm_review_clean(vm, custom)
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(native) or { panic(err.msg()) }
	}
}

fn test_cdm_review_every_abbreviation_keeps_operand_after_datum_comments() {
	for index, prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
		mut vm := new()
		port := cdm_review_port(mut vm, prefix + '#;discard kept 9 ', 1, 1, false)
		value := vm.read(port) or { panic(err.msg()) }
		assert value.pair_pointer().car.symbol_name() or { panic(err.msg()) } == [
			'quote',
			'quasiquote',
			'unquote',
			'unquote-splicing',
			'syntax',
			'quasisyntax',
			'unsyntax',
			'unsyntax-splicing',
		][index]
		assert value.pair_pointer().cdr.pair_pointer().car.symbol_name() or { panic(err.msg()) } == 'kept'
		assert (vm.read(port) or { panic(err.msg()) }).whole() == 9
		assert (vm.read(port) or { panic(err.msg()) }).tag == .eof
		cdm_review_clean(vm, port)
		vm.close_input_port(port) or { panic(err.msg()) }
	}
}

fn test_cdm_review_graph_identity_forward_aliases_cycles_and_per_datum_namespace() {
	mut vm := new()
	port := cdm_review_port(mut vm, '(#2# #1=#2# #2="same" #3=#u8(1 2) #3#) #1=(a . #1#) #1=#(#1#) #1# ', 1, 1, false)
	vm.define('cdm-p', port) or { panic(err.msg()) }
	assert cdm_review_eval(mut vm, '(define cdm-data (get-datum cdm-p))
 (list (eq? (car cdm-data) (cadr cdm-data)) (eq? (car cdm-data) (caddr cdm-data))
       (eq? (list-ref cdm-data 3) (list-ref cdm-data 4)))') == '(#t #t #t)'
	pair := vm.read(port) or { panic(err.msg()) }
	assert eqv(pair, pair.pair_pointer().cdr)
	vector := vm.read(port) or { panic(err.msg()) }
	assert eqv(vector, vector.vector_pointer().items[0])
	failure_info := cdm_review_failure(mut vm, port, 0)
	assert failure_info.message.contains('undefined datum label')
	cdm_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cdm_review_malformed_frames_match_native_error_payloads_and_absolute_byte_locations() {
	for bad in ['(', '"unterminated', "'", "'#;discard", "#' #;#|unfinished", '#\\', '#', ')',
		'(1 . 2 3)', '(1 .)', '#(1 . 2)', '1/0 ', '"bad\\q"', '|bad\\x;|', '#u8(1 256)', '#1=#1#',
		'(#1=#2# #2=#1#)', '(#0=1 #00=2)', '#;(#1#) kept', '#1=(a #;#1# . #1#)', '#;', '#;#;a',
		'#;(a . b c)', '#!unknown', '#| outer #| inner |#', '#truex '] {
		mut vm := new()
		source := 'λ\r\n  ' + bad
		native := vm.open_input_string(source) or { panic(err.msg()) }
		custom := cdm_review_port(mut vm, source, 1, 2, false)
		assert (vm.read(native) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
		assert (vm.read(custom) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
		expected := cdm_review_failure(mut vm, native, 0)
		actual := cdm_review_failure(mut vm, custom, 0)
		assert actual == expected, '${bad}: ${actual} versus ${expected}'
		cdm_review_clean(vm, custom)
		vm.close_input_port(custom) or { panic(err.msg()) }
		vm.close_input_port(native) or { panic(err.msg()) }
	}
}

fn test_cdm_review_mixed_scalar_and_datum_reads_keep_crnel_and_utf8_byte_location() {
	mut vm := new()
	prefix := 'α\r\u0085;ignored\u2028 42\r\n  '
	port := cdm_review_port(mut vm, prefix + '#u8(1 256)', 1, 1, false)
	assert (vm.read_char(port) or { panic(err.msg()) }).whole() == `α`
	assert (vm.read(port) or { panic(err.msg()) }).whole() == 42
	err := cdm_review_failure(mut vm, port, 0)
	assert err.kind == 'eval' && err.offset == prefix.len + 6 && err.line == 4 && err.column == 9
	cdm_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cdm_review_scheme_read_and_get_datum_keep_native_error_conversion() {
	for entry in [1, 2] {
		for source in ['(a .)', '"bad\\q"', '#|unfinished'] {
			mut vm := new()
			native := vm.open_input_string(source) or { panic(err.msg()) }
			custom := cdm_review_port(mut vm, source, 1, 1, false)
			assert cdm_review_failure(mut vm, custom, entry) == cdm_review_failure(mut vm, native, entry)
			cdm_review_clean(vm, custom)
			vm.close_input_port(custom) or { panic(err.msg()) }
			vm.close_input_port(native) or { panic(err.msg()) }
		}
	}
}

fn test_cdm_review_buffered_tail_live_width_mutation_and_finished_datum_storage_are_independent() {
	mut vm := new()
	port := cdm_review_port(mut vm, '()"λ"Z ', 64, 64, false)
	assert (vm.read(port) or { panic(err.msg()) }).tag == .nil
	vm.eval('(string-set! cdm-buffer 3 #\\😀)') or { panic(err.msg()) }
	text := vm.read(port) or { panic(err.msg()) }
	assert text.text() == '😀'
	vm.eval('(string-set! cdm-buffer 3 #\\λ)') or { panic(err.msg()) }
	assert (vm.read(port) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'z'
	assert (vm.read(port) or { panic(err.msg()) }).tag == .eof
	gc_collect()
	assert text.text() == '😀'
	vm.define('cdm-result', text) or { panic(err.msg()) }
	assert cdm_review_eval(mut vm, '(string-set! cdm-result 0 #\\X) cdm-result') == '"X"'
	assert (vm.lookup('cdm-calls') or { panic(err.msg()) }).whole() == 2
	cdm_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cdm_review_same_resource_read_reentry_and_nested_other_datum_port_preserve_leases() {
	mut vm := new()
	vm.register('cdm-busy', cdm_review_busy) or { panic(err.msg()) }
	q := cdm_review_port(mut vm, '42 ', 1, 1, false)
	vm.define('cdm-q', q) or { panic(err.msg()) }
	assert cdm_review_eval(mut vm, '(define cdm-p #f) (define cdm-index 0) (define cdm-nested #f)
 (set! cdm-p (make-custom-textual-input-port "nested-datum"
  (lambda (b s n) (cdm-busy cdm-p)
   (if (= cdm-index 0) (set! cdm-nested (get-datum cdm-q)))
   (if (= cdm-index 3) 0
    (begin (string-set! b s (string-ref "(1)" cdm-index)) (set! cdm-index (+ cdm-index 1)) 1))) #f #f #f))
 (list (get-datum cdm-p) cdm-nested)') == '((1) 42)'
	p := vm.lookup('cdm-p') or { panic(err.msg()) }
	cdm_review_clean(vm, p)
	cdm_review_clean(vm, q)
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.close_input_port(q) or { panic(err.msg()) }
}

fn test_cdm_review_multishot_capture_keeps_framed_prefix_private_and_pending_string_shared() {
	mut vm := new()
	assert cdm_review_symbol_names(mut vm, '(define cdm-calls 0) (define cdm-saved #f) (define cdm-buffer #f)
 (define cdm-p (make-custom-textual-input-port "datum-capture"
  (lambda (b s n) (set! cdm-calls (+ cdm-calls 1)) (set! cdm-buffer b)
   (string-set! b s (if (= cdm-calls 1) #\\( (if (= cdm-calls 2) #\\a
    (if (= cdm-calls 3) #\\space (if (= cdm-calls 4) #\\λ #\\))))))
   (if (= cdm-calls 4) (call/cc (lambda (k) (set! cdm-saved k) 1)) 1)) #f #f #f))
 (get-datum cdm-p)') == ['a', 'λ']
	vm.eval('(string-set! cdm-buffer 0 #\\अ)') or { panic(err.msg()) }
	gc_collect()
	assert cdm_review_symbol_names(mut vm, '(cdm-saved 1)') == ['a', 'अ']
	vm.eval('(string-set! cdm-buffer 0 #\\Ω)') or { panic(err.msg()) }
	assert cdm_review_symbol_names(mut vm, '(cdm-saved 1)') == ['a', 'ω']
	p := vm.lookup('cdm-p') or { panic(err.msg()) }
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdm_review_callback_wind_escape_intervening_scalar_read_and_resume_partial_frame() {
	mut vm := new()
	assert cdm_review_eval(mut vm, '(define cdm-calls 0) (define cdm-saved #f) (define cdm-leave #f)
 (define cdm-buffer #f) (define cdm-events (quote ()))
 (define cdm-p (make-custom-textual-input-port "datum-wind"
  (lambda (b s n) (set! cdm-calls (+ cdm-calls 1)) (set! cdm-buffer b)
   (string-set! b s (if (= cdm-calls 1) #\\( (if (= cdm-calls 2) #\\λ #\\))))
   (if (= cdm-calls 2)
    (dynamic-wind
     (lambda () (set! cdm-events (cons (quote before) cdm-events)))
     (lambda () (call/cc (lambda (k) (set! cdm-saved k) (cdm-leave 17))) 1)
     (lambda () (set! cdm-events (cons (quote after) cdm-events)))) 1)) #f #f #f))
 (call/cc (lambda (escape) (set! cdm-leave escape) (read cdm-p)))') == '17'
	p := vm.lookup('cdm-p') or { panic(err.msg()) }
	cdm_review_clean(vm, p)
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `)`
	vm.eval('(string-set! cdm-buffer 0 #\\λ)') or { panic(err.msg()) }
	assert cdm_review_symbol_names(mut vm, '(cdm-saved 1)') == ['λ']
	assert cdm_review_eval(mut vm, '(reverse cdm-events)') == '(before after before after)'
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdm_review_graph_materialization_is_fresh_under_repeated_close_character_capture() {
	mut vm := new()
	vm.eval('(define cdm-index 0) (define cdm-saved #f) (define cdm-text "#1=(a . #1#)")
 (define cdm-p (make-custom-textual-input-port "graph-capture"
  (lambda (b s n) (string-set! b s (string-ref cdm-text cdm-index))
   (set! cdm-index (+ cdm-index 1))
   (if (= cdm-index (string-length cdm-text))
    (call/cc (lambda (k) (set! cdm-saved k) 1)) 1)) #f #f #f))') or { panic(err.msg()) }
	p := vm.lookup('cdm-p') or { panic(err.msg()) }
	first := vm.read(p) or { panic(err.msg()) }
	assert eqv(first, first.pair_pointer().cdr)
	vm.call(vm.lookup('set-car!') or { panic(err.msg()) }, [first, integer(99)]) or { panic(err.msg()) }
	second := vm.eval('(cdm-saved 1)') or { panic(err.msg()) }
	assert !eqv(first, second) && eqv(second, second.pair_pointer().cdr)
	assert second.pair_pointer().car.symbol_name() or { panic(err.msg()) } == 'a'
	assert first.pair_pointer().car.whole() == 99
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdm_review_callback_error_discards_only_failed_operation_frame_and_next_read_can_recover() {
	mut vm := new()
	vm.eval('(define cdm-calls 0)
 (define cdm-p (make-custom-textual-input-port "datum-error"
  (lambda (b s n) (set! cdm-calls (+ cdm-calls 1))
   (if (= cdm-calls 1) (begin (string-set! b s #\\() 1)
    (if (= cdm-calls 2) (car 0)
     (if (= cdm-calls 3) (begin (string-copy! b s "42 ") 3) 0)))) #f #f #f))') or { panic(err.msg()) }
	p := vm.lookup('cdm-p') or { panic(err.msg()) }
	if _ := vm.read(p) {
		assert false
	}
	cdm_review_clean(vm, p)
	assert (vm.read(p) or { panic(err.msg()) }).whole() == 42
	assert (vm.read(p) or { panic(err.msg()) }).tag == .eof
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn test_cdm_review_implicit_current_input_uses_parameter_location_after_name_rebinding() {
	mut vm := new()
	p := cdm_review_port(mut vm, '1 2 3 ', 1, 1, false)
	vm.define('cdm-p', p) or { panic(err.msg()) }
	assert cdm_review_eval(mut vm, '(define cdm-current current-input-port) (define current-input-port 17)
 (parameterize ((cdm-current cdm-p)) (list (read) (read) (get-datum cdm-p)))') == '(1 2 3)'
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}

fn cdm_review_capture_usage(count int) int {
	mut vm := new()
	vm.eval('(define cdm-saved (quote ())) (define cdm-index 0)') or { panic(err.msg()) }
	vm.define('cdm-count', integer(count)) or { panic(err.msg()) }
	callback := vm.eval('(lambda (b s n)
 (string-set! b s (if (or (= cdm-index 0) (= cdm-index (+ cdm-count 1))) #\\" #\\λ))
 (set! cdm-index (+ cdm-index 1))
 (call/cc (lambda (k) (set! cdm-saved (cons k cdm-saved)) 1)))') or { panic(err.msg()) }
	read_proc := vm.lookup('get-datum') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_textual_input_port('datum-linear', callback, boolean(false),
		boolean(false), boolean(false),
		read_size: 1
	) or { panic(err.msg()) }
	before := region.used()
	result := vm.call(read_proc, [p]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.text() == 'λ'.repeat(count)
	vm.define('cdm-saved', nil_value()) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
	return used
}

fn test_cdm_review_retaining_every_refill_capture_keeps_framed_prefix_allocation_linear() {
	small := cdm_review_capture_usage(128)
	large := cdm_review_capture_usage(512)
	assert large < small * 6, 'datum capture allocation grew from ${small} to ${large}'
}

fn test_cdm_review_long_leading_atmosphere_is_not_retained_as_port_buffer_and_quoted_result_owns_storage() {
	mut vm := new()
	text := 'λ😀'.repeat(2048)
	p := cdm_review_port(mut vm, ';' + 'x'.repeat(4096) + '\n"' + text + '" 42 ', 1, 1, false)
	result := vm.read(p) or { panic(err.msg()) }
	assert result.text() == text
	assert p.input_pointer().buffer.cap <= 65536
	assert (vm.read(p) or { panic(err.msg()) }).whole() == 42
	assert (vm.read(p) or { panic(err.msg()) }).tag == .eof
	gc_collect()
	assert result.text() == text
	cdm_review_clean(vm, p)
	vm.close_input_port(p) or { panic(err.msg()) }
}
