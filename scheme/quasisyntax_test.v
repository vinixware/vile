module scheme

fn qs_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 256 }) or { panic(err) }
}

fn qs_datum(mut vm VM, expression string) string {
	value := vm.eval('(syntax->datum ' + expression + ')') or { panic('${expression}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_quasisyntax_scalar_list_vector_and_dotted_insertion() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, '#`#,(+ 20 22)') == '42'
	assert qs_datum(mut vm, "#`(a #,@#'(b c) #,4 . #,5)") == '(a b c 4 . 5)'
	assert qs_datum(mut vm, "#`#(a #,@#'(b c) #,4)") == '#(a b c 4)'
	assert qs_datum(mut vm, "#`(#,@'() #,@#'() 1)") == '(1)'
}

fn test_quasisyntax_zero_and_multiple_operands_in_splicing_positions() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, "#`(0 (unsyntax) (unsyntax #'1 #'2) (unsyntax-splicing #'(3) #'(4 5)) 6)") == '(0 1 2 3 4 5 6)'
	assert qs_datum(mut vm, "#`#(0 (unsyntax-splicing) (unsyntax #'1 #'2) (unsyntax-splicing #'(3) #'(4 5)) 6)") == '#(0 1 2 3 4 5 6)'
}

fn test_quasisyntax_both_unsyntax_forms_reduce_nesting_and_syntax_quote_does_not() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, "(let ((x #'42)) #`(outer #`(inner #,x #,#,x)))") == '(outer (quasisyntax (inner (unsyntax x) (unsyntax 42))))'
	assert qs_datum(mut vm, "(let ((xs #'(a b))) #`(outer #`(inner #,@#,@xs)))") == '(outer (quasisyntax (inner (unsyntax-splicing a b))))'
	assert qs_datum(mut vm, "(let ((x #'42)) #`(#'(#,x)))") == '((syntax (42)))'
}

fn test_quasisyntax_splices_work_under_pattern_repetitions_and_ellipsis_escapes() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, "(with-syntax (((x ...) #'(1 2))) #`((x #,@#'(a b)) ...))") == '((1 a b) (2 a b))'
	assert qs_datum(mut vm, "#`(... (a #,@#'(b c) ...))") == '(a b c ...)'
	assert qs_datum(mut vm, "#`(... #(a #,@#'(b c) ...))") == '#(a b c ...)'
}

fn test_quasisyntax_evaluates_each_active_operand_once_before_repetition() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, "(let ((count 0)) (with-syntax (((x ...) #'(1 2 3)))
  (define answer #`((x #,(begin (set! count (+ count 1)) count)
                     #,@(begin (set! count (+ count 10)) #'(a b))) ...))
  (if (= count 11) answer (error 'wrong-count))))") == '((1 1 a b) (2 1 a b) (3 1 a b))'
}

fn test_quasisyntax_private_lowering_ignores_source_helper_shadowing() {
	mut vm := qs_vm()
	assert qs_datum(mut vm, "(let ((fragment #'(b c)))
  (let ((syntax #f) (with-syntax #f) (syntax-case #f) (list #f) (cons #f))
   #`(a #,42 #,@fragment)))") == '(a 42 b c)'
	assert qs_datum(mut vm, '(let ((unsyntax 7)) #`((unsyntax missing)))') == '((unsyntax missing))'
	assert qs_datum(mut vm, '(let ((unsyntax-splicing #f)) #`((unsyntax-splicing missing)))') == '((unsyntax-splicing missing))'
}

fn test_quasisyntax_inserted_syntax_keeps_lexical_context_and_output_hygiene() {
	mut vm := qs_vm()
	result := vm.eval('(define x 10)
 (define-syntax plus-forty-one (lambda (stx) (syntax-case stx ()
  ((_ e) #`(+ e #,(+ 20 21))))))
 (let ((+ (lambda args 99))) (plus-forty-one 1))') or { panic(err) }
	assert result.as_integer() or { panic(err) } == 42
	assert (vm.eval("(let ((x 42))
  (define inserted #'x)
  (syntax-case #`(a #,inserted) () ((_ y) (free-identifier=? #'y #'x))))") or { panic(err) }).as_boolean() or { panic(err) }
}

fn test_quasisyntax_splices_copy_only_output_cells_and_preserve_fragment_handles() {
	mut vm := qs_vm()
	result := vm.eval("(define fragment #'(a b)) #`(0 #,@fragment 3)") or { panic(err) }
	fragment := vm.lookup('fragment') or { panic(err) }
	assert result.tag == .pair
	assert eqv(result.pair_pointer().cdr.pair_pointer().car, syntax_car(fragment) or { panic(err) })
	assert eqv(result.pair_pointer().cdr.pair_pointer().cdr.pair_pointer().car,
		syntax_car(syntax_cdr(fragment) or { panic(err) }) or { panic(err) })
	gc_collect()
	assert write(syntax_to_datum(result) or { panic(err) }) or { panic(err) } == '(0 a b 3)'
	assert qs_datum(mut vm, "#`#(0 #,@(cons #'a #'(b c)) 4)") == '#(0 a b c 4)'
}

fn test_quasisyntax_constant_results_share_frozen_storage_without_capture_helpers() {
	mut vm := qs_vm()
	function := vm.eval('(lambda () #`(a #(1 2)))') or { panic(err) }
	first := vm.call(function, []) or { panic(err) }
	second := vm.call(function, []) or { panic(err) }
	assert eqv(first, second)
	assert first.tag == .syntax
	procedure := function.procedure_pointer()
	assert procedure.function.children.len == 0
	assert procedure.function.code.procedural.matchers.len == 0
}

fn test_quasisyntax_rejects_malformed_or_cyclic_splices_and_vm_recovers() {
	for source in ['(quasisyntax)', '(quasisyntax 1 2)', '#`(quasisyntax)', '#`(unsyntax)',
		'#`(unsyntax 1 2)', '#`(unsyntax-splicing (quote (1)))', '#`(a . (unsyntax 1 2))',
		'#`(a . (unsyntax-splicing (quote (1))))', '#`(a #,@42)', "#`#(a #,@#'(1 . 2))",
		"#`(a #,@'#0=(1 . #0#))", '#`#0=(a . #0#)', '#`#0=#(#0#)', '#`#0=(quasisyntax #0#)', '#,42',
		'#,@(quote (1))', '#`#,(values)', '#`#,(values 1 2)'] {
		mut vm := qs_vm()
		if _ := vm.eval(source) {
			assert false, source
		}
		assert (vm.eval('(+ 20 22)') or { panic(err) }).as_integer() or { panic(err) } == 42
		assert vm.active.len == 0
	}
}

fn test_quasisyntax_library_aliases_and_vile_frontend() {
	mut vm := qs_vm()
	assert write(vm.eval('(begin (import (scheme base) (rename (vile syntax-case) (quasisyntax quasi)))
  (syntax->datum (quasi (a #,42))))') or { panic(err) }) or { panic(err) } == '(a 42)'
	assert write(vm.eval_alt("syntax->datum(#`[1,#,2,#,@#'(3,4)])") or { panic(err) }) or { panic(err) } == '#(1 2 3 4)'
	assert write(vm.eval_alt('syntax->datum(quasisyntax([1,unsyntax(2),unsyntax-splicing(syntax((3,4)))]))') or { panic(err) }) or { panic(err) } == '#(1 2 3 4)'
}
