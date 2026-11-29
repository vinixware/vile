module scheme

import arena
import os

fn prelude_binding_snapshot(vm &VM) string {
	mut names := []string{len: vm.globals.len}
	for name, index in *vm.bindings { names[index] = name }
	mut seen := map[voidptr]int{}
	mut rows := []string{cap: names.len}
	for index, name in names {
		value := vm.globals[index]
		if value.tag != .procedure {
			rows << '${index}\t${name}\t${value.tag}\t-\t-\t-\t-\t-\t-\t-'
			continue
		}
		p := value.procedure_pointer()
		assert voidptr(p.owner) == voidptr(vm.owner)
		address := voidptr(p)
		alias := seen[address] or { index }
		seen[address] = alias
		params := if isnil(p.function) { -1 } else { p.function.params }
		rest := if isnil(p.function) { false } else { p.function.rest }
		slots := if isnil(p.function) { -1 } else { p.function.slot_count }
		rows << '${index}\t${name}\t${value.tag}\t${p.mode}\t${p.primitive}\t${p.name}\t${alias}\t${params}\t${rest}\t${slots}'
	}
	return rows.join('\n') + '\n'
}

fn test_complete_prelude_binding_order_modes_aliases_and_bridge_signatures() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/prelude_bindings.tsv') or { panic(err) }
	vm := new()
	vm.ensure_goops()
	assert vm.standard_count == vm.globals.len
	assert vm.bindings.len == vm.globals.len
	assert vm.binding_epoch == u64(vm.globals.len)
	assert prelude_binding_snapshot(vm) == fixture
}

fn check_primitive_descriptor(vm &VM, entry &PrimitiveDescriptor, region &arena.Arena) {
	index := (*vm.bindings)[entry.name] or { panic('missing primitive ${entry.name}') }
	p := vm.globals[index].procedure_pointer()
	expected_mode := if entry.primitive in [.member, .assoc] {
		ProcedureKind.search
	} else {
		ProcedureKind.primitive
	}
	assert p.mode == expected_mode
	assert p.primitive == entry.primitive
	assert p.name == entry.name && p.name.str == entry.name.str
	assert voidptr(p.owner) == voidptr(vm.owner)
	assert region.owns(p) && !region.owns(p.name.str)
}

const expected_port_io_bindings = [
	'write-u8'
	'put-u8'
	'write-bytevector'
	'put-bytevector'
	'close-output-port'
	'close-port'
	'port-position'
	'set-port-position!'
	'read-u8'
	'peek-u8'
	'get-u8'
	'lookahead-u8'
	'read-bytevector'
	'get-bytevector-n'
	'read-bytevector!'
	'get-bytevector-n!'
	'get-bytevector-some'
	'get-bytevector-all'
	'port-eof?'
	'close-input-port'
	'read-char'
	'peek-char'
	'get-char'
	'lookahead-char'
	'read-string'
	'get-string-n'
	'get-string-all'
	'read-line'
	'get-line'
	'get-string-n!'
	'write-char'
	'put-char'
	'write-string'
	'put-string'
	'display'
	'write'
	'write-shared'
	'write-simple'
	'put-datum'
	'newline'
	'read'
	'get-datum'
	'flush-output-port',
]!

fn check_native_descriptor(vm &VM, entry &NativeDescriptor, region &arena.Arena) {
	index := (*vm.bindings)[entry.name] or { panic('missing native ${entry.name}') }
	assert vm.globals[index].tag == .procedure, entry.name
	p := vm.globals[index].procedure_pointer()
	assert p.native == entry.callback
	operation_index := expected_port_io_bindings.index(entry.name)
	if operation_index < 0 {
		assert p.mode == match entry.name {
			'slot-bound?' { ProcedureKind.goops_slot_bound }
			'class-slot-ref' { ProcedureKind.goops_class_slot_ref }
			'class-slot-set!' { ProcedureKind.goops_class_slot_set }
			else { ProcedureKind.native }
		}
		assert isnil(p.function)
	} else {
		assert p.mode == .port_io
		assert !isnil(p.function)
		assert !region.owns(p.function)
		assert p.function.params == 1 && !p.function.rest && p.function.slot_count == 1
		assert p.function.instructions.len == 4
		assert p.function.instructions[0].op == .port_io_enter
		assert p.function.instructions[0].a == operation_index
		assert p.function.instructions[1].op == .port_io_step
		assert p.function.instructions[2].op == .port_io_collect
		assert p.function.instructions[3].op == .jump
		assert p.function.instructions[3].a == 1
	}
	assert p.name == entry.name && p.name.str == entry.name.str
	assert voidptr(p.owner) == voidptr(vm.owner)
	assert region.owns(p) && !region.owns(p.name.str)
}

fn check_all_prelude_descriptors(vm &VM, region &arena.Arena) {
	check_native_descriptor(vm, &NativeDescriptor{custom_combined_binary_name, custom_combined_binary}, region)
	check_native_descriptor(vm, &NativeDescriptor{custom_combined_text_name, custom_combined_text}, region)
	check_native_descriptor(vm, &NativeDescriptor{custom_text_input_name, custom_text_input}, region)
	check_native_descriptor(vm, &NativeDescriptor{custom_text_output_name, custom_text_output}, region)
	check_native_descriptor(vm, &NativeDescriptor{custom_binary_input_name, custom_binary_input}, region)
	check_native_descriptor(vm, &NativeDescriptor{custom_binary_output_name, custom_binary_output}, region)
	for index in 0 .. core_primitive_descriptors.len {
		check_primitive_descriptor(vm, &core_primitive_descriptors[index], region)
	}
	for index in 0 .. number_primitive_descriptors.len {
		check_primitive_descriptor(vm, &number_primitive_descriptors[index], region)
	}
	for index in 0 .. data_primitive_descriptors.len {
		check_primitive_descriptor(vm, &data_primitive_descriptors[index], region)
	}
	for index in 0 .. sequence_primitive_descriptors.len {
		check_primitive_descriptor(vm, &sequence_primitive_descriptors[index], region)
	}
	for index in 0 .. bytevector_primitive_descriptors.len {
		check_primitive_descriptor(vm, &bytevector_primitive_descriptors[index], region)
	}
	for index in 0 .. port_native_descriptors.len {
		check_native_descriptor(vm, &port_native_descriptors[index], region)
	}
	for index in 0 .. text_port_native_descriptors.len {
		check_native_descriptor(vm, &text_port_native_descriptors[index], region)
	}
	for index in 0 .. position_port_descriptors.len {
		check_native_descriptor(vm, &position_port_descriptors[index], region)
	}
	for index in 0 .. get_put_port_descriptors.len {
		check_native_descriptor(vm, &get_put_port_descriptors[index], region)
	}
	for index in 0 .. binary_port_native_descriptors.len {
		check_native_descriptor(vm, &binary_port_native_descriptors[index], region)
	}
	for index in 0 .. eval_native_descriptors.len {
		check_native_descriptor(vm, &eval_native_descriptors[index], region)
	}
	for index in 0 .. list_utility_native_descriptors.len {
		check_native_descriptor(vm, &list_utility_native_descriptors[index], region)
	}
	for index in 0 .. system_native_descriptors.len {
		check_native_descriptor(vm, &system_native_descriptors[index], region)
	}
	for index in 0 .. enumeration_native_descriptors.len {
		check_native_descriptor(vm, &enumeration_native_descriptors[index], region)
	}
	for index in 0 .. hashtable_native_descriptors.len {
		check_native_descriptor(vm, &hashtable_native_descriptors[index], region)
	}
	for index in 0 .. bytevector_typed_native_descriptors.len {
		check_native_descriptor(vm, &bytevector_typed_native_descriptors[index], region)
	}
	for index in 0 .. procedural_syntax_native_descriptors.len {
		check_native_descriptor(vm, &procedural_syntax_native_descriptors[index], region)
	}
	for index in 0 .. transcoder_native_descriptors.len {
		check_native_descriptor(vm, &transcoder_native_descriptors[index], region)
	}
	for index in 0 .. memory_port_descriptors.len {
		check_native_descriptor(vm, &memory_port_descriptors[index], region)
	}
	for index in 0 .. selected_file_port_descriptors.len {
		check_native_descriptor(vm, &selected_file_port_descriptors[index], region)
	}
	for index in 0 .. standard_binary_port_descriptors.len {
		check_native_descriptor(vm, &standard_binary_port_descriptors[index], region)
	}
	for index in 0 .. keyword_native_descriptors.len {
		check_native_descriptor(vm, &keyword_native_descriptors[index], region)
	}
	for index in 0 .. setter_native_descriptors.len {
		check_native_descriptor(vm, &setter_native_descriptors[index], region)
	}
	for index in 0 .. goops_bootstrap_descriptors.len {
		entry := &goops_bootstrap_descriptors[index]
		p := vm.globals[(*vm.bindings)[entry.name]].procedure_pointer()
		match entry.name {
			'class-name', 'class-direct-supers', 'class-precedence-list', 'class-direct-slots',
			'class-slots', 'slot-definition-name', 'slot-definition-options',
			'slot-definition-allocation', 'slot-definition-getter', 'slot-definition-setter',
			'slot-definition-accessor', 'slot-definition-init-value', 'slot-definition-init-form',
			'slot-definition-init-thunk', 'slot-definition-init-keyword', 'method-specializers',
			'method-procedure', 'method-generic-function' {
				assert p.mode == .goops_accessor && p.name == entry.name
			}
			'make-class', 'class-slot-ref', 'class-slot-set!' {
				assert p.mode == .closure && !isnil(p.function)
			}
			'make' { assert p.mode == .goops_make && p.name == 'make-instance' }
			else { check_native_descriptor(vm, entry, region) }
		}
		assert voidptr(p.owner) == voidptr(vm.owner) && region.owns(p)
	}
	for class in vm.goops.classes {
		assert region.owns(class)
		assert voidptr(class.owner) == voidptr(vm.owner)
		expected := if class.name == '<procedure>' {
			vm.goops_protocol_class('<procedure-class>')
		} else if goops_cpl_rank(class, vm.goops.generic_setter_class) >= 0 {
			vm.goops_protocol_class('<applicable-struct-with-setter-class>')
		} else if goops_cpl_rank(class, vm.goops.applicable_struct) >= 0 {
			vm.goops_protocol_class('<applicable-struct-class>')
		} else {
			vm.goops.meta
		}
		assert voidptr(class.meta) == voidptr(expected)
	}
	for index in 0 .. unicode_native_descriptors.len {
		check_native_descriptor(vm, &unicode_native_descriptors[index], region)
	}
	for index in 0 .. fixnum_native_descriptors.len {
		check_native_descriptor(vm, &fixnum_native_descriptors[index], region)
	}
	for index in 0 .. flonum_native_descriptors.len {
		check_native_descriptor(vm, &flonum_native_descriptors[index], region)
	}
	for index in 0 .. bitwise_native_descriptors.len {
		check_native_descriptor(vm, &bitwise_native_descriptors[index], region)
	}
	for index in 0 .. record_native_descriptors.len {
		check_native_descriptor(vm, &record_native_descriptors[index], region)
	}
	for index in 0 .. hashtable_driver_names.len {
		name := &hashtable_driver_names[index]
		p := vm.globals[(*vm.bindings)[*name]].procedure_pointer()
		assert p.mode == .hashtable && voidptr(p.owner) == voidptr(vm.owner)
		assert p.name == *name && p.name.str == name.str
		assert region.owns(p) && !region.owns(p.name.str)
		assert p.function.instructions[0].op == .hashtable_init
		assert p.function.instructions[0].a == index
	}
}

fn descriptor_name_checksum() int {
	mut total := 0
	for index in 0 .. core_primitive_descriptors.len {
		entry := &core_primitive_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. number_primitive_descriptors.len {
		entry := &number_primitive_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. data_primitive_descriptors.len {
		entry := &data_primitive_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. sequence_primitive_descriptors.len {
		entry := &sequence_primitive_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. bytevector_primitive_descriptors.len {
		entry := &bytevector_primitive_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. port_native_descriptors.len {
		entry := &port_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. text_port_native_descriptors.len {
		entry := &text_port_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. position_port_descriptors.len {
		total += position_port_descriptors[index].name.len
	}
	for index in 0 .. get_put_port_descriptors.len {
		total += get_put_port_descriptors[index].name.len
	}
	for index in 0 .. binary_port_native_descriptors.len {
		entry := &binary_port_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. eval_native_descriptors.len {
		entry := &eval_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. list_utility_native_descriptors.len {
		entry := &list_utility_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. system_native_descriptors.len {
		entry := &system_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. enumeration_native_descriptors.len {
		entry := &enumeration_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. hashtable_native_descriptors.len {
		entry := &hashtable_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. fixnum_native_descriptors.len {
		total += fixnum_native_descriptors[index].name.len
	}
	for index in 0 .. flonum_native_descriptors.len {
		total += flonum_native_descriptors[index].name.len
	}
	for index in 0 .. bitwise_native_descriptors.len {
		total += bitwise_native_descriptors[index].name.len
	}
	for index in 0 .. record_native_descriptors.len {
		total += record_native_descriptors[index].name.len
	}
	for index in 0 .. hashtable_driver_names.len {
		total += hashtable_driver_names[index].len
	}
	for index in 0 .. bytevector_typed_native_descriptors.len {
		entry := &bytevector_typed_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. transcoder_native_descriptors.len {
		entry := &transcoder_native_descriptors[index]
		total += entry.name.len
	}
	for index in 0 .. memory_port_descriptors.len {
		total += memory_port_descriptors[index].name.len
	}
	for index in 0 .. selected_file_port_descriptors.len {
		total += selected_file_port_descriptors[index].name.len
	}
	for index in 0 .. standard_binary_port_descriptors.len {
		total += standard_binary_port_descriptors[index].name.len
	}
	for index in 0 .. keyword_native_descriptors.len {
		total += keyword_native_descriptors[index].name.len
	}
	for index in 0 .. setter_native_descriptors.len {
		total += setter_native_descriptors[index].name.len
	}
	for index in 0 .. goops_bootstrap_descriptors.len {
		total += goops_bootstrap_descriptors[index].name.len
	}
	for index in 0 .. unicode_native_descriptors.len {
		total += unicode_native_descriptors[index].name.len
	}
	return total
}

fn test_static_descriptor_reads_allocate_nothing_and_names_outlive_vm_regions() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	before := region.used()
	checksum := descriptor_name_checksum()
	assert checksum > 0 && region.used() == before
	region.pop()
	for _ in 0 .. 4 {
		region.push()
		mut vm := new()
		vm.ensure_goops()
		check_all_prelude_descriptors(vm, &region)
		assert region.owns(vm) && region.owns(vm.owner)
		retained_name := vm.globals[(*vm.bindings)['exact']].procedure_pointer().name
		assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
		region.pop()
		region.reset()
		assert retained_name == 'exact'
		assert descriptor_name_checksum() == checksum
	}
}

fn test_prelude_procedures_are_vm_owned_and_pristine_identity_survives_rebinding_and_gc() {
	mut vm := new()
	mut other := new()
	vm.ensure_goops()
	other.ensure_goops()
	count := vm.standard_count
	originals := vm.globals.clone()
	report := vm.report_environment(5) or { panic(err) }

	mut names := []string{len: count}
	for name, index in *vm.bindings { if index < count { names[index] = name } }
	for index, name in names {
		original := originals[index]
		second := other.globals[(*other.bindings)[name]]
		assert second.tag == original.tag
		match original.tag {
			.procedure {
				assert voidptr(original.procedure_pointer()) != voidptr(second.procedure_pointer())
				assert voidptr(original.procedure_pointer().owner) == voidptr(vm.owner)
				assert voidptr(second.procedure_pointer().owner) == voidptr(other.owner)
			}
			.goops_class {
				assert voidptr(original.goops_class_pointer()) != voidptr(second.goops_class_pointer())
				assert voidptr(original.goops_class_pointer().owner) == voidptr(vm.owner)
				assert voidptr(second.goops_class_pointer().owner) == voidptr(other.owner)
			}
			.integer {
				assert name in ['min-fixnum', 'max-fixnum']
				assert original.whole() == second.whole()
			}
			.pair {
				assert name == '%goops-unbound'
				assert eqv(original, vm.goops.unbound) && eqv(second, other.goops.unbound)
				assert original.read_only && second.read_only && !eqv(original, second)
			}
			else { panic('unexpected prelude binding ${name}: ${original.tag}') }
		}
		vm.define(name, integer(index)) or { panic(err) }
	}
	gc_collect()
	for index, name in names {
		original := vm.lookup_in(report, name) or { panic(err) }
		assert original.tag == originals[index].tag
		match original.tag {
			.procedure {
				assert voidptr(original.procedure_pointer()) == voidptr(originals[index].procedure_pointer())
			}
			.goops_class {
				assert voidptr(original.goops_class_pointer()) == voidptr(originals[index].goops_class_pointer())
			}
			.integer, .pair { assert eqv(original, originals[index]) }
			else { panic('unexpected prelude binding ${name}: ${original.tag}') }
		}
	}
	plus := originals[(*vm.bindings)['+']]
	assert vm.call(plus, [integer(20), integer(22)]) or { panic(err) }.whole() == 42
	assert other.eval('(+ 20 22)') or { panic(err) }.whole() == 42
	if _ := other.call(plus, [integer(20), integer(22)]) {
		assert false
	}
	mut host_key := 'host-owned-prelude-key'.clone()
	vm.bind_global(host_key, integer(99))
	unsafe { vmemset(host_key.str, `x`, host_key.len) }
	unsafe { host_key.free() }
	assert vm.global_lookup('host-owned-prelude-key') or { panic(err) }.whole() == 99
}
