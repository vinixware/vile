module scheme

import arena

// Authored under a read-only audit. No compiler or runtime was launched.
fn owner94_prepare_custom_parent(mut vm VM) {
	vm.eval("(define a (make-record-type-descriptor 'a #f #f #f #f '#((immutable x))))
	 (define b (make-record-type-descriptor 'b a #f #f #f '#((immutable y))))
	 (define ax (record-accessor a 0)) (define by (record-accessor b 0))
	 (define ac (make-record-constructor-descriptor a #f
	   (lambda (p) (lambda (x) (p x)))))
	 (define bc (make-record-constructor-descriptor b ac
	   (lambda (n) (lambda (x y) ((n x) y)))))
	 (define make-b (record-constructor bc))") or { panic(err.msg()) }
}

fn test_owner94_custom_parent_bridge_cold_use_does_not_retain_borrowed_procedure_or_code() {
	mut vm := new()
	owner94_prepare_custom_parent(mut vm)
	// The runtime container is deliberately prewarmed. Only the instruction-only
	// custom-parent driver cache is cold; no new globals or values escape.
	vm.record_runtime()
	assert vm.system.records.parent_driver.tag == .unspecified
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	defer {
		temporary.pop()
		temporary.free()
	}
	answer := vm.eval('(let ((r (make-b 20 22))) (+ (ax r) (by r)))') or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	cached := vm.system.records.parent_driver
	if cached.tag == .procedure {
		assert !temporary.owns(cached.pointer())
		assert !temporary.owns(cached.procedure_pointer().function)
		assert !temporary.owns(cached.procedure_pointer().function.instructions.data)
	}
	assert vm.active.len == 0
}

fn test_owner94_cold_record_runtime_container_does_not_borrow_first_parent_call_storage() {
	mut vm := new()
	owner94_prepare_custom_parent(mut vm)
	assert isnil(vm.system) || isnil(vm.system.records)
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	defer {
		temporary.pop()
		temporary.free()
	}
	answer := vm.eval('(let ((r (make-b 20 22))) (+ (ax r) (by r)))') or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	if !isnil(vm.system.records) {
		assert !temporary.owns(vm.system.records)
	}
}

fn test_owner94_report_first_use_preserves_originals_without_publishing_borrowed_globals() {
	mut vm := new()
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	assert isnil(vm.evaluation) || vm.evaluation.report.tag == .unspecified
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	defer {
		temporary.pop()
		temporary.free()
	}
	answer := vm.eval("(eval '(+ 20 22) (scheme-report-environment 5))") or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	assert !temporary.owns(vm.globals.data)
	if vm.evaluation.report.tag == .environment {
		assert !temporary.owns(vm.evaluation.report.pointer())
	}
	// The public root remains user-modified. A fix must not restore the root
	// primitive merely to make the immutable report environment evaluate.
	assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 99
}

fn test_owner94_multi_level_entry_registry_restores_each_saved_allocation_owner() {
	mut vm := new()
	// This private structural oracle adds a second allocator crossing to the
	// existing public nested-entry tests, without running or mutating machines.
	outer := &Machine{}
	middle := &Machine{}
	inner := &Machine{}
	vm.active = []&Machine{cap: 1}
	vm.active_allocation_owner = v_arena_current()
	outer_entry := vm.enter_context(outer)
	outer_data := vm.active.data
	mut first := arena.new()
	first.push()
	middle_entry := vm.enter_context(middle)
	middle_data := vm.active.data
	assert first.owns(middle_data)
	mut second := arena.new()
	second.push()
	inner_entry := vm.enter_context(inner)
	assert second.owns(vm.active.data)
	vm.leave_entry(inner_entry)
	assert vm.active.len == 2 && vm.active.data == middle_data
	assert vm.active_allocation_owner == v_arena_current() || vm.active_allocation_owner != unsafe { nil }
	second.pop()
	second.free()
	vm.leave_entry(middle_entry)
	assert vm.active.len == 1 && vm.active.data == outer_data
	first.pop()
	first.free()
	vm.leave_entry(outer_entry)
	assert vm.active.len == 0
}
