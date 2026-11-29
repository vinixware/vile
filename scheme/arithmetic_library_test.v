module scheme

import arena
import math

fn arithmetic_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_arithmetic_library_aliases_import_sets_availability_and_pristine_identity() {
	mut vm := new()
	assert arithmetic_text(mut vm, '(cond-expand
	 ((and (library (rnrs arithmetic fixnums)) (library (rnrs arithmetic flonums))
	       (library (rnrs arithmetic bitwise))) 42) (else 0))') == '42'
	for library in ['fixnums', 'flonums', 'bitwise'] {
		for collection in ['rnrs arithmetic ${library}', 'vile arithmetic ${library}',
			'vile ${library}'] {
			names := selected_library_export_names(library) or { panic(library) }
			vm.eval('(import (prefix (${collection}) t:))') or { panic('${collection}: ${err}') }
			for name in names.split(' ') {
				assert eqv(vm.lookup(name) or { panic(err) }, vm.lookup('t:${name}') or { panic(err) }), name
			}
		}
	}
	original := vm.lookup('fx+') or { panic(err) }
	vm.define('fx+', integer(0)) or { panic(err) }
	vm.eval('(import (rename (only (rnrs arithmetic fixnums) fx+) (fx+ sum-fx)))') or { panic(err) }
	assert eqv(original, vm.lookup('sum-fx') or { panic(err) })
	assert arithmetic_text(mut vm, '(sum-fx 20 22)') == '42'
	for source in ['(import (rnrs arithmetic unknown))', '(import (rnrs fixnums))',
		'(import (rnrs fixnums extra))', '(import (rnrs arithmetic fixnums (6)))'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
}

fn test_arithmetic_alt_frontend_uses_shared_procedures_with_safe_names() {
	mut vm := new()
	for alias, name in {
		'fx-add':      'fx+'
		'fx-multiply': 'fx*'
		'fx-carry':    'fx+/carry'
		'fl-divide':   'fl/'
	} {
		vm.define(alias, vm.lookup(name) or { panic(err) }) or { panic(err) }
	}
	assert write(vm.eval_alt('n:=bitwise-arithmetic-shift(1,130)\n' +
		'[fx-add(20,22),fx-multiply(6,7),bitwise-bit-field(n+17,0,5),fx<=?(1,2),fl-divide(1.0,0.0)]') or { panic(err) }) or { panic(err) } == '#(42 42 17 #t +inf.0)'
	assert write(vm.eval_alt('flfloor(-1.5)') or { panic(err) }) or { panic(err) } == '-2.0'
}

fn test_arithmetic_multiple_values_tail_calls_multishot_continuations_and_recovery() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 50 }) or { panic(err) }
	assert arithmetic_text(mut vm, '(let loop ((n 5000) (sum 0))
	 (if (fxzero? n) sum (loop (fx- n 1) (fx+ sum 1))))') == '5000'
	assert arithmetic_text(mut vm, '(define saved #f)
	 (call-with-values (lambda () (fx+/carry
	  (call/cc (lambda (k) (set! saved k) 0)) (greatest-fixnum) 0)) list)') == '(9223372036854775807 0)'
	assert arithmetic_text(mut vm, '(saved 1)') == '(-9223372036854775808 1)'
	assert arithmetic_text(mut vm, '(saved -1)') == '(9223372036854775806 0)'
	assert arithmetic_text(mut vm, '(call-with-values (lambda () (fldiv0-and-mod0 -3.0 -2.0)) list)') == '(1.0 -1.0)'
	for source in ['(fx+ (greatest-fixnum) 1)', '(flfloor 1)', '(bitwise-and 1/2 1)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
		assert arithmetic_text(mut vm, '(fx+ 20 22)') == '42'
	}
	assert vm.active.len == 0
}

fn arithmetic_owned_region(region &arena.Arena) string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.eval('(bitwise-copy-bit-field (bitwise-arithmetic-shift -1 130) 0 64 42)') or { panic(err) }
	return write(value) or { panic(err) }
}

fn test_arithmetic_source_release_owned_regions_and_cross_vm_native_ownership() {
	mut vm := new()
	mut source := '(define (worker x) (bitwise-xor x 1361129467683753853853498429727072845824))'.clone()
	vm.eval(source) or { panic(err) }
	unsafe { source.free() }
	gc_collect()
	assert arithmetic_text(mut vm, '(worker 17)') == '1361129467683753853853498429727072845841'
	mut other := new()
	if _ := other.call(vm.lookup('fx+') or { panic(err) }, [integer(20), integer(22)]) {
		assert false
	}
	mut region := arena.new(chunk_size: 1024)
	defer { region.free() }
	for _ in 0 .. 4 {
		borrowed := arithmetic_owned_region(&region)
		owned := borrowed.clone()
		region.reset()
		assert owned == '-1361129467683753853853498429727072845782'
		unsafe { owned.free() }
	}
	value := vm.eval('(flsqrt -0.0)') or { panic(err) }
	assert math.f64_bits(value.floating()) == u64(1) << 63
}

fn arithmetic_native_reentry(mut vm VM, args []Value) !Value {
	check_arity('host-arithmetic', args.len, 0, 0)!
	return vm.eval('(call-with-values (lambda () (fx*/carry 10 4 2)) (lambda (low high) (fx+ low high)))')
}

fn test_arithmetic_native_reentry_budget_and_exit_use_existing_machine_protocol() {
	mut vm := new()
	vm.register('host-arithmetic', arithmetic_native_reentry) or { panic(err) }
	assert arithmetic_text(mut vm, '(fx+ 1 (host-arithmetic))') == '43'
	assert vm.active.len == 0
	if _ := vm.eval('(define wind-result 0) (dynamic-wind
	 (lambda () (set! wind-result (fx+ wind-result 20)))
	 (lambda () (exit 7))
	 (lambda () (set! wind-result (fx+ wind-result 22))))') {
		assert false
	} else {
		assert err is ExitRequest
	}
	assert arithmetic_text(mut vm, 'wind-result') == '42'
	mut bounded := new_with_options(Options{ max_steps: 80 }) or { panic(err) }
	if _ := bounded.eval('(let loop ((x 0)) (loop (fx+ x 1)))') {
		assert false
	}
	assert bounded.active.len == 0
	assert arithmetic_text(mut bounded, '(fx+ 20 22)') == '42'
}

fn test_exact_bitwise_storage_checks_reserve_intermediate_headroom_without_allocating_huge_values() {
	assert arithmetic_max_bits + 1 == 2147483647
	assert u64(arithmetic_max_bits + 1) < u64(0xffffffff)
	bitwise_growth(arithmetic_max_bits, 0) or { panic(err) }
	bitwise_growth(arithmetic_max_bits - 1, 1) or { panic(err) }
	for pair in [[arithmetic_max_bits, 1], [0, arithmetic_max_bits + 1], [arithmetic_max_bits + 1,
		0]] {
		if _ := bitwise_growth(pair[0], pair[1]) {
			assert false
		}
	}
}
