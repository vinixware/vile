module scheme

fn indexed_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_vector_and_string_mapping_support_multiple_inputs_and_stop_at_the_shortest() {
	for source, expected in {
		'(vector-map + #(1 2 3) #(10 20 30 40))':                           '#(11 22 33)'
		'(vector-map (lambda (x) (* x x)) #(1 2 3))':                       '#(1 4 9)'
		'(vector-map + #() #(1))':                                          '#()'
		'(string-map char-upcase "aBc")':                                   '"ABC"'
		'(string-map (lambda (a b) b) "abcde" "λ😀")':                      '"λ😀"'
		'(string-map char-upcase "")':                                      '""'
		'(map + (quote (1 2 3)) (quote (10 20)))':                          '(11 22)'
		'(map + (quote ()) (quote (1 2)))':                                 '()'
		'(let ((x (list 1))) (set-cdr! x x) (map + x (quote (10 20 30))))': '(11 21 31)'
		'(let ((x (list 1))) (set-cdr! x x) (map + (quote (10 20 30)) x))': '(11 21 31)'
	} {
		assert indexed_text(source) == expected, source
	}
}

fn test_indexed_for_each_preserves_order_and_ignores_all_callback_results() {
	assert indexed_text('(let ((out (list)))
		(vector-for-each (lambda (a b) (set! out (cons (+ a b) out)) (values 1 2))
		  #(1 2 3) #(10 20)) (reverse out))') == '(11 22)'
	assert indexed_text('(let ((out (list)))
		(string-for-each (lambda (ch) (set! out (cons ch out)) (values)) "aλ😀")
		(reverse out))') == r'(#\a #\λ #\😀)'
	mut vm := new()
	for source in ['(vector-for-each + #())', '(string-for-each + "")',
		'(for-each + (quote ()) (quote (1 2)))'] {
		assert vm.eval(source) or { panic(err) }.kind() == .unspecified
	}
}

fn test_mapping_results_are_fresh_mutable_and_do_not_alias_their_input_storage() {
	assert indexed_text('(define a (vector 1 2 3)) (define b (vector-map (lambda (x) x) a))
		(vector-set! b 0 42) (list a b)') == '(#(1 2 3) #(42 2 3))'
	assert indexed_text(r'(define a (string-copy "aλ😀"))
		(define b (string-map (lambda (x) x) a))
		(string-set! b 0 #\x) (list a b)') == '("aλ😀" "xλ😀")'
}

fn test_vector_map_continuations_preserve_results_and_prefixes_across_multiple_returns() {
	mut vm := new()
	first := vm.eval('(define saved (list))
		(vector-map (lambda (x) (call/cc (lambda (k) (set! saved (cons k saved)) x))) #(1 2 3))') or { panic(err) }
	vm.define('first', first) or { panic(err) }
	vm.eval('(define last-k (car saved)) (define middle-k (cadr saved)) (define first-k (caddr saved))
		(vector-set! first 0 99)') or { panic(err) }
	for source, expected in {
		'(middle-k 20)': '#(1 20 3)'
		'(first-k 10)':  '#(10 2 3)'
		'(last-k 30)':   '#(1 2 30)'
	} {
		gc_collect()
		assert write(vm.eval(source) or { panic(err) }) or { panic(err) } == expected
	}
	assert write(first) or { panic(err) } == '#(99 2 3)'
	assert vm.active.len == 0
}

fn test_string_map_continuations_preserve_unicode_results_and_resume_after_external_edits() {
	mut vm := new()
	first := vm.eval(r'(define saved #f) (define input (string-copy "abcd"))
		(string-map (lambda (ch) (if (char=? ch #\b)
		  (call/cc (lambda (k) (set! saved k) ch)) ch)) input)') or { panic(err) }
	vm.define('first', first) or { panic(err) }
	vm.eval(r'(string-set! first 0 #\z) (string-set! input 0 #\😀)') or { panic(err) }
	gc_collect()
	assert write(vm.eval(r'(saved #\λ)') or { panic(err) }) or { panic(err) } == '"aλcd"'
	assert write(vm.eval(r'(saved #\😀)') or { panic(err) }) or { panic(err) } == '"a😀cd"'
	assert first.as_string() or { panic(err) } == 'zbcd'
}

fn test_unicode_iterators_refresh_offsets_after_same_size_and_variable_size_edits() {
	assert indexed_text('(define s (string-copy "aλb")) (define n 0)
		(string-map (lambda (ch) (if (= n 0) (string-copy! s 0 "λa"))
		  (set! n (+ n 1)) ch) s)') == '"aab"'
	assert indexed_text(r'(define s (string-copy "abcd")) (define n 0)
		(string-map (lambda (ch) (if (= n 0) (string-set! s 0 #\😀))
		  (set! n (+ n 1)) ch) s)') == '"abcd"'
	assert indexed_text(r'(define s (string-copy "abcd")) (define n 0)
		(string-map (lambda (ch) (if (= n 0) (string-fill! s #\λ 0 1))
		  (set! n (+ n 1)) ch) s)') == '"abcd"'
	assert indexed_text('(define s (vector 1 2 3))
		(vector-map (lambda (x) (if (= x 1) (vector-set! s 1 42)) x) s)') == '#(1 42 3)'
}

fn test_indexed_iteration_callbacks_reenter_hosts_and_keep_parameter_contexts() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1))') or { panic(err) }
	vm.register('host-get', fn (mut vm VM, _args []Value) !Value { return vm.eval('(p)') }) or { panic(err) }
	assert write(vm.eval('(parameterize ((p 42)) (vector-map host-get #(1 2 3)))') or { panic(err) }) or { panic(err) } == '#(42 42 42)'
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	vm.eval('(define saved #f) (define total 0)
		(vector-for-each (lambda (x) (if (= x 2) (call/cc (lambda (k) (set! saved k) 0)))
		  (set! total (+ total x))) #(1 2 3))') or { panic(err) }
	assert vm.eval('total') or { panic(err) }.as_integer() or { panic(err) } == 6
	vm.eval('(saved 0)') or { panic(err) }
	assert vm.eval('total') or { panic(err) }.as_integer() or { panic(err) } == 11
}

fn test_large_indexed_mapping_uses_bounded_frames_and_single_value_results() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	assert vm.eval('(vector-length (vector-map (lambda (x) (+ x 1)) (make-vector 50000 1)))') or { panic(err) }.as_integer() or { panic(err) } == 50000
	assert vm.eval(r'(string-length (string-map char-upcase (make-string 50000 #\a)))') or { panic(err) }.as_integer() or { panic(err) } == 50000
	for source in ['(vector-map)', '(string-map +)', '(vector-map 1 #())', '(vector-map + #(1) 2)',
		'(string-map + "abc" 1)', '(vector-map (lambda (x) (values)) #(1))',
		'(vector-map (lambda (x) (values 1 2)) #(1))', '(string-map (lambda (x) 42) "a")',
		'(vector-map (lambda () 1) #(1))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_indexed_iteration_works_through_vile_syntax_and_rejects_foreign_callbacks() {
	mut vm := new()
	assert write(vm.eval_alt('vector-map(fn(x){x+1},[1,2,3])') or { panic(err) }) or { panic(err) } == '#(2 3 4)'
	assert vm.eval_alt('string-map(char-upcase,"aBc")') or { panic(err) }.as_string() or { panic(err) } == 'ABC'
	assert vm.eval_alt('n:=0\nvector-for-each(fn(x){n=n+x},[1,2,3])\nn') or { panic(err) }.as_integer() or { panic(err) } == 6
	mut other := new()
	vm.define('foreign', other.lookup('+') or { panic(err) }) or { panic(err) }
	if _ := vm.eval('(vector-map foreign #(1))') {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
}
