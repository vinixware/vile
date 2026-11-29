module scheme

import arena
import reader

enum BridgeBufferCase {
	entry
	tail_entry
	tail_replacement
	early_return
	wind_site
	wind_stack
	wind_scope
	restore_site
	restore_stack
	restore_frames
}

fn bridge_buffer_action(mut vm VM, mut machine Machine, kind BridgeBufferCase, target &Continuation) ! {
	mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	denied.push()
	defer {
		denied.pop()
		denied.free()
	}
	match kind {
		.entry, .tail_entry, .tail_replacement {
			machine.apply(mut vm, 2, kind != .entry)!
		}
		.early_return { machine.call_return(mut vm, 0, 3)! }
		else {
			if !machine.transfer(mut vm, target, integer(42))! {
				panic('fixture continuation unexpectedly targeted another active entry')
			}
		}
	}
}

fn check_bridge_buffer_case(mut vm VM, kind BridgeBufferCase) !Value {
	doc := reader.read_all('42')!
	code := &Code{ doc: doc }
	caller := compile_program(code, doc.forms)
	other_doc := reader.read_all('7')!
	other := compile_program(&Code{ doc: other_doc }, other_doc.forms)
	parent := &Environment{ slots: [integer(41)], escaped: true }
	old_site := BridgeSite{SourceSite{other, other_doc.forms[0]}, 0}
	frame := CallFrame{ function: caller, env: parent }
	mut machine := Machine{
		function: caller
		env: parent
		origin: doc.forms[0]
		context: vm.next_context()
		stack: []Value{cap: 4}
		frames: []CallFrame{len: 1, cap: 2, init: frame}
		bridge_sites: [old_site]
	}
	machine.logical_context = machine.context
	machine.push(integer(41))
	mut target := unsafe { &Continuation(nil) }
	match kind {
		.entry, .tail_entry, .tail_replacement {
			machine.truncate(0)
			machine.push(vm.lookup('call-with-values')!)
			machine.push(vm.lookup('values')!)
			machine.push(vm.lookup('list')!)
			if kind == .tail_replacement {
				machine.bridge_sites[0] = BridgeSite{old_site.site, 1}
				machine.spares[2] = &Environment{ slots: value_storage(2) }
				machine.cached = 1
			}
		}
		.early_return {
			mut system := vm.system_state()
			system.return_function = &return_bridge_function
			machine.env = &Environment{ slots: value_storage(7), escaped: true }
			machine.env.slots[6] = integer(41)
			machine.function = &Function{
				code: code
				slot_count: 7
				constants: [vm.lookup('saved')!]
				instructions: [
					Instruction{ op: .exit_mark, a: 0, origin: doc.forms[0] },
					Instruction{ op: .constant, a: 0, origin: doc.forms[0] },
					Instruction{ op: .return_call, a: 0, b: 3, origin: doc.forms[0] },
					Instruction{ op: .early_return, a: 0, b: 0, origin: doc.forms[0] },
					bridge_instruction(.ret, 0, 0),
				]
			}
			machine.frames.clear()
			machine.mark_exit(0)
			machine.frames << frame
			machine.truncate(0)
			machine.push(vm.lookup('saved')!)
			machine.bridge_sites = []BridgeSite{}
		}
		.wind_site, .wind_scope, .wind_stack {
			callback := vm.lookup('saved')!
			mut destination := unsafe { &WindFrame(nil) }
			if kind == .wind_stack {
				for i in 0 .. 4 {
					destination = &WindFrame{ parent: destination, depth: i + 1, before: callback, after: callback }
				}
			} else {
				machine.wind = &WindFrame{ depth: 1, before: callback, after: callback }
			}
			if kind == .wind_site { machine.bridge_sites = []BridgeSite{} }
			target = &Continuation{ owner: vm.owner, context: machine.logical_context, function: caller, env: parent, wind: destination }
		}
		.restore_site, .restore_stack, .restore_frames {
			if kind == .restore_site { machine.bridge_sites = []BridgeSite{} }
			target = &Continuation{
				owner: vm.owner
				context: machine.logical_context
				function: other
				env: parent
				stack: []Value{len: if kind == .restore_stack { 4 } else { 1 }, init: integer(7)}
				frames: []CallFrame{len: if kind == .restore_frames { 3 } else { 1 }, init: CallFrame{ function: other, env: parent }}
				bridge_sites: [BridgeSite{SourceSite{caller, doc.forms[0]}, 0}]
			}
		}
	}
	before_function := machine.function
	before_environment := machine.env
	before_stack := machine.stack.clone()
	before_frames := machine.frames.clone()
	before_sites := machine.bridge_sites.clone()
	before_wind := machine.wind
	before_transfer := vm.wind_transfer_function
	before_active := vm.active.len
	mut rejected := ?IError(none)
	bridge_buffer_action(mut vm, mut machine, kind, target) or { rejected = err }
	if kind == .tail_replacement {
		assert rejected == none
		assert machine.bridge_sites.len == 1
		assert machine.bridge_sites[0].depth == 1
		assert voidptr(machine.bridge_sites[0].site.function) == voidptr(caller)
		assert machine.frames.len == 1
	} else {
		err := rejected or { return error('bridge preparation ignored the zero chunk budget') }
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
		assert voidptr(machine.function) == voidptr(before_function)
		assert voidptr(machine.env) == voidptr(before_environment)
		assert machine.stack.len == before_stack.len
		for i, value in before_stack { assert eqv(machine.stack[i], value) }
		assert machine.frames.len == before_frames.len
		for i, value in before_frames {
			assert voidptr(machine.frames[i].function) == voidptr(value.function)
			assert voidptr(machine.frames[i].env) == voidptr(value.env)
		}
		assert machine.bridge_sites.len == before_sites.len
		for i, value in before_sites {
			assert voidptr(machine.bridge_sites[i].site.function) == voidptr(value.site.function)
			assert machine.bridge_sites[i].site.origin == value.site.origin
			assert machine.bridge_sites[i].depth == value.depth
		}
		assert voidptr(machine.wind) == voidptr(before_wind)
		assert voidptr(vm.wind_transfer_function) == voidptr(before_transfer)
	}
	assert parent.slots[0].as_integer()! == 41
	if kind == .early_return { assert machine.env.slots[6].as_integer()! == 41 }
	assert vm.active.len == before_active
	assert vm.owner.bounded_files.interrupted == none
	return vm.call(vm.lookup('saved')!, [])
}

fn bridge_buffer_case(kind BridgeBufferCase) ! {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define cell (let ((n 41)) (cons (lambda () (set! n (+ n 1)) n) (lambda () n))))
		(define (saved) ((cdr cell)))')!
	assert instance.run(fn [kind] (mut vm VM) !Value {
		return check_bridge_buffer_case(mut vm, kind)
	})!.as_integer()! == 41
	assert instance.eval('(saved)')!.as_integer()! == 41
	assert instance.eval_alt('saved()')!.as_integer()! == 41
	assert instance.eval('((car cell))')!.as_integer()! == 42
	assert instance.eval('(saved)')!.as_integer()! == 42
}

fn test_denied_non_tail_bridge_growth_preserves_the_callers_buffers() { bridge_buffer_case(.entry)! }
fn test_denied_tail_bridge_growth_preserves_the_callers_buffers() { bridge_buffer_case(.tail_entry)! }
fn test_full_bridge_buffer_replaces_tail_provenance_without_allocation() { bridge_buffer_case(.tail_replacement)! }
fn test_denied_return_bridge_growth_preserves_the_return_marker_and_frames() { bridge_buffer_case(.early_return)! }
fn test_denied_wind_bridge_growth_preserves_the_active_wind_and_caller() { bridge_buffer_case(.wind_site)! }
fn test_denied_wind_operand_growth_preserves_the_active_wind_and_caller() { bridge_buffer_case(.wind_stack)! }
fn test_denied_wind_scope_preserves_the_active_wind_and_caller() { bridge_buffer_case(.wind_scope)! }
fn test_denied_continuation_site_growth_preserves_the_invocation() { bridge_buffer_case(.restore_site)! }
fn test_denied_continuation_operand_growth_preserves_the_invocation() { bridge_buffer_case(.restore_stack)! }
fn test_denied_continuation_frame_growth_preserves_the_invocation() { bridge_buffer_case(.restore_frames)! }
