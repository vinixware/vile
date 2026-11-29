module scheme

import arena

fn test_public_weak_list_read_allocates_only_its_output_array() {
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	mut vm := new()
	class := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	input := []Value{len: 128, init: class}
	references := goops_public_references(input)
	before_control := storage.used()
	mut control := []Value{}
	for value in input { control << value }
	control_growth := storage.used() - before_control
	before_read := storage.used()
	actual := goops_public_reference_values(references)
	read_growth := storage.used() - before_read
	if actual.len != input.len || control.len != input.len {
		panic('public weak list lost live entries')
	}
	for i, value in actual {
		if !eqv(value, input[i]) || !eqv(value, control[i]) {
			panic('public weak list changed an entry')
		}
	}
	// The two allocations can begin on different alignment boundaries.
	// Allow one output element of padding, but no per-entry metadata.
	if read_growth > control_growth + int(sizeof(Value)) {
		panic('weak-list read allocated ${read_growth} bytes; output storage needs ${control_growth}')
	}
}

fn test_public_weak_snapshot_allocates_only_the_independent_header_and_entries() {
	mut owner := arena.new()
	owner.push()
	defer {
		owner.pop()
		owner.free()
	}
	mut vm := new()
	class := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	input := []Value{len: 128, init: class}
	source := goops_public_references(input)
	before_control := owner.used()
	mut control := &GoopsPublicReferences{}
	goops_public_reserve(mut control, input.len)
	control_growth := owner.used() - before_control
	before_copy := owner.used()
	copied := goops_copy_public_references(source)
	copy_growth := owner.used() - before_copy
	if copied.len != input.len || voidptr(copied.values) == voidptr(source.values) || voidptr(copied.values) == voidptr(control.values) {
		panic('snapshot must have independent storage for all entries')
	}
	if copy_growth > control_growth + int(sizeof(Value)) {
		panic('weak snapshot allocated ${copy_growth} bytes; header and entries need ${control_growth}')
	}
	goops_public_remove(source, class)
	values := goops_public_reference_values(copied)
	if source.len != 0 || values.len != input.len {
		panic('mutating the source changed its snapshot')
	}
	for value in values {
		if !eqv(value, class) { panic('snapshot lost its target') }
	}
}

fn test_public_weak_snapshot_filters_expired_entries_and_keeps_order_and_duplicates() {
	mut owner := arena.new()
	owner.push()
	defer {
		owner.pop()
		owner.free()
	}
	mut vm := new()
	a := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	b := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	make_class := vm.lookup('make-class') or { panic(err) }
	mut child := arena.new()
	child.push()
	temporary := vm.call(make_class, [nil_value(), nil_value()]) or { panic(err) }
	child.pop()
	source := goops_public_references([temporary, b, temporary, a, b, temporary])
	expired := goops_public_references([temporary, temporary])
	child.free()
	if !isnil(goops_copy_public_references(unsafe { nil })) { panic('nil snapshot changed') }
	empty := goops_copy_public_references(expired)
	if isnil(empty) || empty.len != 0 || !isnil(empty.values) {
		panic('expired entries reserved snapshot storage')
	}
	copied := goops_copy_public_references(source)
	if copied.len != 3 || source.len != 3 { panic('expired entries survived compaction') }
	goops_public_remove(copied, a)
	actual := goops_public_reference_values(source)
	other := goops_public_reference_values(copied)
	if actual.len != 3 || !eqv(actual[0], b) || !eqv(actual[1], a) || !eqv(actual[2], b)
		|| other.len != 2 || !eqv(other[0], b) || !eqv(other[1], b) {
		panic('snapshot mutation changed ordering, duplicates, or source entries')
	}
}
