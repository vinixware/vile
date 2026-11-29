module scheme

import context

fn test_complex_macro_datum_imports_shadowing_and_hash_consistency() {
	mut vm := new()
	for source, expected in {
		'(import (scheme complex)) (list (magnitude 3+4i) (real-part (make-rectangular 3 4)))':                                                                                                                                                        '(5 3)'
		"(define-syntax pick (syntax-rules () ((_ 1+2i) 'hit) ((_ x) 'miss))) (list (pick 1+2i) (pick 1-2i))":                                                                                                                                         '(hit miss)'
		"(eval (list '+ (make-rectangular 1/2 3/4) (make-rectangular 1/2 -3/4)) (interaction-environment))":                                                                                                                                           '1'
		'(let ((make-rectangular (lambda (x y) (+ x y)))) (make-rectangular 3 4))':                                                                                                                                                                    '7'
		"(define ht (make-eqv-hashtable)) (hashtable-set! ht 1/2+18446744073709551617/3i 'exact) (hashtable-set! ht #i1/2+3/4i 'float) (list (hashtable-ref ht 2/4+18446744073709551617/3i #f) (hashtable-ref ht #i2/4+6/8i #f) (hashtable-size ht))": '(exact float 2)'
		'(list (= (equal-hash 1/2+3/4i) (equal-hash 2/4+6/8i)) (= (equal-hash 0.0+1.0i) (equal-hash -0.0+1.0i)) (= (equal-hash 1+0.0i) (equal-hash 1.0)))':                                                                                            '(#t #t #t)'
	} {
		assert write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) } == expected, source
	}
	assert vm.eval_alt('magnitude(3+4i)') or { panic(err) }.as_integer() or { panic(err) } == 5
	assert vm.eval_alt('sqrt(-4)') or { panic(err) }.tag == .exact_complex
	value := vm.eval_alt('make-rectangular(1/2,-3/4)') or { panic(err) }
	assert write(value) or { panic(err) } == '1/2-3/4i'
	for _ in 0 .. 3 {
		gc_collect()
		assert vm.eval('(hashtable-size ht)') or { panic(err) }.as_integer() or { panic(err) } == 2
	}
}

fn test_complex_source_lifetime_native_reentry_saved_continuations_and_cancel() {
	mut vm := new()
	mut source := '(define saved-complex #f) (+ 18446744073709551617/3+18446744073709551619/5i (call/cc (lambda (k) (set! saved-complex k) 0)))'.clone()
	first := vm.eval(source) or { panic(err) }
	unsafe {
		vmemset(source.str, `x`, source.len)
		source.free()
	}
	for _ in 0 .. 3 {
		gc_collect()
		assert eqv(first, vm.call(vm.lookup('saved-complex') or { panic(err) }, [integer(0)]) or { panic(err) })
	}
	vm.register('complex-reentry', fn (mut vm VM, _args []Value) !Value {
		return vm.eval_alt('sqrt(-4)+1')
	}) or { panic(err) }
	assert write(vm.eval('(complex-reentry)') or { panic(err) }) or { panic(err) } == '1+2i'
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	vm.register('complex-cancel', fn [cancel] (mut vm VM, _args []Value) !Value {
		value := vm.eval('(sin 1+2i)')!
		cancel()
		return value
	}) or { panic(err) }
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value { return vm.eval('(complex-cancel)') }) {
		assert false
	} else {
		assert err is CancellationRequest && is_control_transfer(err)
	}
	assert isnil(vm.system.evaluation) && vm.active.len == 0
	assert eqv(first, vm.call(vm.lookup('saved-complex') or { panic(err) }, [integer(0)]) or { panic(err) })
}
