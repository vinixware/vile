module scheme

import arena

enum DirectActivationCase {
	scope
	syntax
	promise
	port
}

fn deny_direct_activation(mut vm VM, mut machine Machine, kind DirectActivationCase, function &Function, state &CustomPortOperation) ! {
	mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	denied.push()
	defer {
		denied.pop()
		denied.free()
	}
	match kind {
		.scope { machine.call_scope(mut vm, 0, false)! }
		.syntax { machine.call_syntax_scope(mut vm, false)! }
		.promise { machine.enter_force(mut vm)! }
		.port { machine.call_custom_port_bridge(mut vm, function, state, 0, false)! }
	}
}

fn check_direct_activation_denial(mut vm VM, kind DirectActivationCase) !Value {
	caller := &Function{
		code: &Code{}
		constants: [integer(41)]
		instructions: [bridge_instruction(.constant, 0, 0), bridge_instruction(.ret, 0, 0)]
	}
	mut parent := &Environment{ slots: [integer(41)], escaped: true }
	mut environment := parent
	mut function := unsafe { &Function(nil) }
	mut state := unsafe { &CustomPortOperation(nil) }
	mut value := unspecified()
	mut stack := []Value{cap: 2}
	match kind {
		.scope {
			procedure := vm.eval('(let ((n 41)) (lambda () n))')!.procedure_pointer()
			function = procedure.function
			parent = procedure.env
			environment = parent
			assert function.capture_depth > 0
			stack << payload_value(.scope_function, function)
		}
		.syntax {
			function = vm.eval('(lambda (argument) (+ argument 1))')!.procedure_pointer().function
			assert function.slot_count > 0
			stack << payload_value(.scope_function, function)
			stack << integer(7)
		}
		.promise {
			value = vm.eval('(let ((n 41)) (delay (+ n 1)))')!
			promise := promise_pointer(value)
			function = promise.function
			parent = promise.env
			environment = &Environment{ slots: [value], escaped: true }
			assert function.capture_depth > 0
		}
		.port {
			value = vm.eval('(define calls 0)
				(make-custom-binary-input-port "activation"
				  (lambda (bytes start count)
				    (set! calls (+ calls 1))
				    (bytevector-u8-set! bytes start 42) 1) #f #f #f)')!
			state = vm.prepare_custom_port_operation(.get_u8, value, [value])!
			procedure := vm.lookup('get-u8')!
			function = procedure.procedure_pointer().function
			stack << procedure
			stack << value
		}
	}
	mut machine := Machine{
		function: caller
		env: environment
		stack: stack
		frames: []CallFrame{cap: 1}
	}
	before := vm.active.len
	mut rejected := ?IError(none)
	deny_direct_activation(mut vm, mut machine, kind, function, state) or { rejected = err }
	err := rejected or { return error('direct activation ignored the zero chunk budget') }
	assert err is ResourceLimitRequest
	if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
	assert vm.active.len == before
	assert vm.owner.bounded_files.interrupted == none
	assert voidptr(machine.function) == voidptr(caller)
	assert voidptr(machine.env) == voidptr(environment)
	assert machine.frames.len == 0
	assert parent.slots[0].as_integer()! == 41
	match kind {
		.scope { assert machine.stack.len == 0 }
		.syntax { assert machine.stack.len == 2 }
		.promise {
			promise := promise_pointer(value)
			assert !promise.ready && !promise.forwarded
			assert voidptr(promise.function) == voidptr(function)
			assert vm.call(vm.lookup('force')!, [value])!.as_integer()! == 42
			assert promise.ready && promise.result.as_integer()! == 42
		}
		.port {
			assert !value.input_pointer().busy && !value.input_pointer().closed
			assert isnil(state.resource.active)
			assert vm.lookup('calls')!.as_integer()! == 0
			assert vm.call(vm.lookup('get-u8')!, [value])!.as_integer()! == 42
			assert vm.lookup('calls')!.as_integer()! == 1
			vm.close_port(value)!
		}
	}
	return vm.call(vm.lookup('saved')!, [])
}

fn direct_activation_denial_case(kind DirectActivationCase) ! {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	assert instance.run(fn [kind] (mut vm VM) !Value {
		return check_direct_activation_denial(mut vm, kind)
	})!.as_integer()! == 42
	assert instance.eval('(saved)')!.as_integer()! == 42
	assert instance.eval_alt('saved()')!.as_integer()! == 42
}

fn test_denied_immediate_scope_activation_preserves_its_captured_parent() {
	direct_activation_denial_case(.scope)!
}

fn test_denied_syntax_scope_activation_preserves_its_argument_packet() {
	direct_activation_denial_case(.syntax)!
}

fn test_denied_promise_activation_leaves_the_thunk_retryable() {
	direct_activation_denial_case(.promise)!
}

fn test_denied_custom_port_activation_does_not_enter_the_lease_or_callback() {
	direct_activation_denial_case(.port)!
}
