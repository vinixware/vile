module scheme

import arena
import sync.stdatomic

// The collector may deliver a callback on another thread. Only publish a node
// here. The VM owner runs Scheme at the next outer execution or explicit drain.
struct GoopsCollectedFinalizer {
	queue &GoopsFinalizerQueue
	tag   Kind
mut:
	object Value
	next   &GoopsCollectedFinalizer = unsafe { nil }
}

struct GoopsFinalizerQueue {
mut:
	ready stdatomic.AtomicVal[voidptr]
}

struct GoopsManualFinalizer {
mut:
	object GoopsWeakValue
	next   &GoopsManualFinalizer = unsafe { nil }
}

struct GoopsFinalizers {
mut:
	collector    &GoopsFinalizerQueue = unsafe { nil }
	pending      &GoopsCollectedFinalizer = unsafe { nil }
	manual       &GoopsManualFinalizer = unsafe { nil }
	last         &GoopsManualFinalizer = unsafe { nil }
	spare        &GoopsManualFinalizer = unsafe { nil }
	draining     bool
}

@[inline]
fn (mut vm VM) register_goops_finalizer(class &GoopsClass, object Value) Value {
	if class.finalizer.is_callable() { vm.track_goops_finalizer(object) }
	return object
}

fn (mut vm VM) track_goops_finalizer(object Value) {
	mut state := vm.goops.finalizers
	if isnil(state) {
		state = unsafe { &GoopsFinalizers(vm.goops.allocator.calloc(int(sizeof(GoopsFinalizers)))) }
		vm.goops.finalizers = state
	}
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.GC_base(object.pointer()) == object.pointer() {
			// Registrations may survive an arena-owned VM. The queue itself is
			// collector-owned and never points back to the VM or its arena.
			if isnil(state.collector) {
				state.collector = unsafe { &GoopsFinalizerQueue(arena.heap_allocator().calloc(int(sizeof(GoopsFinalizerQueue)))) }
			}
			mut node := unsafe { &GoopsCollectedFinalizer(arena.heap_allocator().calloc(int(sizeof(GoopsCollectedFinalizer)))) }
			unsafe { *node = GoopsCollectedFinalizer{ queue: state.collector, tag: object.tag } }
			unsafe { C.GC_register_finalizer_no_order(object.pointer(), enqueue_goops_finalizer, node, nil, nil) }
			return
		}
	}
	// No per-object reclamation occurs in an arena or with -gc none. A host
	// drains these registrations before it releases the region. Tokens let a
	// longer-lived VM safely skip a region already released by the host.
	mut node := state.spare
	if isnil(node) {
		node = unsafe { &GoopsManualFinalizer(vm.goops.allocator.calloc(int(sizeof(GoopsManualFinalizer)))) }
	} else {
		state.spare = node.next
	}
	unsafe { *node = GoopsManualFinalizer{ object: goops_weak(object) } }
	if isnil(state.last) { state.manual = node } else { state.last.next = node }
	state.last = node
}

$if gcboehm ?&& !gcboehm_leak ? {
	fn enqueue_goops_finalizer(object voidptr, data voidptr) {
		mut node := unsafe { &GoopsCollectedFinalizer(data) }
		node.object = payload_value(node.tag, object)
		for {
			head := node.queue.ready.load()
			node.next = unsafe { &GoopsCollectedFinalizer(head) }
			if node.queue.ready.compare_and_swap(head, voidptr(node)) { return }
		}
	}
}

// finalize_instances runs pending collector callbacks and finalizes registered
// manually managed instances. Call it before freeing an owned arena. Each call
// processes a snapshot; instances created by a callback wait for a later call.
// A failing callback is consumed, and remaining callbacks can be retried.
pub fn (mut vm VM) finalize_instances() ! {
	vm.ready()!
	vm.drain_goops_finalizers(true)!
}

fn (mut vm VM) drain_goops_finalizers(manual bool) ! {
	mut state := vm.goops.finalizers
	if isnil(state) || state.draining { return }
	state.draining = true
	defer { state.draining = false }
	last := state.last
	if !isnil(state.collector) && isnil(state.pending) {
		state.pending = unsafe { &GoopsCollectedFinalizer(state.collector.ready.swap(nil)) }
	}
	for !isnil(state.pending) {
		mut node := state.pending
		state.pending = node.next
		object := node.object
		node.next = unsafe { nil }
		node.object = unspecified()
		vm.run_goops_finalizer(object)!
	}
	if !manual || isnil(last) { return }
	for !isnil(state.manual) {
		mut node := state.manual
		done := voidptr(node) == voidptr(last)
		state.manual = node.next
		if isnil(state.manual) { state.last = unsafe { nil } }
		object := node.object.get()
		unsafe { *node = GoopsManualFinalizer{ next: state.spare } }
		state.spare = node
		if value := object { vm.run_goops_finalizer(value)! }
		if done { break }
	}
}

fn (mut vm VM) run_goops_finalizer(object Value) ! {
	callback := vm.goops_class_for(object)!.finalizer
	if callback.is_callable() { vm.call_small(callback, object, unspecified(), 1)! }
}
