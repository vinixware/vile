module scheme

import arena

// These entries share the registry's collector weak handles and arena lifetime
// filtering. Leak-finding and non-Boehm modes retain ordinary tracing semantics.
// Each field captures its owner allocator. A child publication can grow an
// older class's metadata without borrowing storage from the child arena.
@[heap]
struct GoopsPublicReferences {
	allocator arena.Allocator = arena.current_allocator()
mut:
	values   &GoopsWeakValue = unsafe { nil }
	len      int
	capacity int
}

fn (mut references GoopsPublicReferences) truncate(count int) {
	for i in count .. references.len {
		unsafe { references.values[i] = GoopsWeakValue{} }
	}
	references.len = count
}

fn goops_public_reference_values(references &GoopsPublicReferences) []Value {
	mut values := []Value{}
	if isnil(references) { return values }
	mut target := unsafe { references }
	mut count := 0
	for i in 0 .. target.len {
		reference := unsafe { &target.values[i] }
		if value := reference.get() {
			values << value
			unsafe { target.values[count] = *reference }
			count++
		}
	}
	target.truncate(count)
	return values
}

fn goops_public_reserve(mut references GoopsPublicReferences, capacity int) {
	if capacity <= references.capacity { return }
	limit := max_int / int(sizeof(GoopsWeakValue))
	if capacity > limit { panic('too many public class references') }
	mut next_capacity := if references.capacity == 0 {
		4
	} else if references.capacity <= limit / 2 {
		references.capacity * 2
	} else {
		capacity
	}
	if next_capacity < capacity { next_capacity = capacity }
	values := unsafe { &GoopsWeakValue(references.allocator.calloc(next_capacity * int(sizeof(GoopsWeakValue)))) }
	for i in 0 .. references.len {
		unsafe { values[i] = references.values[i] }
	}
	references.values = values
	references.capacity = next_capacity
}

fn goops_public_references(values []Value) &GoopsPublicReferences {
	mut references := &GoopsPublicReferences{}
	goops_public_reserve(mut references, values.len)
	for i, value in values {
		unsafe { references.values[i] = goops_weak(value) }
	}
	references.len = values.len
	return references
}

fn goops_copy_public_references(references &GoopsPublicReferences) &GoopsPublicReferences {
	if isnil(references) { return unsafe { nil } }
	mut source := unsafe { references }
	mut count := 0
	for i in 0 .. source.len {
		entry := unsafe { &source.values[i] }
		if _ := entry.get() {
			if count != i { unsafe { source.values[count] = *entry } }
			count++
		}
	}
	source.truncate(count)
	mut copied := &GoopsPublicReferences{}
	if count > 0 {
		goops_public_reserve(mut copied, count)
		// The lists own separate storage. A weak handle can be copied without
		// registering its target again or keeping that target alive.
		unsafe { vmemcpy(copied.values, source.values, count * int(sizeof(GoopsWeakValue))) }
		copied.len = count
	}
	return copied
}

fn goops_public_add(references &GoopsPublicReferences, value Value) {
	if isnil(references) { return }
	mut target := unsafe { references }
	mut count := 0
	mut found := false
	for i in 0 .. target.len {
		reference := unsafe { &target.values[i] }
		if current := reference.get() {
			if eqv(current, value) { found = true }
			unsafe { target.values[count] = *reference }
			count++
		}
	}
	target.truncate(count)
	if found { return }
	goops_public_reserve(mut target, count + 1)
	for i := count; i > 0; i-- {
		unsafe { target.values[i] = target.values[i - 1] }
	}
	unsafe { target.values[0] = goops_weak(value) }
	target.len++
}

fn goops_public_remove(references &GoopsPublicReferences, value Value) {
	if isnil(references) { return }
	mut target := unsafe { references }
	mut count := 0
	for i in 0 .. target.len {
		reference := unsafe { &target.values[i] }
		if current := reference.get() {
			if !eqv(current, value) {
				unsafe { target.values[count] = *reference }
				count++
			}
		}
	}
	target.truncate(count)
}

fn goops_publish_method_fields(method &GoopsMethod) {
	value := goops_method_value(method)
	for class in method.specializers { goops_public_add(class.direct_methods, value) }
	if !isnil(method.rest_class) { goops_public_add(method.rest_class.direct_methods, value) }
}

fn goops_unpublish_method_fields(method &GoopsMethod) {
	value := goops_method_value(method)
	for class in method.specializers { goops_public_remove(class.direct_methods, value) }
	if !isnil(method.rest_class) { goops_public_remove(method.rest_class.direct_methods, value) }
}
