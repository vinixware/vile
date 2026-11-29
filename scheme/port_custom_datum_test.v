module scheme

import arena

fn cdatum_eval(mut vm VM, code string) Value {
	return vm.eval(code) or { panic(err.msg()) }
}

fn cdatum_source(mut vm VM) Value {
	return cdatum_eval(mut vm, '(define last-buffer #f) (define calls 0)
	 (define (datum-source text stride)
	  (let ((index 0))
	   (make-custom-textual-input-port "datum"
	    (lambda (b s n)
	     (set! calls (+ calls 1)) (set! last-buffer b)
	     (let ((count (min stride n (- (string-length text) index))))
	      (string-copy! b s text index (+ index count))
	      (set! index (+ index count)) count))
	    (lambda () index) (lambda (p) (set! index p)) #f)))
	 datum-source')
}

fn test_custom_datum_every_boundary_matches_memory_port_and_keeps_unread_delimiters() {
	for text in [
		'42 (a) "λ😀" #t#foo',
		r'#\) #\( #\; #\" #\λ #\space ',
		r'"a\"b\\c" |A\|B| a\x3b;b ',
		"'(a b) `(a ,b ,@c) #'x #`x #,x #,@x",
		'#() #u8(1 2 255) #vu8(3 4) #U8(5)',
		'(a; ) ignored\nb #| xx #| yy |# zz |# c)',
		'(#;#;a b c #; (ignored) d)',
		'#!no-fold-case MIXED #!fold-case MIXED',
		'#;(#!no-fold-case XYZ) MIXED #!fold-case MIXED',
		'#1=(a . #1#) #(#1=(x) #1#)',
		'#trux #falZ #true #FALSE ',
		'#tr #fals',
		'a#|ignored|#b a#;z c a#!no-fold-case MIXED',
		'λ\xc2\x85😀 \xe2\x80\xa8|Ω|',
		';ignored\xc2\x85 #| λ😀 |# #; ignored 3',
	] {
		for stride in [1, 2, 3, 7, 4096] {
			mut vm := new()
			make := cdatum_source(mut vm)
			input := vm.call(make, [string_value(text), integer(stride)]) or { panic(err.msg()) }
			native := vm.open_input_string(text) or { panic(err.msg()) }
			for _ in 0 .. 40 {
				actual := vm.read(input) or { panic(text + ': ' + err.msg()) }
				expected := vm.read(native) or { panic(text + ': native: ' + err.msg()) }
				assert (write_shared(actual) or { panic(err.msg()) }) == (write_shared(expected) or { panic(err.msg()) }), text
				a := vm.peek_char(input) or { panic(err.msg()) }
				b := vm.peek_char(native) or { panic(err.msg()) }
				assert a.tag == b.tag && a.whole() == b.whole(), text
				if actual.tag == .eof { break }
			}
			assert !input.input_pointer().busy && input.input_pointer().mark == -1
		}
	}
}

fn test_custom_datum_scheme_hybrids_default_parameters_and_vile_frontend() {
	mut vm := new()
	cdatum_source(mut vm)
	assert (write(cdatum_eval(mut vm, '(define p (datum-source "1 (a) 3" 1))
	 (list (read p) (get-datum p)
	  (parameterize ((current-input-port p)) (read)))')) or { panic(err.msg()) }) == '(1 (a) 3)'
	assert (vm.eval_alt('p := datum-source("42 ", 1)\nread(p)') or { panic(err.msg()) }).whole() == 42
}

fn test_custom_datum_boolean_probe_tail_is_live_and_opaque_checkpoint_covers_both_segments() {
	mut vm := new()
	cdatum_source(mut vm)
	assert (write(cdatum_eval(mut vm, '(define p (datum-source "#trXz " 3))
	 (define first (read p)) (define saved (port-position p))
	 (string-set! last-buffer 0 #\\😀)
	 (define live (get-string-n p 4))
	 (set-port-position! p saved)
	 (list first live (get-string-n p 4))')) or { panic(err.msg()) }) == '(#t "r😀z " "rXz ")'
}

fn test_custom_datum_word_hash_probe_preserves_fold_case_and_byte_history() {
	mut vm := new()
	cdatum_source(mut vm)
	assert (write(cdatum_eval(mut vm, '(define p (datum-source "λ#!no-fold-case X" 1))
	 (list (symbol->string (read p)) (symbol->string (read p)) (eof-object? (read p)))')) or { panic(err.msg()) }) == '("λ" "X" #t)'
	p := vm.lookup('p') or { panic(err.msg()) }
	point := p.input_pointer().input_location(p.input_pointer().position)
	assert point.offset == 'λ#!no-fold-case X'.len
}

fn test_custom_datum_labels_are_fresh_mutable_graphs_and_do_not_escape_comment_namespaces() {
	mut vm := new()
	cdatum_source(mut vm)
	assert (write(cdatum_eval(mut vm, '(define p (datum-source "#1=(a . #1#) #1=(b . #1#)" 1))
	 (define a (read p)) (define b (get-datum p)) (set-car! a 42)
	 (list (eq? a (cdr a)) (eq? b (cdr b)) (eq? a b) (car a) (car b))')) or { panic(err.msg()) }) == '(#t #t #f 42 b)'
}

fn test_custom_datum_partial_alias_eof_remains_available_as_an_identifier() {
	mut vm := new()
	cdatum_source(mut vm)
	assert (write(cdatum_eval(mut vm, '(define p (datum-source "#tr" 1))
	 (list (read p) (read p) (eof-object? (read p)))')) or { panic(err.msg()) }) == '(#t r #t)'
}

fn test_custom_datum_errors_have_native_byte_locations_and_release_leases() {
	for text in [
		' λ\n  (a . )',
		' \r\n#|unterminated',
		'#; (a . )',
		'#!unknown 3',
		'#truex ',
		'#u8(256)',
		r'"\xD800;"',
		"'",
		'(#; #1=(a) #1#)',
		'#1#',
		'((a)',
		r'a\x; ',
	] {
		for stride in [1, 3, 4096] {
			mut vm := new()
			make := cdatum_source(mut vm)
			p := vm.call(make, [string_value(text), integer(stride)]) or { panic(err.msg()) }
			n := vm.open_input_string(text) or { panic(err.msg()) }
			mut expected := ''
			mut actual := ''
			for _ in 0 .. 5 {
				if v := vm.read(n) {
					if v.tag == .eof { break }
				} else {
					expected = err.msg()
					break
				}
			}
			for _ in 0 .. 5 {
				if v := vm.read(p) {
					if v.tag == .eof { break }
				} else {
					actual = err.msg()
					break
				}
			}
			assert actual == expected && actual != '', text
			assert !p.input_pointer().busy && isnil(custom_input_resource(p).active)
		}
	}
}

fn test_custom_datum_multishot_copies_private_progress_but_shares_callback_buffer_and_physical_cursor() {
	mut vm := new()
	assert (write(cdatum_eval(mut vm, '(define saved #f) (define phase 0) (define target #f)
	 (define p (make-custom-textual-input-port "capture"
	  (lambda (b s n)
	   (set! target b)
	   (if (= phase 0)
	    (begin (string-set! b s #\\() (set! phase 1) 1)
	    (if (= phase 1)
	     (begin (string-set! b s #\\A) (set! phase 2)
	      (call/cc (lambda (k) (set! saved k) 1)))
	     (begin (string-set! b s #\\)) 1)))) #f #f #f))
	 (read p)')) or { panic(err.msg()) }) == '(a)'
	gc_collect()
	cdatum_eval(mut vm, '(string-set! target 0 #\\B)')
	assert (write(vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(1)]) or { panic(err.msg()) }) or { panic(err.msg()) }) == '(b)'
	cdatum_eval(mut vm, '(string-set! target 0 #\\C)')
	assert (write(vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(1)]) or { panic(err.msg()) }) or { panic(err.msg()) }) == '(c)'
}

fn test_custom_datum_large_string_callbacks_have_linear_arena_storage() {
	mut vm := new()
	make := cdatum_source(mut vm)
	text := '"' + 'λ😀'.repeat(10000) + '"'
	p := vm.call(make, [string_value(text), integer(127)]) or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	before := region.used()
	result := vm.read(p) or { panic(err.msg()) }
	used := region.used() - before
	assert result.text() == 'λ😀'.repeat(10000)
	assert used < text.len * 20 + 262144
	region.pop()
	region.free()
}

fn test_custom_datum_depth_limit_matches_native_location_without_unbounded_host_stack() {
	mut vm := new()
	make := cdatum_source(mut vm)
	text := '('.repeat(520) + 'a' + ')'.repeat(520)
	custom := vm.call(make, [string_value(text), integer(1)]) or { panic(err.msg()) }
	native := vm.open_input_string(text) or { panic(err.msg()) }
	mut expected := ''
	if _ := vm.read(native) {
		assert false
	} else {
		expected = err.msg()
	}
	if _ := vm.read(custom) {
		assert false
	} else {
		assert err.msg() == expected
	}
	assert !custom.input_pointer().busy
}
