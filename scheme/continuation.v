module scheme

import reader

@[heap]
struct Continuation {
	owner          &Owner = unsafe { nil }
	context        u64
	wind           &WindFrame   = unsafe { nil }
	function       &Function    = unsafe { nil }
	env            &Environment = unsafe { nil }
	ip             int
	base           int
	origin         reader.NodeId = reader.no_node
	stack          []Value
	frames         []CallFrame
	bridge_sites   []BridgeSite
	parameters     &ParameterBinding   = unsafe { nil }
	parameter_base &ParameterBinding   = unsafe { nil }
	close_failure  &CustomCloseFailure = unsafe { nil }
}

// This signal unwinds reentrant V callbacks to the active Scheme invocation
// that owns the continuation. Ordinary Scheme jumps restore directly instead.
struct ContinuationTransfer {
	Error
	continuation &Continuation
	result       Value
}

fn (e &ContinuationTransfer) msg() string {
	return 'Scheme continuation transfer'
}

// is_control_transfer lets native callbacks preserve nonlocal Scheme/host control
// when handling errors themselves. Propagating eval/call with ! does this too.
pub fn is_control_transfer(err IError) bool {
	return err is ContinuationTransfer || err is ExitRequest || err is CancellationRequest || err is ArenaUsageLimitRequest || err is ResourceLimitRequest
}

fn (mut vm VM) next_context() u64 {
	vm.serial++
	return vm.serial
}

fn (mut vm VM) leave_context() {
	index := vm.active.len - 1
	// Runtime failure abandons this entry's dynamic bindings without running
	// Scheme winders. Host flush callbacks during descriptor cleanup must see
	// the enclosing entry's parameter base, not the abandoned inner extent.
	vm.active[index].parameters = vm.active[index].parameter_base
	vm.active[index].cleanup_goops_migrations()
	vm.active[index].cleanup_custom_port_leases()
	vm.active[index].cleanup_library_context()
	vm.cleanup_file_context(vm.active[index].context)
	vm.active[index].cleanup_goops_method_cache()
	vm.active[index].cleanup_goops_applicability_cache()
	vm.pop_active_context()
}

@[inline]
fn (mut vm VM) pop_active_context() {
	index := vm.active.len - 1
	container_store_validated(mut vm.active, index, unsafe { &Machine(nil) })
	unsafe { vm.active.len = index }
}

fn (vm &VM) continuation_target(context u64) u64 {
	for i := vm.active.len - 1; i >= 0; i-- {
		machine := vm.active[i]
		if machine.context == context || machine.logical_context == context {
			return machine.context
		}
	}
	return 0
}

fn escape_environment(env &Environment) {
	mut cursor := EnvironmentRef{env}
	for !isnil(cursor.value) {
		mut current := cursor.value
		if current.escaped { break }
		current.escaped = true
		cursor = EnvironmentRef{current.parent}
	}
}

fn (m &Machine) capture(owner &Owner, call_base int) &Continuation {
	// Every live activation must stay out of the return cache and tail-reuse
	// path, including callers that never created a lexical closure themselves.
	escape_environment(m.env)
	for frame in m.frames { escape_environment(frame.env) }
	return &Continuation{
		owner:          owner
		context:        m.logical_context
		wind:           m.wind
		parameters:     m.parameters
		parameter_base: m.parameter_base
		close_failure:  m.close_failure
		function:       m.function
		env:            m.env
		ip:             m.ip
		base:           m.base
		origin:         m.origin
		stack:          copy_values(m.stack, 0, call_base)
		frames:         m.frames.clone()
		bridge_sites:   m.bridge_sites.clone()
	}
}

fn (mut m Machine) transfer(mut vm VM, continuation &Continuation, result Value) !bool {
	target := vm.continuation_target(continuation.context)
	destination := if target != 0 && target != m.context {
		unsafe { &WindFrame(nil) }
	} else {
		continuation.wind
	}
	if !same_wind(m.wind, destination) {
		m.start_wind_transfer(mut vm, continuation, result, destination)!
		return true
	}
	if target != 0 && target != m.context { return false }
	m.reserve_restore_buffers(vm, continuation)!
	m.restore(continuation, result)
	return true
}

fn (mut m Machine) accept_transfer(mut vm VM, err IError) !bool {
	if err is ContinuationTransfer {
		if voidptr(err.continuation.owner) != voidptr(vm.owner) {
			return failure('continuation belongs to another VM')
		}
		return m.transfer(mut vm, err.continuation, err.result)
	}
	return false
}

fn (mut m Machine) reserve_restore_buffers(vm &VM, continuation &Continuation) ! {
	m.reserve_buffer(vm, .stack, continuation.stack.len + 1)!
	m.reserve_buffer(vm, .frames, continuation.frames.len)!
	m.reserve_buffer(vm, .bridge_sites, continuation.bridge_sites.len)!
}

@[direct_array_access]
fn (mut m Machine) restore(continuation &Continuation, result Value) {
	// Snapshots own separate immutable buffers. Restore into this invocation's
	// private buffers so multi-shot jumps can reuse capacity without mutating
	// the snapshot or allocating a fresh stack on every invocation.
	m.truncate(0)
	m.stack << continuation.stack
	m.push(result)
	for i in 0 .. m.frames.len { container_store_validated(mut m.frames, i, CallFrame{}) }
	unsafe { m.frames.len = 0 }
	m.frames << continuation.frames
	m.release_bridge_sites(-1)
	m.bridge_sites << continuation.bridge_sites
	m.function = continuation.function
	m.env = continuation.env
	m.ip = continuation.ip
	m.base = continuation.base
	m.origin = continuation.origin
	m.logical_context = continuation.context
	m.wind = continuation.wind
	m.parameters = continuation.parameters
	m.parameter_base = continuation.parameter_base
	m.close_failure = continuation.close_failure
	m.finished = isnil(continuation.function)
	// Preserve this invocation's step count; jumping cannot reset its budget.
}
