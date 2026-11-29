module scheme

// Runtime comparison needs declaration locations, never their values. These
// cells are installed only by actual definitions/imports, under the same owner
// contract as the VM's existing binding maps. Capturing or comparing syntax
// never mutates this table or publishes compiler/VM borrows.
@[heap]
struct SyntaxGlobalLocation {
mut:
	kind       SyntaxBindingKind
	name       string
	namespace  u64
	slot       int = -1
	generation u64
	origin     &SyntaxGlobalLocation = unsafe { nil }
}

struct SyntaxGlobalLocationRef {
	value &SyntaxGlobalLocation
}

fn (location &SyntaxGlobalLocation) canonical() &SyntaxGlobalLocation {
	mut cursor := SyntaxGlobalLocationRef{location}
	for !isnil(cursor.value.origin) { cursor = SyntaxGlobalLocationRef{cursor.value.origin} }
	return cursor.value
}

fn syntax_global_location(owner &Owner, space &Namespace, name string) ?&SyntaxGlobalLocation {
	if isnil(owner) { return none }
	if isnil(space) {
		return owner.syntax_locations[name] or { return none }
	}
	return space.syntax_locations[name] or { return none }
}

struct PreparedSyntaxLocation {
	location &SyntaxGlobalLocation = unsafe { nil }
	name     string
	created  bool
}

// Allocate the name and table entry before changing a visible binding. No
// Scheme code runs between preparing the location and committing or undoing it.
fn (mut vm VM) prepare_syntax_location(space &Namespace, key string, name string) PreparedSyntaxLocation {
	if existing := syntax_global_location(vm.owner, space, key) {
		return PreparedSyntaxLocation{
			location: existing
			name:     if existing.name == name { existing.name } else { name.clone() }
		}
	}
	created := &SyntaxGlobalLocation{ name: name.clone() }
	if isnil(space) {
		mut owner := vm.owner
		owner.syntax_locations[key] = created
	} else {
		mut target := unsafe { &Namespace(space) }
		target.syntax_locations[key] = created
	}
	return PreparedSyntaxLocation{ location: created, name: created.name, created: true }
}

fn (mut vm VM) commit_syntax_location(space &Namespace, prepared PreparedSyntaxLocation, kind SyntaxBindingKind, slot int) {
	mut owner := vm.owner
	if !isnil(space) && space.syntax_identity == 0 {
		mut target := unsafe { &Namespace(space) }
		target.syntax_identity = vm.next_context()
	}
	if owner.syntax_generation < ~u64(0) { owner.syntax_generation++ }
	mut location := prepared.location
	location.kind = kind
	location.name = prepared.name
	if prepared.created && !isnil(space) { location.namespace = space.syntax_identity }
	location.slot = slot
	location.origin = unsafe { nil }
	location.generation = owner.syntax_generation
}

fn (mut vm VM) note_syntax_location(space &Namespace, name string, binding SyntaxBinding) {
	if binding.kind == .global && !vm.owner.syntax_tracking { return }
	prepared := vm.prepare_syntax_location(space, name, binding.name)
	mut owner := vm.owner
	owner.syntax_tracking = true
	vm.commit_syntax_location(space, prepared, binding.kind, binding.global_slot)
}

fn (mut vm VM) note_syntax_import(space &Namespace, name string, binding SyntaxBinding) {
	// Variable imports already share fixed slots; syntax imports follow their
	// provider's location, including a later replacement by a variable.
	if binding.kind != .transformer {
		vm.note_syntax_location(space, name, binding)
		return
	}
	mut owner := vm.owner
	owner.syntax_tracking = true
	origin := syntax_global_location(owner, binding.namespace, binding.name) or {
		vm.note_syntax_location(binding.namespace, binding.name, binding)
		syntax_global_location(owner, binding.namespace, binding.name) or { panic('missing syntax location') }
	}
	canonical := origin.canonical()
	if current := syntax_global_location(owner, space, name) {
		if voidptr(current) == voidptr(canonical) { return }
	}
	vm.note_syntax_location(space, name, binding)
	mut target := syntax_global_location(owner, space, name) or { panic('missing imported syntax location') }
	target.origin = canonical
}

struct RuntimeSyntaxBinding {
	binding         SyntaxBinding
	namespace       u64
	namespace_token bool = true
}

fn runtime_syntax_namespace(space &Namespace) (u64, bool) {
	if isnil(space) { return 0, true }
	if space.syntax_identity != 0 { return space.syntax_identity, true }
	// Offline/manual compiler fixtures have no VM coordinate. They retain their
	// Namespace object, so pointer identity is safe and kept in a separate domain.
	return u64(space), false
}

fn syntax_location_binding(location &SyntaxGlobalLocation) RuntimeSyntaxBinding {
	canonical := location.canonical()
	return RuntimeSyntaxBinding{
		binding:   SyntaxBinding{
			kind:        canonical.kind
			name:        canonical.name
			global_slot: canonical.slot
			top_level:   canonical.kind == .transformer
		}
		namespace: canonical.namespace
	}
}

fn runtime_syntax_lookup(owner &Owner, space &Namespace, name string) ?RuntimeSyntaxBinding {
	if isnil(owner) { return none }
	if location := syntax_global_location(owner, space, name) {
		return syntax_location_binding(location)
	}
	if isnil(space) {
		if slot := owner.syntax_globals[name] {
			return RuntimeSyntaxBinding{ binding: SyntaxBinding{ kind: .global, name: name, global_slot: slot } }
		}
	} else {
		if slot := space.bindings[name] {
			identity, token := runtime_syntax_namespace(space)
			return RuntimeSyntaxBinding{ binding: SyntaxBinding{ kind: .global, name: name, namespace: space, global_slot: slot }, namespace: identity, namespace_token: token }
		}
	}
	return none
}

fn runtime_syntax_binding(owner &Owner, binding SyntaxBinding) RuntimeSyntaxBinding {
	frozen := runtime_syntax_frozen(binding)
	if binding.introduced != '' {
		if private := runtime_syntax_lookup(owner, binding.introduced_namespace, binding.introduced) {
			if private_syntax_location_allowed(owner, binding, private) { return private }
		}
	}
	if binding.introduced_key != '' && binding.introduced_key != binding.introduced {
		if private := runtime_syntax_lookup(owner, binding.introduced_namespace, binding.introduced_key) {
			if private_syntax_named_location_allowed(owner, binding, binding.introduced_key, private) {
				return private
			}
		}
	}
	if binding.kind == .lexical || (binding.kind == .transformer && !binding.top_level) {
		return frozen
	}
	// Existing locations remain frozen across imports and unrelated later binds.
	if binding.kind != .global || (!binding.unbound && binding.global_slot >= 0) { return frozen }
	return runtime_syntax_lookup(owner, binding.namespace, binding.name) or { frozen }
}

fn runtime_syntax_frozen(binding SyntaxBinding) RuntimeSyntaxBinding {
	identity, token := runtime_syntax_namespace(binding.namespace)
	return RuntimeSyntaxBinding{ binding: binding, namespace: identity, namespace_token: token }
}

fn private_syntax_location_allowed(owner &Owner, binding SyntaxBinding, candidate RuntimeSyntaxBinding) bool {
	return private_syntax_named_location_allowed(owner, binding, binding.introduced, candidate)
}

fn syntax_declaration_is_new(owner &Owner, space &Namespace, name string, slot int, minimum_globals int, minimum_generation u64) bool {
	if minimum_generation == 0 && minimum_globals < 0 { return true }
	if minimum_generation > 0 {
		if location := syntax_global_location(owner, space, name) {
			// Inspect the local alias's birth, before following its older provider.
			if location.generation >= minimum_generation { return true }
		}
	}
	return minimum_globals >= 0 && slot >= minimum_globals
}

fn private_syntax_named_location_allowed(owner &Owner, binding SyntaxBinding, name string, candidate RuntimeSyntaxBinding) bool {
	if syntax_declaration_is_new(owner, binding.introduced_namespace, name, candidate.binding.global_slot, binding.introduced_globals, binding.introduced_generation) {
		return true
	}
	if binding.kind == .transformer && candidate.binding.kind == .transformer && binding.top_level && candidate.binding.top_level {
		frozen := runtime_syntax_frozen(binding)
		return binding.name == candidate.binding.name && frozen.namespace == candidate.namespace && frozen.namespace_token == candidate.namespace_token
	}
	return same_syntax_binding(binding, candidate.binding)
}

fn (code &Code) syntax_global_generation_floor() !u64 {
	if isnil(code.compiler_vm) { return 0 }
	mut owner := unsafe { (&VM(code.compiler_vm)).owner }
	generation := owner.syntax_generation
	if generation == ~u64(0) { return failure('syntax declaration generation limit exceeded') }
	// Arm future definition recording with a scalar flag only. Capturing under a
	// temporary host arena must never install a pointer allocated in that arena.
	owner.syntax_tracking = true
	return generation + 1
}

fn (mut b Builder) freeze_resolved_syntax_binding(name string) !SyntaxBinding {
	binding := b.resolve_binding(name)
	if isnil(b.code.generated) { return freeze_syntax_binding(binding) }
	alias := b.code.generated.aliases[name] or { return freeze_syntax_binding(binding) }
	if alias.use_site || !isnil(alias.capture_scope) { return freeze_syntax_binding(binding) }
	key := if alias.capture_key != '' { alias.capture_key } else { name }
	if local := scope_capture_binding(b.scope, key, alias.capture_scope, alias.capture_slots) {
		if same_syntax_binding(local, binding) { return freeze_syntax_binding(binding) }
	}
	if binding.name in [name, key] && ((binding.kind == .global && !binding.unbound) || (binding.kind == .transformer && binding.top_level)) {
		return freeze_syntax_binding(binding)
	}
	if binding.introduced != '' && binding.introduced != name {
		return freeze_syntax_binding(binding)
	}
	frozen := freeze_syntax_binding(binding)!
	return SyntaxBinding{
		...frozen
		introduced:            name
		introduced_key:        if key != name { key } else { '' }
		introduced_namespace:  b.code.namespace
		introduced_globals:    alias.capture_globals
		introduced_generation: alias.capture_generation
	}
}

fn runtime_syntax_binding_equal(left SyntaxBinding, right SyntaxBinding, left_owner &Owner, right_owner &Owner) bool {
	a := runtime_syntax_binding(left_owner, left)
	b := runtime_syntax_binding(right_owner, right)
	if ((a.binding.kind == .global && b.binding.kind == .global && (!a.binding.unbound || !b.binding.unbound))
		|| (a.binding.kind == .transformer && b.binding.kind == .transformer))
		&& voidptr(left_owner) != voidptr(right_owner) {
		return false
	}
	if a.binding.kind == .transformer && b.binding.kind == .transformer && a.binding.top_level && b.binding.top_level {
		return a.binding.name == b.binding.name && a.namespace == b.namespace && a.namespace_token == b.namespace_token
	}
	return same_syntax_binding(a.binding, b.binding)
}
