module scheme

import reader

enum LibraryStatus as u8 {
	registered
	initializing
	suspended
	ready
	failed
}

@[heap]
struct Library {
	name        LibraryName
	identity    &LibraryIdentity = unsafe { nil }
	source_path string
	space       &Namespace
mut:
	declaration &LibraryDeclaration = unsafe { nil }
	exports     []LibraryBinding
	status      LibraryStatus
	initializer Value
	active      int
}

@[heap]
struct LibraryRegistry {
mut:
	entries      map[string]&Library
	paths        []string
	source_roots map[string]string
}

@[heap]
struct LibraryImports {
	sets []ImportSet
}

@[heap]
struct LibraryImportState {
	request &LibraryImports
	target  &Namespace = unsafe { nil }
	caller  string
	result  Value
}

struct LibraryCursor {
	library &Library
mut:
	next int
}

// Persistent exports contain no lexical/compiler-only SyntaxBinding fields.
// Variable exports store their external name and slot. Builtin catalogs retain
// encoded report slots until import selection, using the library's report space.
struct LibraryBinding {
	name   string
	slot   int                   = -1
	syntax &LibrarySyntaxBinding = unsafe { nil }
}

@[heap]
struct LibrarySyntaxBinding {
	kind        SyntaxBindingKind
	name        string
	namespace   &Namespace         = unsafe { nil }
	transformer &SyntaxTransformer = unsafe { nil }
}

@[direct_array_access]
fn compact_library_exports(items []NamespaceImport) []LibraryBinding {
	mut result := filled_storage(items.len, LibraryBinding{})
	for i, item in items {
		container_store_validated(mut result, i, compact_library_export(item.name, item.binding))
	}
	return result
}

@[inline]
fn compact_library_export(name string, binding SyntaxBinding) LibraryBinding {
	return if binding.kind == .global {
		LibraryBinding{ name: name, slot: binding.global_slot }
	} else {
		LibraryBinding{ name: name, syntax: &LibrarySyntaxBinding{ kind: binding.kind, name: binding.name, namespace: binding.namespace, transformer: binding.transformer } }
	}
}

@[direct_array_access]
fn append_library_exports(mut result []NamespaceImport, items []LibraryBinding, space &Namespace) {
	if items.len == 0 { return }
	start := result.len
	// The batch is private. Fill the new range before validation/publication;
	// binding construction cannot call user code or allocate nested payloads.
	unsafe { result.grow_len(items.len) }
	for i, item in items {
		binding := if isnil(item.syntax) {
			SyntaxBinding{ kind: .global, name: item.name, global_slot: item.slot,
				namespace: if report_slot(space, item.slot) { space } else { unsafe { nil } } }
		} else {
			SyntaxBinding{ kind: item.syntax.kind, name: item.syntax.name, namespace: item.syntax.namespace, transformer: item.syntax.transformer, top_level: item.syntax.kind == .transformer }
		}
		container_store_validated(mut result, start + i, NamespaceImport{item.name, binding})
	}
}

fn (mut vm VM) library_registry() &LibraryRegistry {
	if isnil(vm.libraries) { vm.libraries = &LibraryRegistry{} }
	return vm.libraries
}

fn (mut vm VM) register_library(declaration &LibraryDeclaration) ! {
	mut registry := vm.library_registry()
	if declaration.name.parts[0].text == 'scheme' && !declaration.name.parts[0].number {
		return failure('the scheme library namespace is reserved')
	}
	if vile_base_name(declaration.name) { return failure('the vile base library is reserved') }
	if prior := registry.entries[declaration.name.key] {
		if voidptr(prior.identity) == voidptr(declaration.identity) { return }
		return failure('library ${declaration.name.display} is already defined')
	}
	registry.entries[declaration.name.key] = &Library{
		name:        declaration.name
		identity:    declaration.identity
		source_path: declaration.source_path
		space:       &Namespace{ writable: true, implicit_syntax: false }
		declaration: declaration
	}
}

// Resolve the complete graph before executing any Scheme initializer. DFS uses
// explicit cursors, so deep dependency chains consume no native recursion.
fn (mut vm VM) library_plan(request &LibraryImports, caller string) ![]&Library {
	mut result := []&Library{}
	mut colors := map[string]u8{}
	for spec in request.sets {
		root := vm.resolve_library(spec.library, spec.caller_path(caller), spec.search_root)!
		if root.status == .ready || colors[root.name.key] == 2 { continue }
		mut pending := [LibraryCursor{ library: root }]
		colors[root.name.key] = 1
		for pending.len > 0 {
			last := pending.len - 1
			library := pending[last].library
			if library.status == .failed {
				return failure('library ${library.name.display} initialization previously failed')
			}
			if library.status == .suspended {
				return failure('library ${library.name.display} initialization is suspended; resume its continuation')
			}
			if library.status == .initializing || library.active > 0 {
				return failure('library ${library.name.display} initialization is already in progress')
			}
			imports := library.declaration.imports
			if pending[last].next < imports.len {
				specification := imports[pending[last].next]
				pending[last].next++
				dependency := vm.resolve_library(specification.library, specification.caller_path(library.source_path), specification.search_root)!
				if dependency.status == .ready || colors[dependency.name.key] == 2 { continue }
				if colors[dependency.name.key] == 1 {
					return failure('cyclic library dependency: ${library.name.display} -> ${dependency.name.display}')
				}
				colors[dependency.name.key] = 1
				pending << LibraryCursor{ library: dependency }
			} else {
				colors[library.name.key] = 2
				result << library
				pending.pop()
			}
		}
	}
	return result
}

fn library_procedure(owner &Owner, function &Function, name string) Value {
	return procedure_value(&Procedure{ owner: owner, mode: .closure, function: function, name: name })
}

@[direct_array_access]
fn (mut vm VM) import_driver(request &LibraryImports, target &Namespace, caller string, result Value) !Value {
	if !isnil(target) && !target.writable { return failure('environment does not permit imports') }
	// Root imports may replace interaction bindings. Save the pristine names and
	// values first, before an alias replaces a standard name's original location.
	if isnil(target) { vm.report_environment(5)! }
	plan := vm.library_plan(request, caller)!
	// Each library occupies a constant operand; instruction positions themselves
	// are full-width cursors and need not fit an operand.
	if plan.len > 2147483647 { return failure('library import exceeds constant operand range') }
	instruction_count := library_instruction_count(plan.len, 3, 2)!
	state := &LibraryImportState{ request: request, target: target, caller: caller, result: result }
	mut function := &Function{ code: unsafe { nil }, constants: value_storage(plan.len + 1), instructions: filled_storage(instruction_count, Instruction{}) }
	function.constants[0] = payload_value(.library_import_state, state)
	for i, library in plan {
		initializer := vm.library_initializer(library)!
		container_store_validated(mut function.constants, i + 1, initializer)
		container_store_validated(mut function.instructions, i * 3, bridge_instruction(.constant, i + 1, 0))
		container_store_validated(mut function.instructions, i * 3 + 1, bridge_instruction(.call, 0, 0))
		container_store_validated(mut function.instructions, i * 3 + 2, bridge_instruction(.drop, 0, 0))
	}
	container_store_validated(mut function.instructions, plan.len * 3, bridge_instruction(.library_commit, 0, 0))
	container_store_validated(mut function.instructions, plan.len * 3 + 1, bridge_instruction(.ret, 0, 0))
	return library_procedure(vm.owner, function, 'library import')
}

@[direct_array_access]
fn (mut vm VM) library_initializer(library &Library) !Value {
	mut instance := unsafe { &Library(library) }
	if instance.initializer.tag == .procedure { return instance.initializer }
	declaration := instance.declaration
	instruction_count := library_instruction_count(declaration.forms.len, 2, 4)!
	instance_value := payload_value(.library_instance, instance)
	before := library_procedure(vm.owner, &Function{
		code:         unsafe { nil }
		constants:    [instance_value]
		instructions: [
			bridge_instruction(.library_mark_enter, 0, 0),
			bridge_instruction(.ret, 0, 0),
		]
	}, 'library enter')
	after := library_procedure(vm.owner, &Function{
		code:         unsafe { nil }
		constants:    [instance_value]
		instructions: [
			bridge_instruction(.library_mark_leave, 0, 0),
			bridge_instruction(.ret, 0, 0),
		]
	}, 'library leave')
	mut code := vm.new_code(declaration.code.doc, vm.next_context(), instance.space, declaration.code.source_path)
	code.generated = declaration.code.generated
	code.sources = declaration.code.sources
	// The driver shares generated syntax and included documents, so it must
	// also preserve their detached graph identities. Active compiler stacks
	// stay private to this new Code.
	if !isnil(declaration.code.graphs) {
		code.enable_datum_graphs()
		code.graphs.generated = declaration.code.graphs.generated
		code.graphs.staged = declaration.code.graphs.staged
		code.graphs.literals = declaration.code.graph_literal_owner()
	}
	state := &LibraryImportState{ request: &LibraryImports{ sets: declaration.imports }, target: instance.space, caller: instance.source_path }
	mut body := &Function{
		code:         code
		constants:    [
			payload_value(.library_import_state, state),
			instance_value,
		]
		instructions: filled_storage(instruction_count, Instruction{})
	}
	body.instructions[0] = bridge_instruction(.library_commit, 0, 0)
	body.instructions[1] = bridge_instruction(.drop, 0, 0)
	for i, id in declaration.forms {
		origin := code.source_origin(id)
		container_store_validated(mut body.instructions, i * 2 + 2, Instruction{ op: .source_form, a: id, origin: origin })
		container_store_validated(mut body.instructions, i * 2 + 3, Instruction{ op: .drop, origin: origin })
	}
	container_store_validated(mut body.instructions, declaration.forms.len * 2 + 2, bridge_instruction(.library_complete, 1, 0))
	container_store_validated(mut body.instructions, declaration.forms.len * 2 + 3, bridge_instruction(.ret, 0, 0))
	// The driver retains uncompiled forms, but never a borrow of the VM.
	code.release_compile_borrows()
	body_procedure := library_procedure(vm.owner, body, 'library body')
	wrapper := &Function{
		code:         unsafe { nil }
		slot_count:   5
		constants:    [before, body_procedure, after, instance_value]
		instructions: [
			bridge_instruction(.library_init_guard, 3, 0),
			bridge_instruction(.constant, 0, 0),
			bridge_instruction(.define_local, 0, 0),
			bridge_instruction(.drop, 0, 0),
			bridge_instruction(.constant, 1, 0),
			bridge_instruction(.define_local, 0, 1),
			bridge_instruction(.drop, 0, 0),
			bridge_instruction(.constant, 2, 0),
			bridge_instruction(.define_local, 0, 2),
			bridge_instruction(.drop, 0, 0),
			bridge_instruction(.wind_init, 0, 0),
			bridge_instruction(.wind_enter, 0, 0),
			bridge_instruction(.wind_leave, 0, 0),
			bridge_instruction(.wind_finish, 0, 0),
			bridge_instruction(.ret, 0, 0),
		]
	}
	instance.initializer = library_procedure(vm.owner, wrapper, 'library initializer')
	return instance.initializer
}

fn (mut vm VM) commit_library_imports(state &LibraryImportState) !Value {
	mut items := []NamespaceImport{}
	// No slice or pointer into this buffer escapes; later import sets may grow it.
	unsafe { items.flags.set(.noslices) }
	defer { unsafe { items.free() } }
	for spec in state.request.sets {
		library := vm.resolve_library(spec.library, spec.caller_path(state.caller), spec.search_root)!
		if library.status != .ready {
			return failure('library ${library.name.display} has not finished initialization')
		}
		mut selected := transformed_imports(spec, library.exports)!
		defer { selected.release() }
		append_library_exports(mut items, selected.items, library.space)
	}
	check_import_collisions(items)!
	if !isnil(state.target) {
		for item in items {
			if vm.namespace_has_binding(state.target, item.name) && !same_syntax_binding(vm.namespace_binding(state.target, item.name), item.binding) {
				return failure('import conflicts with existing binding ${binding_diagnostic_name(item.name)}')
			}
		}
	}
	for item in items { vm.install_import(state.target, item) }
	if state.result.tag == .environment {
		mut target := unsafe { &Namespace(state.target) }
		target.writable = false
	}
	return state.result
}

fn (mut vm VM) complete_library(library &Library) ! {
	mut instance := unsafe { &Library(library) }
	if instance.status == .ready { return }
	mut exports := filled_storage(instance.declaration.exports.len, NamespaceImport{})
	for i, spec in instance.declaration.exports {
		binding := vm.namespace_binding(instance.space, spec.internal)
		if binding.kind == .global && binding.global_slot < 0 {
			return library_file_error(instance.declaration.code, spec.origin, failure('library ${instance.name.display} exports unbound identifier ${binding_diagnostic_name(spec.external)}'))
		}
		container_store_validated(mut exports, i, NamespaceImport{spec.external, binding})
	}
	check_import_collisions(exports)!
	instance.exports = compact_library_exports(exports)
	instance.status = .ready
	// Escaped closures/continuations retain their own code and winders. The
	// registry needs neither an initializer nor its uncompiled source anymore.
	instance.initializer = unspecified()
	instance.declaration = unsafe { nil }
}

fn (mut vm VM) install_library_primitive() {
	vm.environment_constructor = procedure_value(&Procedure{ owner: vm.owner, mode: .library_environment, name: 'environment' })
	vm.bind_global('environment', vm.environment_constructor)
}

pub fn (mut vm VM) environment(import_sets []Value) !Value {
	return vm.call(vm.environment_constructor, import_sets)
}

fn (mut vm VM) library_environment_driver(import_sets []Value, caller string) !Value {
	mut code := vm.new_code(reader.Document{}, vm.next_context(), unsafe { nil }, caller)
	mut converter := DatumCompiler{ code: code }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	mut sets := filled_storage(import_sets.len, ImportSet{})
	for i, value in import_sets {
		set := b.import_set(converter.convert(value, 0)!)!
		container_store_validated(mut sets, i, set)
	}
	space := &Namespace{ writable: true, implicit_syntax: false }
	result := payload_value(.environment, &EvalEnvironment{ owner: vm.owner, space: space })
	return vm.import_driver(&LibraryImports{ sets: sets }, space, caller, result)
}

// Validate allocation arithmetic before multiplying. The generated drivers use
// sequential instruction cursors; only their constants carry i32 operands.
fn library_instruction_count(count int, stride int, extra int) !int {
	maximum := i64(9223372036854775807) / i64(sizeof(Instruction))
	if count < 0 || stride <= 0 || extra < 0 || extra > maximum || count > (maximum - extra) / stride {
		return failure('library instruction storage exceeds supported range')
	}
	return count * stride + extra
}
