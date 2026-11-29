module scheme

import arena
import reader

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn compilation_denial_document(storage arena.Arena, staged bool) !reader.Document {
	storage.push()
	defer { storage.pop() }
	vector := '#(' + '42 '.repeat(1100000) + ')'
	if !staged { return reader.read_all(vector) }
	return reader.read_all("(begin
		(define protected '#0=(42 . #0#))
		(define (saved-graph) protected)
		(define-syntax pick (lambda (stx) (syntax-case stx () ((_ x) #'x))))
		(set! protected " + vector + '))')
}

fn test_denied_compiler_literal_preserves_enclosing_entry_and_saved_closure() {
	$if gcboehm ? { return }
	// Prepare valid input before injection so denial reaches literal compilation,
	// rather than the parser or the host-call argument bridge.
	mut input_owner := arena.new()
	defer { input_owner.free() }
	document := compilation_denial_document(input_owner, false)!
	assert document.arena.node(document.forms[0])!.count == 1100000
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	setup := fn [document] (mut vm VM) !Value {
		vm.register('denied-compile', fn [document] (mut vm VM, args []Value) !Value {
			check_arity('denied-compile', args.len, 0, 0)!
			before := vm.active.len
			C.vile_bounded_set_deny(1)
			defer { C.vile_bounded_set_deny(0) }
			if _ := vm.eval_document(document, unsafe { nil }, '') {
				panic('oversized compiler literal unexpectedly succeeded')
			} else {
				assert err is ResourceLimitRequest
				if err is ResourceLimitRequest { assert err.kind == .vm_allocation }
			}
			C.vile_bounded_set_deny(0)
			assert vm.active.len == before
			return vm.call(vm.lookup('saved')!, [])
		})!
		return unspecified()
	}
	instance.run(setup)!
	assert write(instance.eval('(list (denied-compile) (saved))')!)! == '(42 42)'
	assert instance.eval('(saved)')!.as_integer()! == 42
}

fn test_interrupted_transformer_native_callback_still_disables_bounded_vm() {
	$if gcboehm ? { return }
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(fn (mut vm VM) !Value {
		vm.register('explode-compiler', fn (mut _vm VM, _args []Value) !Value {
			return owned_bytevector([]u8{len: 20 * 1024 * 1024})
		})!
		return unspecified()
	})!
	instance.eval('(define (saved) 42)
		(define-syntax broken (lambda (stx) (explode-compiler)))')!
	C.vile_bounded_set_deny(1)
	defer { C.vile_bounded_set_deny(0) }
	if _ := instance.eval('(broken)') {
		panic('native transformer allocation unexpectedly succeeded')
	} else {
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_allocation }
	}
	C.vile_bounded_set_deny(0)
	assert instance.files.interrupted != none
	assert instance.vm.active.len == 0
	if _ := instance.eval('(saved)') { panic('interrupted callback was allowed to resume') }
}

fn test_denied_compiler_literal_quota_preserves_bindings_in_both_frontends() {
	mut input_owner := arena.new()
	defer { input_owner.free() }
	document := compilation_denial_document(input_owner, true)!
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define old 42) (define (saved) old)')!
	setup := fn [document] (mut vm VM) !Value {
		vm.register('denied-compile', fn [document] (mut vm VM, _args []Value) !Value {
			if _ := vm.eval_document(document, unsafe { nil }, '') {
				panic('compiler literal exceeded its hard chunk limit')
			} else {
				assert err is ResourceLimitRequest
				if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
			}
			return vm.call(vm.lookup('saved')!, [])
		})!
		return unspecified()
	}
	instance.run(setup)!
	assert write(instance.eval('(list (denied-compile) (saved))')!)! == '(42 42)'
	assert write(instance.eval_alt('list(denied-compile(), saved())')!)! == '(42 42)'
	assert instance.eval('old')!.as_integer()! == 42
	assert write(instance.eval('(list (eq? protected (saved-graph))
		(eq? protected (cdr protected)) (pick (car protected)))')!)! == '(#t #t 42)'
	assert write(instance.eval_alt('list(eq?(protected, saved-graph()),
		eq?(protected, cdr(protected)), pick(car(protected)))')!)! == '(#t #t 42)'
}

struct CompilationHostPanic {
mut:
	message string
}

fn intercept_compiler_host_panic(mut instance BoundedVM, mut result CompilationHostPanic) {
	defer { if message := recover() { result.message = message } }
	instance.eval('(broken)') or { panic(err) }
}

fn test_compiler_recovery_preserves_ordinary_host_panics() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(fn (mut vm VM) !Value {
		vm.register('host-compiler-panic', fn (mut _vm VM, _args []Value) !Value {
			panic('ordinary compiler host panic')
		})!
		return unspecified()
	})!
	instance.eval('(define-syntax broken (lambda (stx) (host-compiler-panic)))')!
	mut result := CompilationHostPanic{}
	intercept_compiler_host_panic(mut instance, mut result)
	assert result.message == 'ordinary compiler host panic'
	assert instance.vm.active.len == 0
	assert instance.state == .failed
}

fn driver_denial_document(storage arena.Arena) !reader.Document {
	storage.push()
	defer { storage.pop() }
	return reader.read_all('42 '.repeat(1100000))
}

fn test_denied_source_driver_construction_preserves_the_enclosing_entry() {
	$if gcboehm ? { return }
	mut input_owner := arena.new()
	defer { input_owner.free() }
	document := driver_denial_document(input_owner)!
	assert document.forms.len == 1100000
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	instance.run(fn [document] (mut vm VM) !Value {
		vm.register('denied-driver', fn [document] (mut vm VM, _args []Value) !Value {
			before := vm.active.len
			C.vile_bounded_set_deny(1)
			defer { C.vile_bounded_set_deny(0) }
			if _ := vm.eval_document(document, unsafe { nil }, '') {
				panic('oversized source driver unexpectedly succeeded')
			} else {
				assert err is ResourceLimitRequest
				if err is ResourceLimitRequest { assert err.kind == .vm_allocation }
			}
			C.vile_bounded_set_deny(0)
			assert vm.active.len == before
			return vm.call(vm.lookup('saved')!, [])
		})!
		return unspecified()
	})!
	assert write(instance.eval('(list (denied-driver) (saved))')!)! == '(42 42)'
}

fn test_denied_source_driver_quota_leaves_earlier_bindings_usable() {
	mut input_owner := arena.new()
	defer { input_owner.free() }
	document := driver_denial_document(input_owner)!
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	instance.run(fn [document] (mut vm VM) !Value {
		vm.register('denied-driver', fn [document] (mut vm VM, _args []Value) !Value {
			if _ := vm.eval_document(document, unsafe { nil }, '') {
				panic('source driver exceeded its hard chunk limit')
			} else {
				assert err is ResourceLimitRequest
				if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
			}
			return vm.call(vm.lookup('saved')!, [])
		})!
		return unspecified()
	})!
	assert write(instance.eval('(list (denied-driver) (saved))')!)! == '(42 42)'
}
