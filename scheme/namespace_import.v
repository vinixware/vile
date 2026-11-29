module scheme

import reader

// new_environment creates an isolated mutable namespace with the core syntax.
// Import procedures and macros explicitly; interaction bindings are not copied.
// This host API is distinct from the report/null environment specifiers.
pub fn (mut vm VM) new_environment() !Value {
	vm.ready()!
	return payload_value(.environment, &EvalEnvironment{ owner: vm.owner, space: &Namespace{ writable: true } })
}

pub fn (mut vm VM) define_in(environment Value, name string, value Value, options reader.ReadOptions) ! {
	vm.ready()!
	space := vm.environment_space(environment)!
	vm.bind_global_in(space, vm.host_binding_name(name, options)!, value)!
}

pub fn (vm &VM) lookup_in(environment Value, name string, options reader.ReadOptions) !Value {
	vm.ready()!
	space := vm.environment_space(environment)!
	slot := vm.global_index_in(space, vm.host_binding_name(name, options)!)!
	return if report_slot(space, slot) { vm.pristine_standard(-slot - 2) } else { vm.read_global(slot) }
}

fn (vm &VM) namespace_has_binding(space &Namespace, name string) bool {
	if isnil(space) {
		return name in *vm.bindings || (!isnil(vm.syntax) && name in vm.syntax.entries)
	}
	return name in space.bindings || (!isnil(space.syntax) && name in space.syntax.entries)
}

fn (vm &VM) namespace_binding(space &Namespace, name string) SyntaxBinding {
	if isnil(space) {
		if !isnil(vm.syntax) {
			if binding := vm.syntax.entries[name] {
				return vm.imported_syntax_binding(space, name, binding)
			}
		}
		if slot := (*vm.bindings)[name] {
			return SyntaxBinding{ kind: .global, name: name, global_slot: slot, assignable: name !in vm.imported }
		}
		if special_name(name) && name !in vm.keyword_variables {
			return SyntaxBinding{ kind: .keyword, name: name }
		}
	} else {
		if !isnil(space.syntax) {
			if binding := space.syntax.entries[name] {
				return vm.imported_syntax_binding(space, name, binding)
			}
		}
		if slot := space.bindings[name] {
			return SyntaxBinding{ kind: .global, name: name, namespace: space, global_slot: slot, assignable: space.writable && name !in space.imported }
		}
		if space.implicit_syntax && special_name(name) && name !in space.keyword_variables {
			return SyntaxBinding{ kind: .keyword, name: name, namespace: space }
		}
	}
	return SyntaxBinding{ kind: .global, name: name, namespace: space, unbound: true }
}

fn (vm &VM) imported_syntax_binding(space &Namespace, name string, binding SyntaxBinding) SyntaxBinding {
	// Imported aliases retain the original transformer location. Re-exporting
	// or renaming it never turns a definition-site reference into a use-site one.
	if binding.kind == .transformer && binding.top_level
		&& (voidptr(binding.namespace) != voidptr(space) || binding.name != name) {
		return vm.namespace_binding(binding.namespace, binding.name)
	}
	return binding
}

struct NamespaceImport {
	// Canonical external binding key, including the empty/leading-NUL encoding.
	// Prefix transforms concatenate decoded public spellings and encode once.
	name    string
	binding SyntaxBinding
}

// import_bindings maps source names to destination names. Variable aliases share
// their absolute slots; syntax aliases preserve binding identity and hygiene.
// Imported names cannot be assigned or redefined. Validate the complete batch
// before changing the destination, including collisions caused by case folding.
pub fn (mut vm VM) import_bindings(into Value, from Value, names map[string]string, options reader.ReadOptions) ! {
	vm.ready()!
	target := vm.environment_space(into)!
	source := vm.environment_space(from)!
	if !isnil(target) && !target.writable { return failure('environment does not permit imports') }
	mut plan := []NamespaceImport{cap: names.len}
	mut destinations := map[string]int{}
	for external, local in names {
		key := vm.host_binding_name(external, options)!
		name := vm.host_binding_name(local, options)!
		binding := vm.namespace_binding(source, key)
		if binding.kind == .global && binding.global_slot < 0 && !report_slot(binding.namespace, binding.global_slot) {
			return failure('cannot import unbound identifier ${binding_diagnostic_name(key)}')
		}
		if previous := destinations[name] {
			if !same_syntax_binding(plan[previous].binding, binding) {
				return failure('conflicting imports for ${name}')
			}
			continue
		}
		if vm.namespace_has_binding(target, name) && !same_syntax_binding(vm.namespace_binding(target, name), binding) {
			return failure('import conflicts with existing binding ${name}')
		}
		destinations[name] = plan.len
		plan << NamespaceImport{name, binding}
	}
	for item in plan { vm.install_import(target, item) }
}

fn (mut vm VM) install_import(space &Namespace, input NamespaceImport) {
	if isnil(space) { vm.prepare_deferred_root_import(input.name, input.binding) }
	item := NamespaceImport{ ...input, binding: vm.materialize_report_import(input.binding) }
	// Imports can change syntax identity or write policy without moving a slot.
	vm.binding_epoch++
	if isnil(space) {
		// Values distinguish aliases introduced by imports from initial names.
		// Presence protects writes; provenance keeps report snapshots pristine.
		if item.name !in vm.imported {
			vm.imported[item.name] = !vm.namespace_has_binding(space, item.name)
		}
		if item.binding.kind == .global {
			if item.name !in *vm.bindings || (*vm.bindings)[item.name] != item.binding.global_slot {
				vm.binding_epoch++
			}
			if !isnil(vm.syntax) { vm.syntax.entries.delete(item.name) }
			(*vm.bindings)[item.name] = item.binding.global_slot
			if special_name(item.name) && item.name !in vm.keyword_variables {
				vm.keyword_variables << item.name
			}
		} else {
			if isnil(vm.syntax) { vm.syntax = &SyntaxBindings{} }
			vm.syntax.entries[item.name] = item.binding
		}
	} else {
		mut target := unsafe { &Namespace(space) }
		if item.binding.kind == .global {
			if item.name !in target.bindings { vm.binding_epoch++ }
			target.bindings[item.name] = item.binding.global_slot
			if special_name(item.name) && item.name !in target.keyword_variables {
				target.keyword_variables << item.name
			}
		} else {
			if isnil(target.syntax) { target.syntax = &SyntaxBindings{} }
			target.syntax.entries[item.name] = item.binding
		}
		target.imported[item.name] = true
	}
	vm.note_syntax_import(space, item.name, item.binding)
}

// Import is an explicit namespace effect. Give only the imported report name
// an absolute shared location; a pure report query never grows VM storage.
fn (mut vm VM) materialize_report_import(binding SyntaxBinding) SyntaxBinding {
	if binding.kind != .global || !report_slot(binding.namespace, binding.global_slot) {
		return binding
	}
	index := -binding.global_slot - 2
	mut owner := vm.owner
	if current := owner.report_slots[index] {
		return SyntaxBinding{ ...binding, global_slot: current }
	}
	// Preserve a deferred builtin's placeholder. Its canonical and imported
	// locations are populated together on first use, without a proxy Value.
	value := if vm.globals[index].tag == .uninitialized {
		vm.globals[index]
	} else { vm.pristine_standard(index) }
	slot := vm.globals.len
	vm.globals << value
	owner.report_slots[index] = slot
	// The immutable report location already has this identity through
	// owner.report_slots. Only the actual import target needs a syntax-location
	// record; materialization never declares a new name in the report space.
	return SyntaxBinding{ ...binding, global_slot: slot }
}
