module scheme

import arena

fn test_integer_division_dispatch_preserves_signs_promotion_and_rebinding() {
	mut vm := new()
	for source, expected in {
		'(list (quotient 10 3) (quotient -10 3) (quotient 10 -3) (quotient -10 -3))': '(3 -3 -3 3)'
		'(list (remainder 10 3) (remainder -10 3) (remainder 10 -3) (remainder -10 -3))': '(1 -1 1 -1)'
		'(list (modulo 10 3) (modulo -10 3) (modulo 10 -3) (modulo -10 -3))': '(1 2 -2 -1)'
		'(list (quotient -9223372036854775808 -1) (remainder -9223372036854775808 -1) (modulo -9223372036854775808 -1))': '(9223372036854775808 0 0)'
		'(list (modulo -9223372036854775808 3) (modulo 9223372036854775807 -3) (modulo -1 -9223372036854775808))': '(1 -2 -1)'
	} {
		assert write(vm.eval(source)!)! == expected
	}
	vm.eval('(define saved modulo) (define(run x y)(modulo x y)) (set! modulo (lambda(x y) 42))')!
	assert vm.eval('(run 10 3)')!.whole() == 42
	assert vm.eval('(saved -10 3)')!.whole() == 2
	assert vm.eval_alt('saved(-10, 3)')!.whole() == 2
}

fn test_vector_write_dispatch_preserves_aliases_callable_values_and_live_bindings() {
	mut vm := new()
	vm.eval('(define target (vector 0 0)) (define alias target) (define original vector-set!)
 (define (put i x) (vector-set! target i x))')!
	assert vm.eval('(put 0 (lambda(x)(+ x 1)))')!.tag == .unspecified
	assert vm.eval('((vector-ref alias 0) 41)')!.whole() == 42
	vm.eval_alt('putAlt := fn(i, x) { original(target, i, x) }\nputAlt(1, #f)')!
	assert write(vm.eval('(vector-ref alias 1)')!)! == '#f'
	vm.eval('(set! vector-set! (lambda(v i x) 99))')!
	assert vm.eval('(put 1 22)')!.whole() == 99
	assert write(vm.eval('(vector-ref target 1)')!)! == '#f'
	vm.eval('(original target 1 (if #f #t))')!
	assert vm.eval('(vector-ref alias 1)')!.tag == .unspecified
}

// The bounded VM runs the full dispatcher. Compare errors, values and the live
// destination after each budget, including denied writes in ordinary/tail calls.
fn test_primitive_dispatch_matches_complete_dispatcher_budgets_and_write_effects() {
	mut plain := new()
	mut bounded := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
	defer { bounded.close() or { panic(err) } }
	for source in ['(vector-set! target 0 42)', '(begin (vector-set! target 0 42) (vector-ref target 0))',
		'((lambda(v)(vector-set! v 0 42)) target)', '(vector-set! target -1 42)',
		'(vector-set! target 1 42)', '(vector-set! target 0.0 42)', '(vector-set! 7 0 42)',
		'(vector-set! #(0) 0 42)', '(vector-set! target 0)', '(vector-set! target 0 42 43)',
		'(modulo -10 3)', '(quotient -9223372036854775808 -1)',
		'(remainder -9223372036854775808 -1)', '(modulo -9223372036854775808 -1)',
		'(quotient 3 0)', '(remainder 3 0)', '(modulo 3 0)', '(modulo 3 2.0)', '(quotient 3)',
		'(remainder 3 2 1)'] {
		for budget in 0 .. 40 {
			plain.options = Options{...plain.options, max_steps: 0}
			plain.eval('(define target (vector 0))')!
			plain.options = Options{...plain.options, max_steps: budget}
			mut expected_error := ?IError(none)
			expected := plain.eval(source) or { expected_error = err; unspecified() }
			plain.options = Options{...plain.options, max_steps: 0}
			expected_target := write(plain.lookup('target')!)!
			mut actual_error := ?IError(none)
			actual := bounded.run(fn [source, budget] (mut vm VM) !Value {
				vm.options = Options{...vm.options, max_steps: 0}
				vm.eval('(define target (vector 0))')!
				vm.options = Options{...vm.options, max_steps: budget}
				return vm.eval(source)
			}) or { actual_error = err; unspecified() }
			if wanted := expected_error {
				got := actual_error or { panic('bounded dispatcher accepted a denied primitive call') }
				assert wanted.msg() == got.msg()
			} else {
				assert actual_error == none
				assert write(actual)! == write(expected)!
			}
			actual_target := bounded.run(fn (mut vm VM) !Value {
				vm.options = Options{...vm.options, max_steps: 0}
				return vm.lookup('target')
			})!
			assert write(actual_target)! == expected_target
		}
	}
}
