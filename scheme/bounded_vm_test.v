module scheme

import arena
import os

fn assert_bounded_failure(err IError, kind ResourceLimitKind) {
	assert err is ResourceLimitRequest
	if err is ResourceLimitRequest {
		assert err.kind == kind
	}
	assert is_control_transfer(err)
}

fn test_zero_budget_rejects_vm_initialization_and_restores_the_callers_allocator() {
	mut parent := arena.new()
	defer { parent.free() }
	parent.push()
	defer { parent.pop() }
	if _ := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 0 }) {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert parent.is_current()
}

fn bounded_make_large(mut _vm VM, _args []Value) !Value {
	return owned_bytevector([]u8{len: 64 * 1024 * 1024})
}

fn configure_bounded_callback(mut vm VM) !Value {
	vm.register('allocate-large', bounded_make_large)!
	return vm.lookup('allocate-large')
}

fn intercept_nested_allocation_panic(mut vm VM, procedure Value) {
	defer {
		if message := recover() {
			if arena.allocation_failure() == none { panic(message) }
		}
	}
	vm.call(procedure, []) or { panic(err) }
}

fn intercept_bounded_failure(mut vm VM, _args []Value) !Value {
	procedure := vm.lookup('allocate-large')!
	intercept_nested_allocation_panic(mut vm, procedure)
	if _ := vm.lookup('allocate-large') {
		panic('interrupted VM accepted another host operation')
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	return integer(1)
}

fn test_intercepted_nested_allocation_panic_cannot_resume_guest_mutation() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(configure_bounded_callback)!
	instance.run(fn (mut vm VM) !Value {
		vm.register('intercept-failure', intercept_bounded_failure)!
		return unspecified()
	})!
	cell := instance.eval('(define cell (cons 42 0)) cell')!
	if _ := instance.eval('(intercept-failure) (set-car! cell 0)') {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert instance.vm.active.len == 0
	first, _ := cell.pair_parts()!
	assert first.as_integer()! == 42
}

fn test_bounded_vm_accounts_for_bootstrap_parse_eval_and_native_allocations() {
	mut session := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 32 * 1024 * 1024 })!
	defer { session.close() or { panic(err) } }
	initial := session.chunk_usage() or { panic('missing budget') }
	assert initial.total_bytes > 0
	callback := session.run(configure_bounded_callback)!
	assert (session.eval('(begin (define kept 40) (+ kept 2))')!).as_integer()! == 42
	if _ := session.eval('undefined-variable') {
		assert false
	}
	assert (session.eval('kept')!).as_integer()! == 40
	if _ := session.call(callback, []) {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	usage := session.chunk_usage() or { panic('missing budget') }
	assert usage.total_bytes >= initial.total_bytes
	assert usage.total_bytes <= 32 * 1024 * 1024
	assert !arena.active()
	if _ := session.eval('1') {
		assert false
	}
	mut fresh := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 32 * 1024 * 1024 })!
	defer { fresh.close() or { panic(err) } }
	assert (fresh.eval('(+ 20 22)')!).as_integer()! == 42
}

fn test_exhaustion_closes_owned_descriptors_and_close_is_idempotent() {
	path := os.join_path(os.temp_dir(), 'vile-bounded-file-${os.getpid()}')
	defer { os.rm(path) or {} }
	mut session := new_bounded(Options{ max_open_files: 1 }, arena.ChunkLimits{ max_total_bytes: 32 * 1024 * 1024 })!
	session.run(configure_bounded_callback)!
	session.eval('(define owned (open-output-file "${path}"))')!
	assert !isnil(session.files.head)
	stream := session.files.head.stream
	assert stream.file.is_opened
	if _ := session.eval('(allocate-large)') {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert !stream.file.is_opened
	assert isnil(session.files.head)
	assert session.vm.active.len == 0
	session.close()!
	session.close()!
	assert session.chunk_usage() == none
}

fn test_large_reader_pool_respects_the_budget_under_each_collector() {
	source := '(' + '1 '.repeat(1024 * 1024) + ')'
	mut session := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { session.close() or { panic(err) } }
	if _ := session.eval(source) {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
}

fn test_oversized_aggregate_definitions_preserve_old_bindings_and_vm_remains_callable() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 32 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	proc := instance.eval('(begin (define x 41) (lambda () (+ x 1)))')!
	for source in [
		'(define x (make-bytevector 64000000))',
		'(set! x (make-vector 64000000))',
		'(set! x (make-list 4000000))',
		'(define unpublished (make-string 64000000))',
	] {
		if _ := instance.eval(source) {
			assert false
		} else {
			assert_bounded_failure(err, .vm_chunk_bytes)
		}
		assert (instance.call(proc, [])!).as_integer()! == 42
	}
	if _ := instance.eval('unpublished') {
		assert false
	} else {
		assert err.msg().contains('unbound')
	}
	assert (instance.eval('x')!).as_integer()! == 41
}

fn test_denied_string_growth_leaves_published_data_unchanged() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define text (make-string 5000000 #\\a))')!
	if _ := instance.eval('(string-fill! text #\\x1f600)') {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert (instance.eval('(char->integer (string-ref text 0))')!).as_integer()! == 97
	assert (instance.eval('(string-length text)')!).as_integer()! == 5000000
}

fn test_denied_primitive_conversion_keeps_the_previous_binding_and_saved_closure() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	probe := instance.eval('(define data (make-string 4000000 #\\x))
		(define current 42) (lambda () current)')!
	if _ := instance.eval('(set! current (string->vector data))') {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert instance.call(probe, [])!.as_integer()! == 42
	assert instance.eval('(string-length data)')!.as_integer()! == 4000000
}

fn test_denied_host_call_arguments_preserve_the_enclosing_entry() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	answer := instance.eval('(lambda () 42)')!
	args := []Value{len: 1200000}
	if _ := instance.call(answer, args) {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	callback := fn [answer, args] (mut vm VM, _argv []Value) !Value {
		depth := vm.active.len
		if _ := vm.call(answer, args) {
			return error('oversized call reached the procedure')
		} else {
			assert_bounded_failure(err, .vm_chunk_bytes)
		}
		assert vm.active.len == depth
		return vm.call(answer, [])
	}
	install := fn [callback] (mut vm VM) !Value {
		vm.register('nested-host-call', callback)!
		return vm.lookup('nested-host-call')
	}
	nested := instance.run(install)!
	assert instance.call(nested, [])!.as_integer()! == 42
	assert instance.vm.active.len == 0
	assert instance.call(answer, [])!.as_integer()! == 42
}

fn test_oversized_global_key_does_not_leave_a_slot_or_displace_other_bindings() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	prior := instance.eval('(begin (define prior 42) (lambda () prior))')!
	initial := instance.vm.globals.len
	name := 'a'.repeat(20 * 1024 * 1024)
	oversized := fn [name] (mut vm VM) !Value {
		vm.bind_global_in(unsafe { nil }, name, integer(99))!
		return unspecified()
	}
	if _ := instance.run(oversized) {
		assert false
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert instance.vm.globals.len == initial
	assert name !in (*instance.vm.bindings)
	assert (instance.call(prior, [])!).as_integer()! == 42
	assert (instance.eval('(begin (define next 1) (+ next prior))')!).as_integer()! == 43
}

fn test_denied_host_names_and_namespace_keys_preserve_private_and_root_bindings() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_total_bytes: 16 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	name := 'n'.repeat(20 * 1024 * 1024)
	check := fn [name] (mut vm VM) !Value {
		environment := vm.new_environment()!
		vm.define_in(environment, 'local', integer(42))!
		space := vm.environment_space(environment)!
		before := vm.globals.len
		epoch := vm.binding_epoch
		vm.define(name, integer(1)) or { assert_bounded_failure(err, .vm_chunk_bytes) }
		vm.define_in(environment, name, integer(2)) or { assert_bounded_failure(err, .vm_chunk_bytes) }
		if _ := vm.bind_global_in(space, name, integer(3)) {
			return error('namespace published an oversized key')
		} else {
			assert_bounded_failure(err, .vm_chunk_bytes)
		}
		assert name !in space.bindings && name !in (*vm.bindings)
		assert vm.globals.len == before && vm.binding_epoch == epoch
		vm.define_in(environment, 'next', integer(1))!
		return vm.lookup_in(environment, 'local')
	}
	assert instance.run(check)!.as_integer()! == 42
	assert instance.eval('(+ 20 22)')!.as_integer()! == 42
}

fn test_denied_vile_source_preserves_a_scheme_closure_and_later_vile_evaluation() {
	mut vm := new_bounded(Options{ max_open_files: 1 }, arena.ChunkLimits{ max_total_bytes: 12 * 1024 * 1024 })!
	defer { vm.close() or { panic(err) } }
	procedure := vm.eval('(begin (define saved 41) (lambda () (+ saved 1)))')!
	source := '"' + 'x'.repeat(16 * 1024 * 1024) + '"'
	if _ := vm.eval_alt(source) {
		panic('Vile read exceeded the backing chunk quota')
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	path := os.join_path(os.temp_dir(), 'vile-bounded-read-${os.getpid()}.vile')
	os.write_file(path, source)!
	defer { os.rm(path) or {} }
	read_file := fn [path] (mut inner VM) !Value { return inner.eval_file(path) }
	if _ := vm.run(read_file) {
		panic('file read exceeded the backing chunk quota')
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	os.write_file(path, 'saved+1')!
	assert (vm.run(read_file)!).as_integer()! == 42
	assert (vm.call(procedure, [])!).as_integer()! == 42
	assert (vm.eval_alt('saved+1')!).as_integer()! == 42
}

fn test_denied_labeled_document_keeps_the_bounded_vm_and_earlier_binding_usable() {
	mut probe := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	initial := probe.chunk_usage() or { panic('expected tracked VM storage') }
	probe.close()!
	// Keep the constructor's backing chunks while denying the reader's next
	// independent scratch chunk. The VM still has space in its current chunk.
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: initial.live_bytes + 512 })!
	defer { instance.close() or { panic(err) } }
	setup := fn (mut vm VM) !Value {
		vm.define('anchor', integer(42))!
		return unspecified()
	}
	instance.run(setup)!
	if _ := instance.eval('#0=42') {
		panic('label scratch exceeded the backing quota')
	} else {
		assert_bounded_failure(err, .vm_chunk_bytes)
	}
	assert instance.eval('anchor')!.as_integer()! == 42
}
