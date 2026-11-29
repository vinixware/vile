module main

import scheme
import reader
import lexer

fn native_multiple_producer(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('native-multiple-producer', args.len, 0, 0)!
	return vm.eval('(values 20 22)')
}

fn native_multiple_echo(mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
	return scheme.values(args)
}

fn test_scheme_embedding_multiple_values_and_reentrant_native_producers() {
	mut vm := scheme.new()
	vm.register('native-producer', native_multiple_producer) or { panic(err) }
	vm.register('native-echo', native_multiple_echo) or { panic(err) }
	result := vm.eval('(call-with-values native-producer +)') or { panic(err) }
	assert result.as_integer() or { panic(err) } == 42
	result2 := vm.eval('(call-with-values (lambda () (native-echo 1 2 3)) list)') or { panic(err) }
	assert scheme.write(result2) or { panic(err) } == '(1 2 3)'
	echo := vm.lookup('native-echo') or { panic(err) }
	multiple := vm.call(echo, [scheme.string_value('retained'), scheme.integer(42)]) or { panic(err) }
	gc_collect()
	mut results := multiple.as_values()
	assert results.len == 2
	assert results[0].as_string() or { panic(err) } == 'retained'
	assert results[1].as_integer() or { panic(err) } == 42
	results[0] = scheme.integer(0)
	assert multiple.as_values()[0].as_string() or { panic(err) } == 'retained'
	assert vm.call(echo, []) or { panic(err) }.as_values().len == 0
}

fn scheme_host_offset(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('host-offset', args.len, 1, 1)!
	offset := vm.lookup('offset')!.as_integer()!
	return scheme.integer(offset + args[0].as_integer()!)
}

fn scheme_host_reenter(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('host-reenter', args.len, 0, 0)!
	return vm.eval('(+ 40 2)')
}

fn scheme_host_failure(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('host-fail', args.len, 0, 0)!
	_ := vm.lookup('+')!
	return error('host operation failed')
}

fn scheme_host_parse_source(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('parse-source', args.len, 1, 1)!
	return vm.eval(args[0].as_string()!)
}

fn test_scheme_embedding_nested_eval_preserves_error_types_and_locations() {
	mut vm := scheme.new()
	vm.register('parse-source', scheme_host_parse_source) or { panic(err) }
	if _ := vm.eval('(parse-source "(")') {
		assert false
	} else {
		assert err is reader.ReadError
	}
	if _ := vm.eval('(parse-source "#wat")') {
		assert false
	} else {
		assert err is lexer.LexError
	}
	if _ := vm.eval('(parse-source "\n    missing")') {
		assert false
	} else {
		assert err is scheme.EvalError
		if err is scheme.EvalError {
			assert err.line == 2 && err.column == 5
		}
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_scheme_embedding_public_values_and_callbacks() {
	mut vm := scheme.new()
	vm.define('offset', scheme.integer(10)) or { panic(err) }
	vm.register('host-offset', scheme_host_offset) or { panic(err) }
	assert vm.eval('(host-offset 32)') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(define (twice f x) (f (f x)))') or { panic(err) }
	procedure := vm.lookup('twice') or { panic(err) }
	callback := vm.lookup('host-offset') or { panic(err) }
	value := vm.call(procedure, [callback, scheme.integer(22)]) or { panic(err) }
	assert value.as_integer() or { panic(err) } == 42
	if _ := vm.eval('(host-offset)') {
		assert false
	} else {
		assert err.msg().contains('expected 1 arguments')
	}
	assert scheme.write(scheme.list([scheme.boolean(true), scheme.integer(42)])) or { panic(err) } == '(#t 42)'
	assert scheme.symbol('HELLO') or { panic(err) }.symbol_name() or { panic(err) } == 'hello'
	assert scheme.rational(2, 4) or { panic(err) }.as_real() or { panic(err) } == 0.5
}

fn test_scheme_embedding_host_reentry_and_error_recovery() {
	mut vm := scheme.new()
	vm.register('host-reenter', scheme_host_reenter) or { panic(err) }
	vm.register('host-fail', scheme_host_failure) or { panic(err) }
	assert vm.eval('(+ 1 (host-reenter))') or { panic(err) }.as_integer() or { panic(err) } == 43
	if _ := vm.eval('\n  (host-fail)') {
		assert false
	} else {
		assert err is scheme.EvalError
		if err is scheme.EvalError {
			assert err.message == 'host operation failed'
			assert err.line == 2 && err.column == 3
		}
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.eval('(host-offset)') {
		assert false
	}
}

struct SchemeHostState {
mut:
	total i64
}

fn test_scheme_embedding_captured_v_state() {
	mut vm := scheme.new()
	mut state := &SchemeHostState{}
	vm.register('accumulate', fn [mut state] (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
		scheme.check_arity('accumulate', args.len, 1, 1)!
		_ := vm.lookup('+')!
		state.total += args[0].as_integer()!
		return scheme.integer(state.total)
	}) or { panic(err) }
	gc_collect()
	assert vm.eval('(accumulate 20) (accumulate 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert state.total == 42
}

fn install_scheme_host_counter(mut vm scheme.VM, name string, initial i64) ! {
	mut state := &SchemeHostState{ total: initial }
	vm.register(name, fn [mut state] (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
		scheme.check_arity('counter', args.len, 0, 0)!
		_ := vm.lookup('+')!
		state.total++
		return scheme.integer(state.total)
	})!
}

fn test_scheme_embedding_native_capture_lifetime_and_independence() {
	mut vm := scheme.new()
	install_scheme_host_counter(mut vm, 'first', 0) or { panic(err) }
	install_scheme_host_counter(mut vm, 'second', 100) or { panic(err) }
	gc_collect()
	assert vm.eval('(list (first) (second) (first) (second))') or { panic(err) }.list_items() or { panic(err) }.len == 4
	assert vm.eval('(first)') or { panic(err) }.as_integer() or { panic(err) } == 3
	assert vm.eval('(second)') or { panic(err) }.as_integer() or { panic(err) } == 103
}

fn test_scheme_embedding_vm_isolation_and_foreign_procedures() {
	mut a := scheme.new()
	mut b := scheme.new()
	a.eval('(define secret 42) (define (f x) (+ secret x))') or { panic(err) }
	if _ := b.lookup('secret') {
		assert false
	}
	foreign := a.lookup('f') or { panic(err) }
	if _ := b.call(foreign, [scheme.integer(1)]) {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
	assert a.call(foreign, [scheme.integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	// Data can be deliberately shared; procedure execution stays VM-local.
	b.define('data', scheme.list([scheme.integer(42)])) or { panic(err) }
	assert b.eval('(car data)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_scheme_embedding_owned_containers_and_values_survive_collection() {
	mut vm := scheme.new()
	vm.eval('(define text "λ😀") (define data (vector 1 2))') or { panic(err) }
	text := vm.lookup('text') or { panic(err) }
	copy := text.as_string() or { panic(err) }
	unsafe { copy.free() }
	mut items := vm.lookup('data') or { panic(err) }.vector_items() or { panic(err) }
	items[0] = scheme.integer(99)
	gc_collect()
	assert text.as_string() or { panic(err) } == 'λ😀'
	assert vm.eval('(vector-ref data 0)') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.eval('(string-length text)') or { panic(err) }.as_integer() or { panic(err) } == 2
}

fn test_scheme_embedding_closure_owns_source_after_host_frees_input() {
	mut vm := scheme.new()
	source := '(define (saved x) (+ x 41))'.clone()
	vm.eval(source) or { panic(err) }
	unsafe { source.free() }
	gc_collect()
	assert vm.eval('(saved 1)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn scheme_detached_data() scheme.Value {
	mut vm := scheme.new()
	return vm.eval("'(payload #(1 " + '"λ😀"' + ') (a . b))') or { panic(err) }
}

fn test_scheme_embedding_data_outlives_its_creating_vm() {
	data := scheme_detached_data()
	for _ in 0 .. 30 {
		mut temporary := scheme.new()
		temporary.eval('(list 1 2 3)') or { panic(err) }
	}
	gc_collect()
	assert scheme.write(data) or { panic(err) } == '(payload #(1 "λ😀") (a . b))'
}

fn test_scheme_embedding_options_and_invalid_host_operations() {
	if _ := scheme.new_with_options(scheme.Options{ max_steps: -1 }) {
		assert false
	}
	mut vm := scheme.new()
	for name in ['', 'two names', '(x)', '42'] {
		if _ := vm.define(name, scheme.integer(1)) {
			assert false, name
		}
	}
	vm.define('if', vm.lookup('+') or { panic(err) }) or { panic(err) }
	assert vm.eval('(if 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.call(scheme.integer(1), []scheme.Value{}) {
		assert false
	}
	if _ := scheme.integer(1).as_string() {
		assert false
	}
	if _ := scheme.character(rune(0xd800)) {
		assert false
	}
	if _ := scheme.rational(1, 0) {
		assert false
	}
}

fn test_scheme_embedding_borrowed_arguments_survive_native_reentry_and_copied_retention() {
	mut vm := scheme.new()
	mut state := &SchemeArgumentState{}
	vm.register('remember', fn [mut state] (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
		scheme.check_arity('remember', args.len, 2, 2)!
		state.saved = args.clone()
		plus := vm.lookup('+')!
		vm.call(plus, [scheme.integer(1), scheme.integer(2)])!
		vm.eval('(let ((temporary (list 1 2 3))) (car temporary))')!
		gc_collect()
		return scheme.integer(args[0].as_integer()! + args[1].as_integer()!)
	}) or { panic(err) }
	assert vm.eval('(+ 1 (remember 20 21))') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(list 99 98 97 96 95)') or { panic(err) }
	gc_collect()
	assert state.saved[0].as_integer() or { panic(err) } == 20
	assert state.saved[1].as_integer() or { panic(err) } == 21
}

struct SchemeArgumentState {
mut:
	saved []scheme.Value
}

fn scheme_host_rebind_globals(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('rebind', args.len, 0, 0)!
	multiply := vm.lookup('*')!
	for i in 0 .. 1000 { vm.define('grown${i}', scheme.integer(i64(i)))! }
	vm.define('+', multiply)!
	gc_collect()
	return scheme.integer(42)
}

fn test_scheme_embedding_global_growth_and_rebinding_during_binary_arguments() {
	mut vm := scheme.new()
	vm.register('rebind', scheme_host_rebind_globals) or { panic(err) }
	value := vm.eval('(define (f) (+ 1 (rebind))) (list (f) (+ 6 7))') or { panic(err) }
	assert scheme.write(value) or { panic(err) } == '(43 42)'
	mut other := scheme.new()
	foreign := other.lookup('+') or { panic(err) }
	vm.define('foreign', foreign) or { panic(err) }
	if _ := vm.eval('(foreign 20 22)') {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
}
