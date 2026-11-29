module scheme

import arena
import reader

// BoundedVM owns an arena for its VM, including initial bindings, parsing,
// compilation, evaluation, native reentry and nested scratch arenas.
// Use one handle per thread or synchronize host access. Values and ordinary
// errors returned by this handle remain valid until close().
@[nocopy]
pub struct BoundedVM {
mut:
	region arena.Arena
	vm     &VM
	files  &BoundedFiles = unsafe { nil }
	state  BoundedState
}

enum BoundedState {
	idle
	running
	failed
	closed
}

const vm_chunk_failure = ResourceLimitRequest{ kind: .vm_chunk_bytes, requested: 0 }
const vm_backing_failure = ResourceLimitRequest{ kind: .vm_allocation, requested: 0 }

enum BoundedOperation {
	initialize
	eval_source
	call_procedure
	work
}

struct BoundedInput {
	mode      BoundedOperation
	options   Options
	source    string
	syntax    SourceSyntax
	procedure Value
	args      []Value
	work      EvaluationFn = unsafe { nil }
}

struct BoundedResult {
mut:
	value     Value
	error     ?IError
	exhausted ?arena.AllocationFailure
}

// new_bounded includes VM initialization in the hard backing-chunk budget.
// Zero limits reject the first chunk. Close the returned handle to release
// its files and all VM allocations.
pub fn new_bounded(options Options, limits arena.ChunkLimits) !BoundedVM {
	validate_vm_options(options)!
	region := arena.try_new(limits: limits) or { return &vm_backing_failure }
	mut instance := BoundedVM{ region: region, vm: unsafe { nil } }
	instance.run_input(BoundedInput{ mode: .initialize, options: options }) or {
		instance.close() or {}
		return err
	}
	return instance
}

// chunk_usage reports live, peak live and cumulative backing chunk bytes.
pub fn (instance &BoundedVM) chunk_usage() ?arena.ChunkUsage {
	if instance.state == .closed { return none }
	return instance.region.chunk_usage()
}

// eval evaluates source in this VM. Parsing and supported aggregate operations
// can return ResourceLimitRequest before publication and keep the VM reusable.
// An allocator failure elsewhere quarantines it and releases owned descriptors.
pub fn (mut instance BoundedVM) eval(source string) !Value {
	return instance.run_input(BoundedInput{ mode: .eval_source, source: source })
}

// eval_alt reads Vile syntax using the same VM, bindings and allocation limits.
pub fn (mut instance BoundedVM) eval_alt(source string) !Value {
	return instance.run_input(BoundedInput{ mode: .eval_source, source: source, syntax: .vile })
}

// call invokes a published procedure in the same allocation domain.
pub fn (mut instance BoundedVM) call(procedure Value, args []Value) !Value {
	return instance.run_input(BoundedInput{ mode: .call_procedure, procedure: procedure, args: args })
}

// run executes host code with all VM host APIs available under the same limit.
// Reenter through the callback's VM. Host code explicitly selecting another
// allocator, allocating through C, or starting threads manages those resources.
pub fn (mut instance BoundedVM) run(work EvaluationFn) !Value {
	return instance.run_input(BoundedInput{ mode: .work, work: work })
}

fn (mut instance BoundedVM) run_input(input BoundedInput) !Value {
	if instance.state != .idle { return failure('bounded VM is busy, exhausted, or closed') }
	instance.state = .running
	// A host panic can also interrupt publication. Its original panic continues
	// across the entry, while the owner still releases descriptors and is closable.
	defer {
		if instance.state == .running {
			instance.state = .failed
			if !isnil(instance.files) { instance.files.abort() }
		}
	}
	mut result := BoundedResult{}
	instance.run_selected(input, mut result)
	if !isnil(instance.files) && result.exhausted == none {
		result.exhausted = instance.files.interrupted
	}
	if kind := result.exhausted {
		instance.state = .failed
		if !isnil(instance.files) { instance.files.abort() }
		if kind == .chunk_limit { return &vm_chunk_failure }
		return &vm_backing_failure
	}
	if !isnil(instance.vm) && !isnil(instance.vm.goops)
		&& instance.vm.goops.bootstrap_failed && !instance.vm.goops.starting {
		instance.state = .failed
		if !isnil(instance.files) { instance.files.abort() }
		if err := result.error { return err }
		return &goops_bootstrap_interrupted
	}
	instance.state = .idle
	if err := result.error { return err }
	return result.value
}

fn (mut instance BoundedVM) run_selected(input BoundedInput, mut result BoundedResult) {
	instance.region.push()
	defer { instance.region.pop() }
	defer {
		if message := recover() {
			result.exhausted = arena.allocation_failure() or { panic(message) }
		}
	}
	match input.mode {
		.initialize {
			instance.files = &BoundedFiles{}
			instance.vm = make_vm(input.options, instance.files)
		}
		.eval_source {
			mut state := SourceReadState{}
			result.value = instance.vm.eval_with_read_state(input.source, input.syntax, mut state) or {
				result.error = err
				return
			}
		}
		.call_procedure {
			result.value = instance.vm.call(input.procedure, input.args) or {
				result.error = err
				return
			}
		}
		.work {
			result.value = input.work(mut instance.vm) or {
				result.error = err
				return
			}
		}
	}
}

// close flushes and closes remaining owned files and releases the arena. After
// exhaustion its descriptors have already been closed, without invoking host
// callbacks or attempting to allocate for buffered output.
pub fn (mut instance BoundedVM) close() ! {
	if instance.state == .closed { return }
	if instance.state == .running { return failure('bounded VM is running') }
	instance.state = .closed
	defer { instance.region.free() }
	if !isnil(instance.files) { instance.files.close()! }
}

// These links are allocated before opening a descriptor. Cleanup can release a
// partially constructed port even if publication was interrupted by its allocator.
enum MachineBuffer {
	stack
	frames
	bridge_sites
}

struct BoundedFiles {
	argument_list   fn ([]Value) !Value = bounded_argument_list
	reserve_buffer  fn (mut Machine, MachineBuffer, int) ! = bounded_reserve_buffer
	activate        fn (mut Machine, &Function, &Environment, bool) !&Environment = bounded_activation
	next_method     fn (&VM, &Environment, &Function, Value, []Value) !Value = bounded_goops_next
	build_program   fn (&VM, reader.Document, u64, &Namespace, string, bool) !&Function = bounded_build_program
	compile_form    fn (mut VM, mut Machine, reader.NodeId) !&Function = bounded_compile_form
	compile_value   fn (mut VM, Value, Value, string) !&Function = bounded_compile_value
	enter_program   fn (mut VM, mut Machine) !ActiveEntry = bounded_enter_program
	enter_call      fn (mut VM, mut Machine, Value, []Value) !ActiveEntry = bounded_enter_call
	read_source     fn (&VM, SourceInput) !reader.Document           = read_bounded_source
	binding_name    fn (string, reader.ReadOptions) !string = bounded_binding_name
	publish_binding fn (mut VM, &Namespace, string, Value) !int = bounded_publish_binding
	apply_primitive fn (Primitive, []Value, string) !Value = bounded_primitive
mut:
	head &BoundedFileLink = unsafe { nil }
	interrupted ?arena.AllocationFailure
}

struct BoundedFileLink {
mut:
	files  &BoundedFiles
	stream &PortFileStream
	prev   &BoundedFileLink = unsafe { nil }
	next   &BoundedFileLink = unsafe { nil }
}

fn (mut files BoundedFiles) track(mut stream PortFileStream) {
	link := &BoundedFileLink{ files: &files, stream: &stream, next: files.head }
	if !isnil(files.head) { files.head.prev = link }
	stream.bounded_link = link
	files.head = link
}

fn (mut link BoundedFileLink) unlink() {
	if isnil(link.prev) { link.files.head = link.next } else { link.prev.next = link.next }
	if !isnil(link.next) { link.next.prev = link.prev }
	link.stream.bounded_link = unsafe { nil }
}

fn (mut files BoundedFiles) abort() {
	for !isnil(files.head) {
		mut stream := files.head.stream
		if stream.file.is_opened { stream.close_resource() or {} }
		stream.release_file_resource()
	}
}

fn (mut files BoundedFiles) close() ! {
	mut first := ?IError(none)
	for !isnil(files.head) {
		mut stream := files.head.stream
		stream.close() or { if first == none { first = err } }
	}
	if err := first { return err }
}
