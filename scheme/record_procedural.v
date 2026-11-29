module scheme

@[heap]
struct RecordDetails {
	parent      &RecordType = unsafe { nil }
	uid         Value
	sealed      bool
	opaque      bool
	offset      int
	total       int
	field_names Value
}

@[heap]
struct RecordConstructorDescriptor {
	owner    &Owner
	rtd      &RecordType
	parent   &RecordConstructorDescriptor = unsafe { nil }
	protocol Value
	custom   bool
}

struct GlobalRecordName {
	rtd_slot int
	cd_slot  int = -1
}

@[heap]
struct RecordRuntime {
mut:
	uids          map[string]&RecordType
	anonymous     map[string]Value
	defaults      map[voidptr]Value
	names         map[int]GlobalRecordName
	parent_driver Value
}

@[heap]
struct RecordUID {
mut:
	value Value
}

fn (mut vm VM) record_runtime() &RecordRuntime {
	mut state := vm.system_state()
	if isnil(state.records) { state.records = &vm.record_storage }
	return state.records
}

@[inline]
fn record_parent(rtd &RecordType) &RecordType {
	return if isnil(rtd.details) { unsafe { nil } } else { rtd.details.parent }
}

@[inline]
fn record_total_fields(rtd &RecordType) int {
	return if isnil(rtd.details) { rtd.spec.fields.len } else { rtd.details.total }
}

@[inline]
fn record_own_offset(rtd &RecordType) int {
	return if isnil(rtd.details) { 0 } else { rtd.details.offset }
}

@[inline]
fn record_is_a(actual &RecordType, expected &RecordType) bool {
	if voidptr(actual) == voidptr(expected) { return true }
	mut current := RecordTypeCursor{record_parent(actual)}
	for !isnil(current.value) {
		if voidptr(current.value) == voidptr(expected) { return true }
		current = RecordTypeCursor{record_parent(current.value)}
	}
	return false
}

fn record_checked_type(value Value) !&RecordType {
	if value.tag != .record_type { return failure('expected a record-type descriptor') }
	return value.record_type_pointer()
}

fn (mut vm VM) record_checked_cd(value Value) !&RecordConstructorDescriptor {
	if value.tag != .record_constructor_descriptor {
		return failure('expected a record-constructor descriptor')
	}
	cd := unsafe { &RecordConstructorDescriptor(value.pointer()) }
	if voidptr(cd.owner) != voidptr(vm.owner) {
		return failure('record constructor descriptor belongs to another VM')
	}
	return cd
}

fn record_field_spec(value Value) !(string, bool, Value) {
	if value.tag != .pair { return failure('record field spec must be a two-element list') }
	pair := value.pair_pointer()
	if pair.car.tag != .symbol || pair.cdr.tag != .pair {
		return failure('invalid record field spec')
	}
	tail := pair.cdr.pair_pointer()
	if tail.car.tag != .symbol || tail.cdr.tag != .nil || pair.car.text() !in [
		'mutable',
		'immutable',
	] {
		return failure('record field spec needs mutable/immutable and a symbol')
	}
	return tail.car.text(), pair.car.text() == 'mutable', tail.car
}

fn record_make_type(mut vm VM, args []Value) !Value {
	check_arity('make-record-type-descriptor', args.len, 6, 6)!
	if args[0].tag != .symbol { return failure('record type name must be a symbol') }
	parent := if args[1].record_false() {
		unsafe { &RecordType(nil) }
	} else {
		record_checked_type(args[1])!
	}
	if args[2].tag != .symbol && !args[2].record_false() {
		return failure('record UID must be a symbol or #f')
	}
	if args[3].tag != .boolean || args[4].tag != .boolean {
		return failure('record sealed/opaque flags must be booleans')
	}
	if !isnil(parent) && !isnil(parent.details) && parent.details.sealed {
		return failure('cannot extend a sealed record type')
	}
	if args[5].tag != .vector { return failure('record fields must be a vector') }
	fields := args[5].vector_pointer().items
	offset := if isnil(parent) { 0 } else { record_total_fields(parent) }
	if fields.len > (max_int - record_field_offset()) / int(sizeof(Value)) - offset {
		return failure('record allocation exceeds supported range')
	}
	opaque := args[4].is_true() || (!isnil(parent) && !isnil(parent.details) && parent.details.opaque)
	mut previous := unsafe { &RecordType(nil) }
	if args[2].tag == .symbol {
		state := vm.record_runtime()
		previous = state.uids[args[2].text()] or { unsafe { nil } }
	}
	mut compatible := true
	if !isnil(previous) {
		compatible = voidptr(record_parent(previous)) == voidptr(parent) && previous.spec.fields.len == fields.len
			&& previous.details.sealed == args[3].is_true() && previous.details.opaque == opaque
	}
	for index, field in fields {
		name, mutable, _ := record_field_spec(field)!
		if !isnil(previous) && (index >= previous.spec.fields.len || previous.spec.fields[index].name != name || previous.spec.fields[index].mutable != mutable) {
			compatible = false
		}
	}
	if !isnil(previous) {
		if !compatible {
			return failure('incompatible nongenerative record type with the same UID')
		}
		return payload_value(.record_type, previous)
	}
	mut metadata := []RecordField{len: fields.len}
	mut names := []Value{len: fields.len}
	for index, field in fields {
		name, mutable, field_symbol := record_field_spec(field)!
		metadata[index] = RecordField{name, mutable}
		names[index] = field_symbol
	}
	rtd := &RecordType{
		spec:    &RecordSpec{ name: args[0].text(), fields: metadata }
		details: &RecordDetails{ parent: parent, uid: args[2], sealed: args[3].is_true(), opaque: opaque, offset: offset, total: offset + fields.len, field_names: literal_value(payload_value(.vector, &Vector{ items: names })) }
	}
	if args[2].tag == .symbol {
		mut state := vm.record_runtime()
		state.uids[args[2].text()] = rtd
	}
	return payload_value(.record_type, rtd)
}

fn record_make_cd(mut vm VM, args []Value) !Value {
	check_arity('make-record-constructor-descriptor', args.len, 3, 3)!
	rtd := record_checked_type(args[0])!
	parent := if args[1].record_false() {
		unsafe { &RecordConstructorDescriptor(nil) }
	} else {
		vm.record_checked_cd(args[1])!
	}
	if !isnil(parent) && voidptr(parent.rtd) != voidptr(record_parent(rtd)) {
		return failure('constructor descriptor does not describe the immediate parent')
	}
	if !args[2].record_false() {
		if !args[2].is_callable() { return failure('record protocol must be a procedure or #f') }
		vm.check_callable_owner(args[2])!
	} else if !isnil(parent) && parent.custom {
		return failure('default record protocol cannot extend a custom parent protocol')
	}
	return payload_value(.record_constructor_descriptor, &RecordConstructorDescriptor{ owner: vm.owner, rtd: rtd, parent: parent, protocol: args[2], custom: !args[2].record_false() })
}

fn (mut vm VM) record_default_constructor_descriptor(rtd &RecordType) Value {
	mut state := vm.record_runtime()
	if existing := state.defaults[voidptr(rtd)] { return existing }
	value := payload_value(.record_constructor_descriptor, &RecordConstructorDescriptor{ owner: vm.owner, rtd: rtd, protocol: boolean(false) })
	if v_arena_current() == vm.allocation_owner { state.defaults[voidptr(rtd)] = value }
	return value
}

fn record_descriptor_predicate(mut _vm VM, args []Value) !Value {
	check_arity('record-type-descriptor?', args.len, 1, 1)!
	return boolean(args[0].tag == .record_type)
}

fn record_make_predicate(mut vm VM, args []Value) !Value {
	check_arity('record-predicate', args.len, 1, 1)!
	rtd := record_checked_type(args[0])!
	return record_procedure(vm.owner, .record_predicate, rtd.spec.name, &Environment{ slots: [args[0]] })
}

fn record_make_field_procedure(mut vm VM, args []Value, mutable bool) !Value {
	name := if mutable { 'record-mutator' } else { 'record-accessor' }
	check_arity(name, args.len, 2, 2)!
	rtd := record_checked_type(args[0])!
	if !is_exact_integer(args[1]) || args[1].tag != .integer || args[1].whole() < 0 || args[1].whole() >= rtd.spec.fields.len {
		return failure('record field index is out of range')
	}
	index := int(args[1].whole())
	if mutable && !rtd.spec.fields[index].mutable {
		return failure('cannot create a mutator for an immutable record field')
	}
	return record_procedure(vm.owner, if mutable { .record_mutator } else { .record_accessor }, name, &Environment{
		slots: [
			args[0],
			integer(record_own_offset(rtd) + index),
		]
	})
}

fn record_make_accessor(mut vm VM, args []Value) !Value {
	return record_make_field_procedure(mut vm, args, false)
}

fn record_make_mutator(mut vm VM, args []Value) !Value {
	return record_make_field_procedure(mut vm, args, true)
}

fn record_predicate(mut _vm VM, args []Value) !Value {
	check_arity('record?', args.len, 1, 1)!
	return boolean(args[0].tag == .record && (isnil(args[0].record_pointer().record_type.details) || !args[0].record_pointer().record_type.details.opaque))
}

fn record_inspect_rtd(mut _vm VM, args []Value) !Value {
	check_arity('record-rtd', args.len, 1, 1)!
	if args[0].tag != .record { return failure('record-rtd needs a non-opaque record') }
	rtd := args[0].record_pointer().record_type
	if !isnil(rtd.details) && rtd.details.opaque {
		return failure('cannot inspect an opaque record')
	}
	return payload_value(.record_type, rtd)
}

fn record_inspection(args []Value, operation int) !Value {
	check_arity('record type inspection', args.len, if operation == 7 { 2 } else { 1 }, if operation == 7 {
		2
	} else {
		1
	})!
	rtd := record_checked_type(args[0])!
	match operation {
		0 { return text_value(.symbol, rtd.spec.name) }
		1 {
			return if isnil(record_parent(rtd)) {
				boolean(false)
			} else {
				payload_value(.record_type, record_parent(rtd))
			}
		}
		2 { return if isnil(rtd.details) { boolean(false) } else { rtd.details.uid } }
		3 { return boolean(isnil(rtd.details) || rtd.details.uid.record_false()) }
		4 { return boolean(!isnil(rtd.details) && rtd.details.sealed) }
		5 { return boolean(!isnil(rtd.details) && rtd.details.opaque) }
		6 {
			if !isnil(rtd.details) { return rtd.details.field_names }
			mut fields := []Value{len: rtd.spec.fields.len}
			for index, field in rtd.spec.fields { fields[index] = text_value(.symbol, field.name) }
			return literal_value(payload_value(.vector, &Vector{ items: fields }))
		}
		else {
			if args[1].tag != .integer || args[1].whole() < 0 || args[1].whole() >= rtd.spec.fields.len {
				return failure('record field index is out of range')
			}
			return boolean(rtd.spec.fields[int(args[1].whole())].mutable)
		}
	}
}

fn record_inspect_name(mut _vm VM, args []Value) !Value { return record_inspection(args, 0) }

fn record_inspect_parent(mut _vm VM, args []Value) !Value { return record_inspection(args, 1) }

fn record_inspect_uid(mut _vm VM, args []Value) !Value { return record_inspection(args, 2) }

fn record_inspect_generative(mut _vm VM, args []Value) !Value { return record_inspection(args, 3) }

fn record_inspect_sealed(mut _vm VM, args []Value) !Value { return record_inspection(args, 4) }

fn record_inspect_opaque(mut _vm VM, args []Value) !Value { return record_inspection(args, 5) }

fn record_inspect_names(mut _vm VM, args []Value) !Value { return record_inspection(args, 6) }

fn record_inspect_mutable(mut _vm VM, args []Value) !Value { return record_inspection(args, 7) }

const record_native_descriptors = [
	NativeDescriptor{'make-record-type-descriptor', record_make_type},
	NativeDescriptor{'record-type-descriptor?', record_descriptor_predicate},
	NativeDescriptor{'make-record-constructor-descriptor', record_make_cd},
	NativeDescriptor{'record-predicate', record_make_predicate},
	NativeDescriptor{'record-accessor', record_make_accessor},
	NativeDescriptor{'record-mutator', record_make_mutator},
	NativeDescriptor{'record?', record_predicate},
	NativeDescriptor{'record-rtd', record_inspect_rtd},
	NativeDescriptor{'record-type-name', record_inspect_name},
	NativeDescriptor{'record-type-parent', record_inspect_parent},
	NativeDescriptor{'record-type-uid', record_inspect_uid},
	NativeDescriptor{'record-type-generative?', record_inspect_generative},
	NativeDescriptor{'record-type-sealed?', record_inspect_sealed},
	NativeDescriptor{'record-type-opaque?', record_inspect_opaque},
	NativeDescriptor{'record-type-field-names', record_inspect_names},
	NativeDescriptor{'record-field-mutable?', record_inspect_mutable},
]!

fn (value Value) record_false() bool { return !value.is_true() }

struct RecordTypeCursor {
	value &RecordType
}
