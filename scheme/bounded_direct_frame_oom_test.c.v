module scheme

import arena

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn test_denied_custom_port_frame_reservation_preserves_the_port_and_caller() {
	$if gcboehm ? { return }
	mut instance := new_bounded(Options{ max_steps: 0, max_frames: 0 }, arena.ChunkLimits{ max_live_bytes: 128 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	assert instance.run(fn (mut vm VM) !Value {
		port := vm.eval('(define calls 0)
			(make-custom-binary-input-port "frame-reservation"
			 (lambda (bytes start count)
			  (set! calls (+ calls 1)) (bytevector-u8-set! bytes start 42) 1) #f #f #f)')!
		procedure := vm.lookup('get-u8')!
		state := vm.prepare_custom_port_operation(.get_u8, port, [port])!
		caller := &Function{
			code: &Code{}
			constants: [integer(41)]
			instructions: [bridge_instruction(.constant, 0, 0), bridge_instruction(.ret, 0, 0)]
		}
		parent := &Environment{ slots: [integer(41)], escaped: true }
		mut machine := Machine{
			function: caller
			env: parent
			stack: [procedure, port]
			frames: []CallFrame{len: 750000, init: CallFrame{ function: caller, env: parent }}
		}
		before, _ := v_arena_stats(v_arena_current())
		C.vile_bounded_set_deny(1)
		defer { C.vile_bounded_set_deny(0) }
		mut rejected := ?IError(none)
		machine.call_custom_port_bridge(mut vm, procedure.procedure_pointer().function, state, 0, false) or { rejected = err }
		C.vile_bounded_set_deny(0)
		after, _ := v_arena_stats(v_arena_current())
		err := rejected or { return error('custom port frame growth unexpectedly succeeded') }
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_allocation }
		assert before == after
		assert voidptr(machine.function) == voidptr(caller)
		assert voidptr(machine.env) == voidptr(parent)
		assert machine.frames.len == 750000
		assert machine.stack.len == 2
		assert parent.slots[0].as_integer()! == 41
		assert !port.input_pointer().busy && !port.input_pointer().closed
		assert isnil(state.resource.active)
		assert vm.owner.bounded_files.interrupted == none
		assert vm.lookup('calls')!.as_integer()! == 0
		assert vm.call(procedure, [port])!.as_integer()! == 42
		assert vm.lookup('calls')!.as_integer()! == 1
		vm.close_port(port)!
		return vm.call(vm.lookup('saved')!, [])
	})!.as_integer()! == 42
}
