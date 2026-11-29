module scheme

import arena

fn test_vector_dispatch_returns_all_value_kinds_in_tail_and_ordinary_calls() {
	mut vm := new()
	callable := vm.eval('(lambda(x)(+ x 1))')!
	values := [unspecified(), nil_value(), boolean(false), integer(42), real(0.25),
		string_value('retained λ'), cons(integer(1), nil_value()), callable]
	target := vector(values)
	vm.define('items', target)!
	vm.define('ref', vm.lookup('vector-ref')!)!
	vm.eval('(define(read i)(ref items i))')!
	vm.eval_alt('readAlt := fn(i) { ref(items, i) }')!
	for name in ['read', 'readAlt'] {
		for i, expected in values {
			actual := vm.call(vm.lookup(name)!, [integer(i)])!
			assert actual.tag == expected.tag
			assert write(actual)! == write(expected)!
			if actual.tag in [.string, .pair, .procedure] { assert actual.pointer() == expected.pointer() }
		}
	}
	assert write(vm.eval('(list (ref items 3) (ref #(9 10) 1) (ref items 2))')!)! == '(42 10 #f)'
	assert vm.call(vm.call(vm.lookup('read')!, [integer(7)])!, [integer(41)])!.whole() == 42
}

fn test_vector_dispatch_follows_live_bindings_and_keeps_saved_primitive_identity() {
	mut vm := new()
	vm.eval('(define original vector-ref) (define data (vector 20 22))
 (define(read i)(vector-ref data i)) (define(saved i)(original data i))')!
	assert vm.call(vm.lookup('read')!, [integer(1)])!.whole() == 22
	vm.eval('(set! vector-ref (lambda(v i) 99))')!
	assert vm.call(vm.lookup('read')!, [integer(1)])!.whole() == 99
	assert vm.call(vm.lookup('saved')!, [integer(1)])!.whole() == 22
	vm.eval('(set! vector-ref original) (vector-set! data 1 42)')!
	assert vm.call(vm.lookup('read')!, [integer(1)])!.whole() == 42
}

fn vector_dispatch_observation(mut vm VM, source string, budget int) !Value {
	vm.options = Options{...vm.options, max_steps: budget}
	return vm.eval(source)
}

fn test_vector_dispatch_matches_complete_dispatcher_budget_arity_and_bounds() {
	mut plain := new()
	mut bounded := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
	defer { bounded.close() or { panic(err) } }
	for source in ['(vector-ref #(20 22) 1)', '(vector-ref (make-vector 1) 0)',
		'(let ((ref vector-ref)) (list (ref #(1 2) 0) (ref #(#f) 0)))',
		'(vector-ref #(1) -1)', '(vector-ref #(1) 1)', '(vector-ref #(1) 1.0)',
		'(vector-ref 42 0)', '(vector-ref #() 0)', '(vector-ref #(1))', '(vector-ref #(1) 0 1)'] {
		for budget in 0 .. 32 {
			mut expected_error := ?IError(none)
			expected := vector_dispatch_observation(mut plain, source, budget) or { expected_error = err; unspecified() }
			mut actual_error := ?IError(none)
			actual := bounded.run(fn [source, budget] (mut vm VM) !Value {
				return vector_dispatch_observation(mut vm, source, budget)
			}) or { actual_error = err; unspecified() }
			if wanted := expected_error {
				got := actual_error or { panic('bounded dispatcher accepted denied vector read') }
				assert wanted.msg() == got.msg()
			} else {
				assert actual_error == none
				assert write(actual)! == write(expected)!
			}
		}
	}
}
