module scheme

import arena

struct GoopsSlot {
mut:
	name               string
	native_field       GoopsNativeField
	read_only          bool
	hidden             bool
	protected          bool
	opaque             bool
	raw_getter         Value
	checked_getter     Value
	raw_setter         Value
	metadata           &GoopsSlotMetadata = unsafe { nil }
	class_allocated    bool
	each_subclass      bool
	virtual            bool
	virtual_getter     Value
	has_virtual_getter bool
	virtual_setter     Value
	has_virtual_setter bool
	shared             &Value = unsafe { nil }
	instance_index     int    = -1
	init_keyword       string
	has_init_keyword   bool
	init_value         Value
	has_init_value     bool
	init_thunk         Value
	has_init_thunk     bool
	getter             Value
	setter             Value
	accessor           Value
}

@[heap]
struct GoopsClass {
	owner            &Owner
	allocation_owner voidptr = v_arena_current()
mut:
	registered          bool
	retired             bool
	version             u64 = 1
	dispatch_generation u64
	history             []GoopsClassHistory
	name                string
	supers              []&GoopsClass
	representation      GoopsRepresentation
	fields              []Value
	direct_subclasses   &GoopsPublicReferences = unsafe { nil }
	direct_methods      &GoopsPublicReferences = unsafe { nil }
	redefined           &GoopsClass            = unsafe { nil }
	// Historical layouts point back to their retained public class identity.
	live_class               &GoopsClass = unsafe { nil }
	layout                   Value
	flags                    i64
	finalizer                Value
	printer                  Value
	name_value               Value
	meta                     &GoopsClass = unsafe { nil }
	meta_layout_version      u64         = 1
	meta_migrating           bool
	migration_copy           bool
	migration_source_version u64
	cpl                      []&GoopsClass
	direct_slots             []GoopsSlot
	direct_definitions       []Value
	definitions              []Value
	slots                    []GoopsSlot
	instance_fields          int
	has_init_thunks          bool
	call_slot                int = -1
}

@[heap]
struct GoopsInstance {
mut:
	owner_or_role  voidptr = v_arena_current()
	class          &GoopsClass
	field_count    int
	migrating      bool
	has_role       bool
	layout_version u64
	fields         &Value = unsafe { nil }
}

@[heap]
struct GoopsRuntime {
mut:
	allocator             arena.Allocator      = arena.current_allocator()
	references            &GoopsReference      = unsafe { nil }
	free_references       &GoopsReference      = unsafe { nil }
	extended_edges        &GoopsExtendedEdge   = unsafe { nil }
	free_extended_edges   &GoopsExtendedEdge   = unsafe { nil }
	metaclass_cache       &GoopsMetaclassCache = unsafe { nil }
	temporary_references  int
	method_walk_epoch     u64
	protocols_ready       bool
	deferred              bool
	starting              bool
	bootstrap_failed      bool
	deferred_start        int = -1
	has_class_printers    bool
	finalizers            &GoopsFinalizers = unsafe { nil }
	print_parts           Value
	print_text            Value
	has_redefinitions     bool
	make_binding          int = -1
	initialize_binding    int = -1
	allocate_binding      int = -1
	applicability_binding int = -1
	effective_binding     int
	specialized_binding   int
	standard_applicability Value
	standard_effective    Value
	applicability_epoch   u64
	class_constructor     Value
	equal_graph           Value
	compare_chain         Value
	reduce_chain          Value
	primitive_abs         Value
	primitive_setter      Value
	make_instance         Value
	initialize            Value
	allocate_instance     Value
	make_generation       u64
	initialize_generation u64
	allocate_generation   u64
	protocol_classes      map[string]&GoopsClass
	slot_missing          Value
	slot_unbound          Value
	virtual_read          Value
	missing_read          Value
	missing_bound         Value
	no_applicable         Value
	no_next               Value
	retry                 Value
	migration_procedure   Value
	class_redefinition    Value
	extended_constructor  Value
	unbound               Value
	slot_class            &GoopsClass = unsafe { nil }
	classes               []&GoopsClass
	file_input_class      &GoopsClass = unsafe { nil }
	file_output_class     &GoopsClass = unsafe { nil }
	file_duplex_class     &GoopsClass = unsafe { nil }
	by_kind               []&GoopsClass
	meta                  &GoopsClass = unsafe { nil }
	top                   &GoopsClass = unsafe { nil }
	object                &GoopsClass = unsafe { nil }
	generic_setter_class  &GoopsClass = unsafe { nil }
	accessor_class        &GoopsClass = unsafe { nil }
	generic_class         &GoopsClass = unsafe { nil }
	method_class          &GoopsClass = unsafe { nil }
	applicable_struct     &GoopsClass = unsafe { nil }
}

fn goops_class_value(class &GoopsClass) Value {
	return payload_value(.goops_class, class)
}

fn (value Value) goops_class_pointer() &GoopsClass {
	return unsafe { &GoopsClass(value.pointer()) }
}

fn (value Value) goops_instance_pointer() &GoopsInstance {
	if value.tag == .goops_method { return unsafe { (&GoopsMethod(value.pointer())).role.object } }
	return unsafe { &GoopsInstance(value.pointer()) }
}

// An applicable instance remains a procedure even while its procedure slot is
// unbound. The cached slot index keeps procedure? and the common call path free
// of class-precedence scans.
@[inline]
fn (value Value) is_callable() bool {
	return value.tag == .procedure || (value.goops_kind() == .goops_instance
		&& value.goops_instance_pointer().class.call_slot >= 0)
}

fn (vm &VM) check_callable_owner(value Value) ! {
	if !value.is_callable() { return failure('expected a procedure') }
	owner := if value.tag == .procedure {
		value.procedure_pointer().owner
	} else {
		value.goops_instance_pointer().class.owner
	}
	if voidptr(owner) != voidptr(vm.owner) { return failure('procedure belongs to another VM') }
}

// Merge borrowed superclass CPLs with the direct-super order. Only class
// creation allocates this result and its cursor array; class-of allocates none.
fn goops_merge_cpl(supers []&GoopsClass) ![]&GoopsClass {
	mut result := []&GoopsClass{}
	mut cursors := []int{len: supers.len + 1}
	for {
		mut candidate := unsafe { &GoopsClass(nil) }
		mut pending := false
		for source in 0 .. cursors.len {
			sequence := if source == supers.len { supers } else { supers[source].cpl }
			if cursors[source] >= sequence.len { continue }
			pending = true
			head := sequence[cursors[source]]
			mut in_tail := false
			for other in 0 .. cursors.len {
				other_sequence := if other == supers.len { supers } else { supers[other].cpl }
				for position in cursors[other] + 1 .. other_sequence.len {
					if voidptr(other_sequence[position]) == voidptr(head) {
						in_tail = true
						break
					}
				}
				if in_tail { break }
			}
			if !in_tail {
				candidate = head
				break
			}
		}
		if !pending { return result }
		if isnil(candidate) { return failure('inconsistent class precedence order') }
		result << candidate
		for source in 0 .. cursors.len {
			sequence := if source == supers.len { supers } else { supers[source].cpl }
			if cursors[source] < sequence.len && voidptr(sequence[cursors[source]]) == voidptr(candidate) {
				cursors[source]++
			}
		}
	}
	return result
}

fn goops_new_class(owner &Owner, name string, name_value Value, supers []&GoopsClass, meta &GoopsClass) !&GoopsClass {
	for super in supers {
		if voidptr(super.owner) != voidptr(owner) {
			return failure('superclass belongs to another VM')
		}
	}
	for i in 0 .. supers.len {
		for j in i + 1 .. supers.len {
			if voidptr(supers[i]) == voidptr(supers[j]) {
				return failure('duplicate direct superclass')
			}
		}
	}
	mut class := &GoopsClass{
		name:                name
		name_value:          name_value
		owner:               owner
		supers:              supers
		meta:                meta
		meta_layout_version: if isnil(meta) { 1 } else { meta.version }
	}
	mut cpl := []&GoopsClass{cap: 1 + supers.len * 4}
	cpl << class
	cpl << goops_merge_cpl(supers)!
	class.cpl = cpl
	return class
}

// The registry holds only builtin classes. User classes can be created in a
// nested host arena without publishing a backing array into the VM's arena.
fn (mut runtime GoopsRuntime) add_class(owner &Owner, name string, supers []&GoopsClass) !&GoopsClass {
	class := goops_new_class(owner, name, text_value(.symbol, name), supers, runtime.meta)!
	runtime.classes << class
	return class
}

fn (mut runtime GoopsRuntime) tag_class(kind Kind, class &GoopsClass) {
	runtime.by_kind[int(kind)] = class
}

const goops_bootstrap_descriptors = [
	NativeDescriptor{'class-of', goops_class_of_native}
	NativeDescriptor{'is-a?', goops_is_a_native}
	NativeDescriptor{'instance?', goops_instance_predicate}
	NativeDescriptor{'class-name', goops_class_name_native}
	NativeDescriptor{'class-direct-supers', goops_class_direct_supers_native}
	NativeDescriptor{'class-precedence-list', goops_class_precedence_native}
	NativeDescriptor{'class-direct-slots', goops_class_direct_slots_native}
	NativeDescriptor{'class-slots', goops_class_slots_native}
	NativeDescriptor{'class-slot-definition', goops_class_slot_definition_native}
	NativeDescriptor{'slot-definition-name', goops_slot_name_native}
	NativeDescriptor{'slot-definition-options', goops_slot_options_native}
	NativeDescriptor{'slot-definition-allocation', goops_slot_allocation_native}
	NativeDescriptor{'slot-definition-getter', goops_slot_getter_native}
	NativeDescriptor{'slot-definition-setter', goops_slot_setter_native}
	NativeDescriptor{'slot-definition-accessor', goops_slot_accessor_native}
	NativeDescriptor{'slot-definition-init-value', goops_slot_init_value_native}
	NativeDescriptor{'slot-definition-init-form', goops_slot_init_form_native}
	NativeDescriptor{'slot-definition-init-thunk', goops_slot_init_thunk_native}
	NativeDescriptor{'slot-definition-init-keyword', goops_slot_init_keyword_native}
	NativeDescriptor{'slot-init-function', goops_slot_init_function_native}
	NativeDescriptor{'make-class', goops_make_class_native}
	NativeDescriptor{'make', goops_make_native}
	NativeDescriptor{'class-slot-ref', goops_class_slot_ref_native}
	NativeDescriptor{'class-slot-set!', goops_class_slot_set_native}
	NativeDescriptor{'slot-bound?', goops_slot_bound_native}
	NativeDescriptor{'slot-exists?', goops_slot_exists_native}
	NativeDescriptor{'make-generic', goops_make_generic_native}
	NativeDescriptor{'make-accessor', goops_make_accessor_native}
	NativeDescriptor{'add-method!', goops_add_method_native}
	NativeDescriptor{'generic-function-name', goops_generic_name_native}
	NativeDescriptor{'generic-function-methods', goops_generic_methods_native}
	NativeDescriptor{'method-specializers', goops_method_specializers_native}
	NativeDescriptor{'method-procedure', goops_method_procedure_native}
	NativeDescriptor{'method-generic-function', goops_method_generic_native},
]!

fn (mut vm VM) install_goops_bootstrap() {
	mut runtime := vm.goops
	if isnil(runtime) {
		runtime = &GoopsRuntime{}
		vm.goops = runtime
	}
	top := runtime.add_class(vm.owner, '<top>', []&GoopsClass{}) or { panic(err) }
	object := runtime.add_class(vm.owner, '<object>', [top]) or { panic(err) }
	meta := runtime.add_class(vm.owner, '<class>', [object]) or { panic(err) }
	runtime.top = top
	runtime.object = object
	runtime.meta = meta
	for index in 0 .. runtime.classes.len {
		mut class := runtime.classes[index]
		class.meta = meta
	}

	unknown := runtime.add_class(vm.owner, '<unknown>', [top]) or { panic(err) }
	number := runtime.add_class(vm.owner, '<number>', [top]) or { panic(err) }
	complex := runtime.add_class(vm.owner, '<complex>', [number]) or { panic(err) }
	real := runtime.add_class(vm.owner, '<real>', [complex]) or { panic(err) }
	integer_class := runtime.add_class(vm.owner, '<integer>', [real]) or { panic(err) }
	fraction := runtime.add_class(vm.owner, '<fraction>', [real]) or { panic(err) }
	list := runtime.add_class(vm.owner, '<list>', [top]) or { panic(err) }
	pair := runtime.add_class(vm.owner, '<pair>', [list]) or { panic(err) }
	null := runtime.add_class(vm.owner, '<null>', [list]) or { panic(err) }
	boolean_class := runtime.add_class(vm.owner, '<boolean>', [top]) or { panic(err) }
	character := runtime.add_class(vm.owner, '<char>', [top]) or { panic(err) }
	string_class := runtime.add_class(vm.owner, '<string>', [top]) or { panic(err) }
	symbol_class := runtime.add_class(vm.owner, '<symbol>', [top]) or { panic(err) }
	keyword_class := runtime.add_class(vm.owner, '<keyword>', [top]) or { panic(err) }
	vector := runtime.add_class(vm.owner, '<vector>', [top]) or { panic(err) }
	bytevector := runtime.add_class(vm.owner, '<bytevector>', [top]) or { panic(err) }
	applicable := runtime.add_class(vm.owner, '<applicable>', [top]) or { panic(err) }
	procedure := runtime.add_class(vm.owner, '<procedure>', [applicable]) or { panic(err) }
	port := runtime.add_class(vm.owner, '<port>', [top]) or { panic(err) }
	input := runtime.add_class(vm.owner, '<input-port>', [port]) or { panic(err) }
	output := runtime.add_class(vm.owner, '<output-port>', [port]) or { panic(err) }
	combined := runtime.add_class(vm.owner, '<input-output-port>', [input, output]) or { panic(err) }
	file_port := runtime.add_class(vm.owner, '<file-port>', [port]) or { panic(err) }
	runtime.file_input_class = runtime.add_class(vm.owner, '<file-input-port>', [file_port, input]) or { panic(err) }
	runtime.file_output_class = runtime.add_class(vm.owner, '<file-output-port>', [file_port, output]) or { panic(err) }
	runtime.file_duplex_class = runtime.add_class(vm.owner, '<file-input-output-port>', [file_port, combined]) or { panic(err) }
	syntax_class := runtime.add_class(vm.owner, '<syntax>', [top]) or { panic(err) }
	promise := runtime.add_class(vm.owner, '<promise>', [top]) or { panic(err) }
	hashtable := runtime.add_class(vm.owner, '<hashtable>', [top]) or { panic(err) }
	record := runtime.add_class(vm.owner, '<record>', [top]) or { panic(err) }
	record_type := runtime.add_class(vm.owner, '<record-type>', [top]) or { panic(err) }
	enumeration := runtime.add_class(vm.owner, '<enumeration>', [top]) or { panic(err) }
	codec := runtime.add_class(vm.owner, '<codec>', [top]) or { panic(err) }
	transcoder := runtime.add_class(vm.owner, '<transcoder>', [top]) or { panic(err) }
	environment := runtime.add_class(vm.owner, '<environment>', [top]) or { panic(err) }
	mut applicable_struct := runtime.add_class(vm.owner, '<applicable-struct>', [
		object,
		applicable,
	]) or { panic(err) }
	applicable_struct.direct_slots = [GoopsSlot{
		name:             'procedure'
		getter:           boolean(false)
		setter:           boolean(false)
		accessor:         boolean(false)
		instance_index:   0
		init_keyword:     'procedure'
		has_init_keyword: true
	}]
	applicable_struct.slots = applicable_struct.direct_slots
	applicable_struct.instance_fields = 1
	applicable_struct.call_slot = 0
	runtime.applicable_struct = applicable_struct
	runtime.generic_class = runtime.add_class(vm.owner, '<generic>', [applicable_struct]) or { panic(err) }
	with_setter := runtime.add_class(vm.owner, '<applicable-struct-with-setter>', [applicable_struct]) or { panic(err) }
	runtime.generic_setter_class = runtime.add_class(vm.owner, '<generic-with-setter>', [
		runtime.generic_class,
		with_setter,
	]) or { panic(err) }
	runtime.accessor_class = runtime.add_class(vm.owner, '<accessor>', [runtime.generic_setter_class]) or { panic(err) }
	runtime.method_class = runtime.add_class(vm.owner, '<method>', [object]) or { panic(err) }
	runtime.slot_class = runtime.add_class(vm.owner, '<slot>', [object]) or { panic(err) }
	marker := cons(text_value(.symbol, 'unbound'), nil_value())
	runtime.unbound = Value{ ...marker, read_only: true }
	runtime.by_kind = []&GoopsClass{cap: int(Kind.goops_migration) + 1}
	for _ in 0 .. int(Kind.goops_migration) + 1 { runtime.by_kind << unknown }
	runtime.tag_class(.unspecified, unknown)
	runtime.tag_class(.eof, unknown)
	runtime.tag_class(.nil, null)
	runtime.tag_class(.boolean, boolean_class)
	runtime.tag_class(.integer, integer_class)
	runtime.tag_class(.big_integer, integer_class)
	runtime.tag_class(.rational, fraction)
	runtime.tag_class(.big_rational, fraction)
	runtime.tag_class(.real, real)
	runtime.tag_class(.exact_complex, complex)
	runtime.tag_class(.inexact_complex, complex)
	runtime.tag_class(.character, character)
	runtime.tag_class(.string, string_class)
	runtime.tag_class(.symbol, symbol_class)
	runtime.tag_class(.keyword, keyword_class)
	runtime.tag_class(.pair, pair)
	runtime.tag_class(.vector, vector)
	runtime.tag_class(.bytevector, bytevector)
	runtime.tag_class(.procedure, procedure)
	runtime.tag_class(.input_port, input)
	runtime.tag_class(.output_port, output)
	runtime.tag_class(.input_output_port, combined)
	runtime.tag_class(.syntax, syntax_class)
	runtime.tag_class(.promise, promise)
	runtime.tag_class(.hashtable, hashtable)
	runtime.tag_class(.record, record)
	runtime.tag_class(.record_type, record_type)
	runtime.tag_class(.enumeration, enumeration)
	runtime.tag_class(.codec, codec)
	runtime.tag_class(.transcoder, transcoder)
	runtime.tag_class(.environment, environment)
	runtime.tag_class(.goops_method, runtime.method_class)
	runtime.tag_class(.goops_slot, runtime.slot_class)
	for class_index in 0 .. runtime.classes.len {
		mut class := runtime.classes[class_index]
		if class.direct_slots.len > 0 {
			for index in 0 .. class.direct_slots.len {
				name := text_value(.symbol, class.direct_slots[index].name)
				slot := &class.direct_slots[index]
				mut options := nil_value()
				init_keyword := if slot.has_init_keyword {
					keyword(slot.init_keyword) or { panic(err) }
				} else {
					boolean(false)
				}
				if slot.has_init_keyword {
					options = cons(keyword('init-keyword') or { panic(err) }, cons(init_keyword, options))
				}
				class.direct_slots[index].init_value = runtime.unbound
				class.direct_slots[index].metadata = &GoopsSlotMetadata{ name: name, options: cons(keyword('name') or { panic(err) }, cons(name, options)), init_thunk: boolean(false), allocation: keyword('instance') or { panic(err) }, init_keyword: init_keyword }
			}
		}
	}
	vm.bind_global('min-fixnum', integer(exact_min))
	vm.bind_global('max-fixnum', integer(exact_max))
	for class in runtime.classes { vm.bind_global(class.name, goops_class_value(class)) }
	for index in 0 .. goops_bootstrap_descriptors.len {
		entry := &goops_bootstrap_descriptors[index]
		mode := match entry.name {
			'slot-bound?' { ProcedureKind.goops_slot_bound }
			'class-slot-ref' { ProcedureKind.goops_class_slot_ref }
			'class-slot-set!' { ProcedureKind.goops_class_slot_set }
			else { ProcedureKind.native }
		}
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: mode, name: entry.name, native: entry.callback }))
	}
	bridge := &Function{
		code:         unsafe { nil }
		params:       2
		slot_count:   2
		instructions: [bridge_instruction(.goops_bound_enter, 0, 0),
			bridge_instruction(.goops_bound_finish, 0, 0)]
	}
	vm.goops_slot_bound_bridge = procedure_value(&Procedure{
		owner:    vm.owner
		mode:     .closure
		name:     'slot-bound?'
		function: bridge
	})
	vm.bind_global('slot-ref', procedure_value(&Procedure{ owner: vm.owner, mode: .goops_slot_ref, name: 'slot-ref' }))
	vm.bind_global('slot-set!', procedure_value(&Procedure{ owner: vm.owner, mode: .goops_slot_set_direct, name: 'slot-set!' }))
	vm.install_goops_dispatch_hooks()
	vm.install_goops_slot_hooks()
}

fn (vm &VM) checked_goops_class(value Value) !&GoopsClass {
	if value.tag != .goops_class { return failure('expected a class') }
	class := value.goops_class_pointer()
	if voidptr(class.owner) != voidptr(vm.owner) { return failure('class belongs to another VM') }
	return class
}

fn (vm &VM) goops_class_for(value Value) !&GoopsClass {
	if value.tag == .goops_class {
		class := vm.checked_goops_class(value)!
		return class.meta
	}
	if value.goops_kind() == .goops_instance {
		instance := value.goops_instance_pointer()
		if voidptr(instance.class.owner) != voidptr(vm.owner) {
			return failure('instance belongs to another VM')
		}
		return instance.class
	}
	if value.tag == .procedure && value.procedure_pointer().mode in [.goops_generic, .goops_make,
		.goops_generic_setter, .goops_accessor] {
		g := vm.checked_goops_generic(value)!
		if !isnil(g.type_class) { return g.type_class }
		return vm.goops.generic_class
	}

	if value.tag == .procedure && value.procedure_pointer().goops_primitive_enabled() {
		vm.check_callable_owner(value)!
		return vm.goops_protocol_class('<primitive-generic>')
	}
	if value.tag == .goops_slot {
		d := vm.checked_goops_slot_definition(value)!
		return if isnil(d.type_class) { vm.goops.slot_class } else { d.type_class }
	}
	if value.goops_kind() == .goops_method {
		if voidptr(value.goops_method_pointer().owner) != voidptr(vm.owner) {
			return failure('method belongs to another VM')
		}
		return if isnil(value.goops_method_pointer().type_class) {
			vm.goops.method_class
		} else {
			value.goops_method_pointer().type_class
		}
	}
	match value.tag {
		.input_port { if value.input_pointer().file_backed { return vm.goops.file_input_class } }
		.output_port { if value.output_pointer().file_backed { return vm.goops.file_output_class } }
		.input_output_port {
			if value.input_pointer().file_backed && value.output_pointer().file_backed {
				return vm.goops.file_duplex_class
			}
		}
		else {}
	}
	return vm.goops.by_kind[int(value.tag)]
}

fn goops_class_of_native(mut vm VM, args []Value) !Value {
	check_arity('class-of', args.len, 1, 1)!
	return goops_class_value(vm.goops_class_for(args[0])!)
}

fn goops_is_a_native(mut vm VM, args []Value) !Value {
	check_arity('is-a?', args.len, 2, 2)!
	wanted := vm.checked_goops_class(args[1])!
	actual := vm.goops_class_for(args[0])!
	for class in actual.cpl {
		if voidptr(class) == voidptr(wanted) { return boolean(true) }
	}
	return boolean(false)
}

fn goops_instance_predicate(mut vm VM, args []Value) !Value {
	check_arity('instance?', args.len, 1, 1)!
	if args[0].tag == .goops_class {
		vm.checked_goops_class(args[0])!
		return boolean(true)
	}
	if args[0].goops_kind() == .goops_instance {
		vm.goops_class_for(args[0])!
		return boolean(true)
	}
	if args[0].tag in [.goops_method, .goops_slot] || (args[0].tag == .procedure
		&& args[0].procedure_pointer().mode in [.goops_generic, .goops_make, .goops_generic_setter,
			.goops_accessor]) {
		vm.goops_class_for(args[0])!
		return boolean(true)
	}
	return boolean(false)
}

fn goops_class_name_native(mut vm VM, args []Value) !Value {
	check_arity('class-name', args.len, 1, 1)!
	return vm.checked_goops_class(args[0])!.name_value
}

fn goops_class_list(classes []&GoopsClass) Value {
	mut result := nil_value()
	for index := classes.len - 1; index >= 0; index-- {
		result = cons(goops_class_value(classes[index]), result)
	}
	return result
}

fn goops_class_direct_supers_native(mut vm VM, args []Value) !Value {
	check_arity('class-direct-supers', args.len, 1, 1)!
	return goops_class_list(vm.checked_goops_class(args[0])!.supers)
}

fn goops_class_precedence_native(mut vm VM, args []Value) !Value {
	check_arity('class-precedence-list', args.len, 1, 1)!
	return goops_class_list(vm.checked_goops_class(args[0])!.cpl)
}
