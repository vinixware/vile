module scheme

import arena
import os

fn test_arena_configuration_and_saved_callbacks_keep_goops_deferred() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	assert vm.goops.deferred && vm.goops.classes.len == 0
	vm.eval('(define (counter n) (lambda () (set! n (+ n 1)) n))
 (define on-key (counter 41))') or { panic(err) }
	saved := vm.lookup('on-key') or { panic(err) }
	assert vm.call(saved, []) or { panic(err) }.whole() == 42
	vm.eval('(define on-key (counter 100))') or { panic(err) }
	assert vm.call(saved, []) or { panic(err) }.whole() == 43
	assert vm.call(vm.lookup('on-key') or { panic(err) }, []) or { panic(err) }.whole() == 101
	assert vm.eval_alt('answer := 40\nanswer + 2') or { panic(err) }.whole() == 42
	assert vm.goops.deferred && vm.goops.classes.len == 0
	assert !vm.goops.bootstrap_failed
	owner.pop()
	owner.free()
}

fn test_cold_goops_uses_an_inactive_vm_arena_and_restores_unrelated_borrower() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	owner.pop()
	mut borrower := arena.new()
	borrower.push()
	class_of := vm.lookup('class-of') or { panic(err) }
	assert borrower.is_current()
	assert owner.owns(class_of.pointer()) && !borrower.owns(class_of.pointer())
	assert owner.owns(vm.goops.top) && !borrower.owns(vm.goops.top)
	assert vm.goops.protocols_ready && !vm.goops.deferred && !vm.goops.bootstrap_failed
	borrower.pop()
	borrower.free()
	gc_collect()
	owner.push()
	assert vm.eval('(class-name (class-of 1))') or { panic(err) }.text() == '<integer>'
	owner.pop()
	owner.free()
}

fn test_cold_goops_beneath_child_preserves_saved_continuation_and_callback() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define count 41) (define (saved) (set! count (+ count 1)) count)') or { panic(err) }
	saved := vm.lookup('saved') or { panic(err) }
	assert vm.eval('(define k #f) (+ 1 (call/cc (lambda (next) (set! k next) 41)))') or { panic(err) }.whole() == 42
	assert vm.goops.deferred
	mut child := arena.new()
	child.push()
	initialize := vm.lookup('initialize') or { panic(err) }
	assert child.is_current()
	assert owner.owns(initialize.pointer()) && !child.owns(initialize.pointer())
	assert owner.owns(vm.goops.top)
	child.pop()
	child.free()
	assert owner.is_current()
	assert vm.call(saved, []) or { panic(err) }.whole() == 42
	assert vm.eval('(k 41)') or { panic(err) }.whole() == 42
	assert vm.eval('(k 99)') or { panic(err) }.whole() == 100
	owner.pop()
	owner.free()
}

fn test_lazy_arena_goops_metadata_stays_vm_local_after_another_owner_is_freed() {
	mut first_owner := arena.new()
	mut second_owner := arena.new()
	first_owner.push()
	mut first := new()
	first_owner.pop()
	second_owner.push()
	mut second := new()
	second_owner.pop()
	first_value := first.lookup('class-of') or { panic(err) }
	second_value := second.lookup('class-of') or { panic(err) }
	assert first_value != second_value
	assert first_owner.owns(first.goops.top) && second_owner.owns(second.goops.top)
	assert voidptr(first.goops.top) != voidptr(second.goops.top)
	first_owner.free()
	gc_collect()
	second_owner.push()
	assert second.eval('(define-class <kept> () (x #:init-value 73))
 (slot-ref (make <kept>) (quote x))') or { panic(err) }.whole() == 73
	second_owner.pop()
	second_owner.free()
}

fn test_lazy_arena_goops_preserves_pristine_imports_core_rebindings_and_syntax() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	plus := vm.lookup('+') or { panic(err) }
	vm.eval('(define + (lambda args 999))
 (define-syntax cons (syntax-rules () ((_ a b) 73)))') or { panic(err) }
	vm.eval('(import (prefix (only (vile goops) class-of) g:))') or { panic(err) }
	class_of := vm.lookup('g:class-of') or { panic(err) }
	assert class_of == vm.lookup('class-of') or { panic(err) }
	assert vm.call(plus, [integer(20), integer(22)]) or { panic(err) }.whole() == 42
	assert vm.eval('(+ 1 2)') or { panic(err) }.whole() == 999
	assert vm.eval('(cons 1 2)') or { panic(err) }.whole() == 73
	assert vm.lookup_in(vm.report_environment(5) or { panic(err) }, '+') or { panic(err) } == plus
	assert !vm.goops.bootstrap_failed
	owner.pop()
	owner.free()
}

fn test_lazy_arena_goops_restores_the_callers_instruction_limit() {
	mut owner := arena.new()
	owner.push()
	mut vm := new_with_options(Options{max_steps: 1}) or { panic(err) }
	_ := vm.lookup('initialize') or { panic(err) }
	assert vm.goops.protocols_ready && !vm.goops.bootstrap_failed
	if _ := vm.eval('42') {
		panic('lazy bootstrap replaced the caller step limit')
	} else {
		assert err.msg().contains('evaluation step limit exceeded'), err.msg()
	}
	owner.pop()
	owner.free()
}

struct ArenaGoopsAttempt {
mut:
	panicked bool
	failure ?arena.AllocationFailure
}

fn attempt_lazy_arena_goops(vm &VM, mut attempt ArenaGoopsAttempt) {
	defer {
		if _message := recover() {
			attempt.panicked = true
			attempt.failure = arena.allocation_failure()
		}
	}
	_ := vm.lookup('class-of') or { panic(err) }
}

fn test_interrupted_lazy_bootstrap_restores_borrower_and_quarantines_partial_vm() {
	mut borrower := arena.new()
	mut owner := arena.new(limits: arena.ChunkLimits{max_live_bytes: 384 * 1024})
	owner.push()
	mut vm := new()
	vm.define('+', integer(9)) or { panic(err) }
	plus := (*vm.bindings)['+']
	standard := vm.standard_count
	borrower.push()
	mut attempt := ArenaGoopsAttempt{}
	attempt_lazy_arena_goops(vm, mut attempt)
	assert attempt.panicked
	assert (attempt.failure or { panic('lost allocation failure') }) == .chunk_limit
	assert borrower.is_current()
	assert vm.goops.bootstrap_failed && !vm.goops.starting
	assert vm.standard_count == standard && vm.globals[plus].whole() == 9
	if _ := vm.eval('42') {
		panic('reused a partial GOOPS bootstrap')
	} else {
		assert err.msg() == 'GOOPS initialization was interrupted'
	}
	borrower.pop()
	borrower.free()
	assert owner.is_current()
	owner.pop()
	owner.free()
}

fn test_small_bounded_vm_runs_plain_code_then_quarantines_denied_first_goops_use() {
	path := os.join_path(os.temp_dir(), 'vile-goops-cold428-${os.getpid()}.txt')
	defer { os.rm(path) or {} }
	mut instance := new_bounded(Options{max_open_files: 1}, arena.ChunkLimits{max_live_bytes: 512 * 1024}) or { panic(err) }
	defer { instance.close() or { panic(err) } }
	assert instance.eval('(define (saved) 42) (saved)') or { panic(err) }.whole() == 42
	instance.eval('(define sink (open-output-file "${path}"))') or { panic(err) }
	assert instance.vm.goops.deferred
	stream := instance.files.head.stream
	assert stream.file.is_opened
	if _ := instance.run(fn (mut vm VM) !Value { return vm.lookup('class-of') }) {
		panic('GOOPS bootstrap exceeded the hard arena budget')
	} else {
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
	}
	assert instance.state == .failed && !stream.file.is_opened && isnil(instance.files.head)
	if _ := instance.eval('(saved)') { panic('reused a quarantined bounded VM') }
}

fn test_cold_bounded_vm_recovers_denied_activation_without_initializing_goops() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 8 * 1024 * 1024}) or { panic(err) }
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)') or { panic(err) }
	assert instance.run(fn (mut vm VM) !Value {
		assert vm.goops.deferred && !vm.goops.protocols_ready
		function := &Function{
			code: &Code{}
			slot_count: 2 * 1024 * 1024
			constants: [integer(7)]
			instructions: [bridge_instruction(.constant, 0, 0), bridge_instruction(.ret, 0, 0)]
		}
		procedure := procedure_value(&Procedure{owner: vm.owner, mode: .closure, function: function})
		if _ := vm.call(procedure, []) {
			panic('cold activation exceeded its hard arena budget')
		} else {
			assert err is ResourceLimitRequest
			if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
		}
		assert vm.goops.deferred && !vm.goops.bootstrap_failed
		assert vm.owner.bounded_files.interrupted == none
		return vm.call(vm.lookup('saved')!, [])
	}) or { panic(err) }.whole() == 42
	assert instance.eval('(saved)') or { panic(err) }.whole() == 42
}
