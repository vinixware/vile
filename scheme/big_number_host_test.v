module scheme

import arena
import math.big

fn test_big_host_constructors_and_accessors_copy_across_regions_and_preserve_inputs() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	n := big.integer_from_string('123456789012345678901234567890123456789') or { panic(err) }
	d := big.integer_from_string('-987654321098765432109876543210987654321') or { panic(err) }
	negative_d := big.integer_from_string('-987654321098765432109876543210987654323') or { panic(err) }
	region.pop()
	negative_ratio := rational_from_big(n, negative_d) or { panic(err) }
	integer_value := integer_from_big(n)
	ratio := rational_from_big(n, d) or { panic(err) }
	region.reset()
	assert write(integer_value) or { panic(err) } == '123456789012345678901234567890123456789'
	assert write(ratio) or { panic(err) } == '-13717421/109739369'
	assert write(negative_ratio) or { panic(err) } == '-123456789012345678901234567890123456789/987654321098765432109876543210987654323'
	region.push()
	mut vm := new()
	large := vm.eval('123456789012345678901234567890123456789/987654321098765432109876543210987654323') or { panic(err) }
	big_value := vm.eval('123456789012345678901234567890123456789') or { panic(err) }
	region.pop()
	owned := big_value.as_big_integer() or { panic(err) }
	numerator, denominator := large.as_big_rational() or { panic(err) }
	region.reset()
	assert owned.str() == '123456789012345678901234567890123456789'
	assert numerator.str() == '123456789012345678901234567890123456789'
	assert denominator.str() == '987654321098765432109876543210987654323'
	mut changed := owned
	changed.set_bit(0, !changed.get_bit(0))
	assert changed != owned
	assert write(integer_value) or { panic(err) } == owned.str()
}

fn test_big_internal_sign_views_do_not_mutate_originals_and_comparisons_allocate_no_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	value := vm.eval('-123456789012345678901234567890') or { panic(err) }
	original := value.big_integer_pointer().value
	positive := big_abs_view(original)
	negative := big_neg_view(positive)
	assert original.signum == -1 && positive.signum == 1 && negative == original
	before := region.used()
	for _ in 0 .. 100 {
		assert big_abs_view(original) == positive
		assert big_neg_view(positive) == original
		assert original < positive
		assert big_i64(big.one_int) or { panic('one did not narrow') } == 1
	}
	assert region.used() == before
	assert original.str() == '-123456789012345678901234567890'
	assert positive.str() == '123456789012345678901234567890'
	region.pop()
	region.reset()
}

fn big_region_result(region &arena.Arena) !string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.register('host-add', fn (mut vm VM, args []Value) !Value {
		return vm.call(vm.lookup('+')!, args)
	})!
	vm.eval('(define saved #f) (define (factory x) (lambda (y) (host-add x y)))
	 (define add (factory 123456789012345678901234567890))
	 (+ 1 (call/cc (lambda (k) (set! saved k) 0)))')!
	assert vm.call(vm.lookup('saved')!, [integer_from_big(big.integer_from_string('999999999999999999999999999999')!)])!.kind() == .big_integer
	gc_collect()
	return write(vm.eval('(add 10)')!)
}

fn test_big_values_in_closures_continuations_and_reentrant_hosts_live_with_the_region() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	for _ in 0 .. 16 {
		borrowed := big_region_result(&region) or { panic(err) }
		owned := borrowed.clone()
		assert region.capacity() == 1024 * 1024
		region.reset()
		assert region.used() == 0
		assert owned == '123456789012345678901234567900'
		unsafe { owned.free() }
	}
}

fn test_big_scalar_host_ranges_and_numeric_macro_transport_are_checked() {
	mut vm := new()
	large := vm.eval('9223372036854775808') or { panic(err) }
	if _ := large.as_integer() {
		assert false
	} else {
		assert err.msg().contains('host range')
	}
	if _, _ := large.as_rational() {
		assert false
	}
	for source in ['(make-vector 9223372036854775808)', '(integer->char 9223372036854775808)',
		'(exit 9223372036854775808)', '(vector-ref #(1) 9223372036854775808)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
	assert write(vm.eval("(eval '(+ 9223372036854775808 1/9223372036854775808) (interaction-environment))") or { panic(err) }) or { panic(err) } == '85070591730234615865843651857942052865/9223372036854775808'
	assert write(vm.eval('(define-syntax big (syntax-rules () ((_) 9223372036854775808))) (big)') or { panic(err) }) or { panic(err) } == '9223372036854775808'
	assert write(vm.eval_alt('x:=9223372036854775808\nx+1') or { panic(err) }) or { panic(err) } == '9223372036854775809'
	assert write(vm.eval_alt('18446744073709551616/36893488147419103232') or { panic(err) }) or { panic(err) } == '1/2'
}
