module scheme

// Independent quasisyntax oracles. Authored, not executed on Vile here.
fn review_qs_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 128 }) or { panic(err.msg()) }
}

fn review_qs_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_independent_quasisyntax_nested_depth_and_syntax_quote_not_adding_depth() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "(let ((x #'42)) (syntax->datum #`(a #`(b #,x #,#,x))))") == '(a (quasisyntax (b (unsyntax x) (unsyntax 42))))'
	assert review_qs_text(mut vm, "(let ((x #'42)) (syntax->datum #`#,(begin x)))") == '42'
	assert review_qs_text(mut vm, "(let ((x #'42)) (syntax->datum #`(#'(#,x))))") == '((syntax (42)))'
	assert review_qs_text(mut vm, '(syntax->datum #`(#`(#,(return 42))))') == '((quasisyntax ((unsyntax (return 42)))))'
}

fn test_independent_quasisyntax_zero_and_multiple_operands_in_list_and_vector_positions() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "(syntax->datum
 (quasisyntax (a (unsyntax) (unsyntax #'b #'c)
  (unsyntax-splicing) (unsyntax-splicing (list #'d #'e) #'(f g)) z)))") == '(a b c d e f g z)'
	assert review_qs_text(mut vm, "(syntax->datum
 (quasisyntax #(a (unsyntax) (unsyntax #'b #'c)
  (unsyntax-splicing) (unsyntax-splicing (list #'d #'e) #'(f g)) z)))") == '#(a b c d e f g z)'
	assert review_qs_text(mut vm, "(let ((mixed (cons #'a #'(b c)))) (syntax->datum #`#(0 #,@mixed 4)))") == '#(0 a b c 4)'
	assert review_qs_text(mut vm, "(syntax->datum #`(a #,@#'() #,@'() b))") == '(a b)'
}

fn test_independent_quasisyntax_dotted_tail_and_double_indirect_splicing() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "(syntax->datum #`(a #,@#'(b c) . #,#'d))") == '(a b c . d)'
	assert review_qs_text(mut vm, "(syntax->datum
 (quasisyntax (head
  (quasisyntax ((unsyntax-splicing (unsyntax-splicing
   (list (list #'a #'b) (list #'c)))))))))") == '(head (quasisyntax ((unsyntax-splicing (a b) (c)))))'
}

fn test_independent_quasisyntax_splicing_survives_ellipsis_escape() {
	mut vm := review_qs_vm()
	// Ordinary syntax's (... template) escape suppresses template ellipses,
	// while explicit quasisyntax splice placeholders must remain active.
	assert review_qs_text(mut vm, "(syntax->datum #`(... (a #,@#'(b c) ...)))") == '(a b c ...)'
	assert review_qs_text(mut vm, "(syntax->datum #`(... #(a #,@#'(b c) ...)))") == '#(a b c ...)'
}

fn test_independent_quasisyntax_splice_inside_outer_pattern_repetition_evaluates_once() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "(let ((count 0))
 (with-syntax (((x ...) #'(a b)))
  (let ((result #`((x #,@(begin (set! count (+ count 1)) #'(1 2))) ...)))
   (list (syntax->datum result) count))))") == '(((a 1 2) (b 1 2)) 1)'
}

fn test_independent_quasisyntax_active_operands_execute_once_without_an_order_assumption() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "(let ((a 0) (b 0) (c 0))
 (let ((result #`(#,(begin (set! a (+ a 1)) #'1)
                   #,@(begin (set! b (+ b 1)) #'(2 3))
                   #,(begin (set! c (+ c 1)) #'4))))
  (list (syntax->datum result) a b c)))") == '((1 2 3 4) 1 1 1)'
}

fn test_independent_quasisyntax_inserted_fragments_keep_use_site_hygiene() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "
 (define-syntax wrap
  (lambda (stx) (syntax-case stx ()
   ((_ expr) #`(let ((tmp 10)) (list tmp #,#'expr))))))
 (define-syntax splice-input
  (lambda (stx) (syntax-case stx ()
   ((_ expr ...) #`(let ((tmp 10)) (list #,@#'(expr ...)))))))
 (let ((tmp 42)) (list (wrap tmp) (splice-input tmp (+ tmp 1))))") == '((10 42) (42 43))'
	mixed := vm.eval("(cons #'b #'(c))") or { panic(err.msg()) }
	vm.define('qs-mixed', mixed) or { panic(err.msg()) }
	assert review_qs_text(mut vm, '(let ((list #f) (append #f) (cons #f) (vector #f))
  (syntax->datum #`(a #,@qs-mixed d)))') == '(a b c d)'
}

fn test_independent_quasisyntax_temporary_anchor_identity_survives_binder_and_reference_insertion() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, "
 (define-syntax temp-let
  (lambda (stx)
   (let* ((name (car (generate-temporaries '(one))))
          (ref (datum->syntax name (syntax->datum name))))
    #`(let ((#,name 42)) #,ref))))
 (let ((t 99)) (temp-let))") == '42'
}

fn test_independent_quasisyntax_rejects_splices_without_container_and_nonlist_splice_values() {
	for source in [
		'(quasisyntax (unsyntax))',
		"(quasisyntax (unsyntax #'a #'b))",
		"(quasisyntax (unsyntax-splicing #'(a b)))",
		"(quasisyntax (a . (unsyntax #'b #'c)))",
		"(quasisyntax (a . (unsyntax-splicing #'(b c))))",
		'#`(a #,@42)',
		"#`(a #,@#'(b . c))",
		"#`#(a #,@(vector #'b))",
	] {
		mut vm := review_qs_vm()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err.msg()}'
		}
		assert vm.active.len == 0
		assert review_qs_text(mut vm, '(+ 20 22)') == '42'
	}
	mut vm := review_qs_vm()
	vm.eval("(define cyclic (cons #'a '())) (set-cdr! cyclic cyclic)") or { panic(err.msg()) }
	if _ := vm.eval('#`(a #,@cyclic)') {
		assert false, 'cyclic splice must fail within the bounded call'
	} else {
		assert err is EvalError
	}
	assert review_qs_text(mut vm, '(+ 20 22)') == '42'
}

fn test_independent_quasisyntax_uses_vile_strict_single_value_operand_policy() {
	// R6RS leaves wrong-value-count single-value contexts unspecified; these
	// assertions preserve Vile's chosen unpack_values policy, not a Guile oracle.
	for source in ['#`#,(values)', '#`#,(values 1 2)', '#`(#,(values))', '#`(#,(values 1 2))'] {
		mut vm := review_qs_vm()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_independent_quasisyntax_unsyntax_preserves_source_return_and_native_active_transfer() {
	mut vm := review_qs_vm()
	assert review_qs_text(mut vm, '(define (f) #`(a #,(return 42) b) missing) (f)') == '42'
	vm.register('qs-transfer', fn (mut inner VM, args []Value) !Value {
		return inner.call(args[0], [args[1]])
	}) or { panic(err.msg()) }
	assert review_qs_text(mut vm, "(call/cc (lambda (exit)
  #`(a #,(qs-transfer exit 42) #,(error 'unreachable))))") == '42'
	assert vm.active.len == 0
}

fn test_independent_quasisyntax_multishot_unsyntax_replay_keeps_earlier_result_unchanged() {
	mut vm := review_qs_vm()
	first := vm.eval("(define saved #f) (define count 0)
 (define first (syntax->datum #`(prefix
  #,(call/cc (lambda (k) (set! saved k) #'10))
  #,(begin (set! count (+ count 1)) #'tail))))
 (list first count)") or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '((prefix 10 tail) 1)'
	assert review_qs_text(mut vm, "(saved #'20)") == '((prefix 20 tail) 2)'
	assert review_qs_text(mut vm, "(saved #'30)") == '((prefix 30 tail) 3)'
	assert write(first) or { panic(err.msg()) } == '((prefix 10 tail) 1)'
}
