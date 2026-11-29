module scheme

import arena

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn datum_denial_input(storage arena.Arena) Value {
	storage.push()
	defer { storage.pop() }
	return payload_value(.vector, &Vector{ items: []Value{len: 4500000, init: integer(42)} })
}

fn test_denied_host_datum_conversion_preserves_the_enclosing_entry_and_closure() {
	$if gcboehm ? { return }
	mut input_owner := arena.new()
	defer { input_owner.free() }
	expression := datum_denial_input(input_owner)
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	instance.run(fn [expression] (mut vm VM) !Value {
		vm.register('denied-datum', fn [expression] (mut vm VM, _args []Value) !Value {
			environment := vm.interaction_environment()!
			before := vm.active.len
			C.vile_bounded_set_deny(1)
			defer { C.vile_bounded_set_deny(0) }
			if _ := vm.eval_value(expression, environment) {
				panic('oversized datum conversion unexpectedly succeeded')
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
	assert write(instance.eval('(list (denied-datum) (saved))')!)! == '(42 42)'
}

fn test_denied_host_datum_quota_keeps_prior_bindings_usable_in_both_frontends() {
	mut input_owner := arena.new()
	defer { input_owner.free() }
	expression := datum_denial_input(input_owner)
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define old 42) (define (saved) old)')!
	instance.run(fn [expression] (mut vm VM) !Value {
		vm.register('denied-datum', fn [expression] (mut vm VM, _args []Value) !Value {
			if _ := vm.eval_value(expression, vm.interaction_environment()!) {
				panic('datum conversion exceeded its hard chunk limit')
			} else {
				assert err is ResourceLimitRequest
				if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
			}
			return vm.call(vm.lookup('saved')!, [])
		})!
		return unspecified()
	})!
	assert write(instance.eval('(list (denied-datum) (saved))')!)! == '(42 42)'
	assert write(instance.eval_alt('list(denied-datum(), saved())')!)! == '(42 42)'
	assert instance.eval('old')!.as_integer()! == 42
}
