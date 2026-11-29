module scheme

const hashtable_driver_names = ['hashtable-ref', 'hashtable-set!', 'hashtable-delete!',
	'hashtable-contains?', 'hashtable-update!']!

const hashtable_native_descriptors = [
	NativeDescriptor{'make-eq-hashtable', hashtable_make_eq},
	NativeDescriptor{'make-eqv-hashtable', hashtable_make_eqv},
	NativeDescriptor{'make-hashtable', hashtable_make_custom},
	NativeDescriptor{'hashtable?', hashtable_predicate},
	NativeDescriptor{'hashtable-size', hashtable_size},
	NativeDescriptor{'hashtable-copy', hashtable_copy},
	NativeDescriptor{'hashtable-clear!', hashtable_clear},
	NativeDescriptor{'hashtable-keys', hashtable_keys},
	NativeDescriptor{'hashtable-entries', hashtable_entries},
	NativeDescriptor{'hashtable-equivalence-function', hashtable_equivalence},
	NativeDescriptor{'hashtable-hash-function', hashtable_hash_function},
	NativeDescriptor{'hashtable-mutable?', hashtable_mutable},
	NativeDescriptor{'equal-hash', hashtable_equal_hash},
	NativeDescriptor{'string-hash', hashtable_string_hash},
	NativeDescriptor{'string-ci-hash', hashtable_string_ci_hash},
	NativeDescriptor{'symbol-hash', hashtable_symbol_hash},
]!

enum HashtableMode as u8 {
	eq
	eqv
	custom
}

enum HashtableOperation as u8 {
	ref
	set
	delete
	contains
	update
}

enum HashtablePhase as u8 {
	hash
	lookup
	found
	hash_wait
	equiv_wait
	update_wait
}

struct HashtableEntry {
mut:
	key   Value
	value Value
	hash  u64
	next  int = -1
	live  bool
}

@[heap]
struct Hashtable {
	owner         &Owner
	mode          HashtableMode
	hash_function Value
	equivalence   Value
	mutable       bool
mut:
	buckets  map[u64]int
	entries  []HashtableEntry
	free     int = -1
	size     int
	revision u64
}

// Only scalar progress is copied after capture. Table containers remain live
// mutable objects; a resumed operation revalidates candidate indices by revision.
@[heap]
struct HashtableOperationState {
	operation HashtableOperation
mut:
	phase      HashtablePhase
	hash       u64
	revision   u64
	index      int = -1
	previous   int = -1
	committing bool
}

fn (value Value) hashtable_pointer() &Hashtable { return unsafe { &Hashtable(value.pointer()) } }

fn table_operation(value Value) &HashtableOperationState {
	return unsafe { &HashtableOperationState(value.pointer()) }
}

fn (vm &VM) checked_hashtable(value Value) !&Hashtable {
	if value.tag != .hashtable { return failure('expected a hashtable') }
	table := value.hashtable_pointer()
	if voidptr(table.owner) != voidptr(vm.owner) {
		return failure('hashtable belongs to another VM')
	}
	return table
}

fn (vm &VM) pristine_table_predicate(name string) !Value {
	index := vm.global_index(name)!
	return vm.standard_original[index] or { vm.globals[index] }
}

fn hashtable_capacity(args []Value, index int) !int {
	if args.len <= index { return 0 }
	count := allocation_count(args[index], int(sizeof(HashtableEntry)))!
	// V's map metadata uses u32 offsets. Reject hints outside its representable
	// indexing range before narrowing; ordinary allocation limits still apply.
	if u64(count) > u64(0x0fffffff) { return failure('hashtable capacity exceeds supported range') }
	return count
}

fn new_hashtable(owner &Owner, mode HashtableMode, hash Value, equivalence Value, mutable bool, capacity int) &Hashtable {
	mut table := &Hashtable{ owner: owner, mode: mode, hash_function: hash, equivalence: equivalence, mutable: mutable, entries: []HashtableEntry{cap: capacity} }
	if capacity > 0 { table.buckets.reserve(u32(capacity)) }
	return table
}

fn make_identity_hashtable(mut vm VM, args []Value, mode HashtableMode) !Value {
	check_arity('make-${mode}-hashtable', args.len, 0, 1)!
	equivalence := vm.pristine_table_predicate(if mode == .eq { 'eq?' } else { 'eqv?' })!
	return payload_value(.hashtable, new_hashtable(vm.owner, mode, boolean(false), equivalence, true, hashtable_capacity(args, 0)!))
}

fn hashtable_make_eq(mut vm VM, args []Value) !Value {
	return make_identity_hashtable(mut vm, args, .eq)
}

fn hashtable_make_eqv(mut vm VM, args []Value) !Value {
	return make_identity_hashtable(mut vm, args, .eqv)
}

fn (vm &VM) check_hashtable_callback(value Value) ! {
	if !value.is_callable() { return failure('hashtable callback must be a procedure') }
	vm.check_callable_owner(value)!
}

fn hashtable_make_custom(mut vm VM, args []Value) !Value {
	check_arity('make-hashtable', args.len, 2, 3)!
	vm.check_hashtable_callback(args[0])!
	vm.check_hashtable_callback(args[1])!
	return payload_value(.hashtable, new_hashtable(vm.owner, .custom, args[0], args[1], true, hashtable_capacity(args, 2)!))
}

fn (mut vm VM) install_hashtable_primitives() {
	for operation in 0 .. hashtable_driver_names.len {
		entry := &hashtable_driver_names[operation]
		arity := if operation == int(HashtableOperation.update) {
			4
		} else if operation in [int(HashtableOperation.ref), int(HashtableOperation.set)] {
			3
		} else {
			2
		}
		function := &Function{
			code:         unsafe { nil }
			params:       arity
			slot_count:   6
			instructions: [
				bridge_instruction(.hashtable_init, operation, 0),
				bridge_instruction(.hashtable_step, 0, 0),
				bridge_instruction(.hashtable_collect, 0, 0),
				bridge_instruction(.jump, 1, 0),
			]
		}
		bridge := procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: *entry, function: function })
		vm.bind_global(*entry, procedure_value(&Procedure{ owner: vm.owner, mode: .hashtable, name: *entry, function: function, env: &Environment{ slots: [bridge] } }))
	}
	for index in 0 .. hashtable_native_descriptors.len {
		entry := &hashtable_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: entry.name, native: entry.callback }))
	}
}

fn hashtable_callback_extent(function &Function, env &Environment, table &Hashtable) bool {
	if isnil(function) || !isnil(function.code) || function.instructions.len == 0 || function.instructions[0].op != .hashtable_init || isnil(env) || env.slots[5].tag != .hashtable_operation {
		return false
	}
	state := table_operation(env.slots[5])
	return state.phase in [.hash_wait, .equiv_wait, .update_wait] && env.slots[0].pointer() == voidptr(table)
}

fn (vm &VM) check_hashtable_mutation(table &Hashtable) ! {
	if !table.mutable { return failure('cannot modify an immutable hashtable') }
	// Eq/eqv operations remain scan-free. Updater purity is a documented
	// precondition there; a fresh commit lookup still protects storage safety.
	if table.mode != .custom { return }
	for machine in vm.active {
		if hashtable_callback_extent(machine.function, machine.env, table) {
			return failure('hashtable callback must not mutate its table')
		}
		for frame in machine.frames {
			if hashtable_callback_extent(frame.function, frame.env, table) {
				return failure('hashtable callback must not mutate its table')
			}
		}
	}
}

fn (mut table Hashtable) store(hash u64, key Value, value Value, index int) {
	if index >= 0 {
		table.entries[index].value = value
	} else {
		entry := HashtableEntry{ key: key, value: value, hash: hash, next: table.buckets[hash] or { -1 }, live: true }
		mut slot := table.free
		if slot >= 0 {
			table.free = table.entries[slot].next
			container_store(mut table.entries, slot, entry)
		} else {
			slot = table.entries.len
			table.entries << entry
		}
		table.buckets[hash] = slot
		table.size++
	}
	table.revision++
}

fn (mut table Hashtable) remove(hash u64, index int, previous int) {
	if index < 0 { return }
	next := table.entries[index].next
	if previous >= 0 {
		table.entries[previous].next = next
	} else if next >= 0 {
		table.buckets[hash] = next
	} else {
		table.buckets.delete(hash)
	}
	// Clear both scanned handles before the slot enters the private free chain.
	container_store(mut table.entries, index, HashtableEntry{ next: table.free })
	table.free = index
	table.size--
	table.revision++
}

fn (mut state HashtableOperationState) begin_lookup(table &Hashtable) {
	state.phase = .lookup
	state.revision = table.revision
	state.index = table.buckets[state.hash] or { -1 }
	state.previous = -1
}

fn (mut vm VM) charge_hashtable() ! {
	if vm.active.len > 0 { vm.active.last().charge(vm.options.max_steps)! }
}

fn hashtable_fast(mut vm VM, operation HashtableOperation, table &Hashtable, args []Value) !Value {
	hash := identity_key_hash(args[1])
	mut index := table.buckets[hash] or { -1 }
	mut previous := -1
	for index >= 0 {
		vm.charge_hashtable()!
		entry := table.entries[index]
		if eqv(args[1], entry.key) { break }
		previous = index
		index = entry.next
	}
	match operation {
		.ref { return if index >= 0 { table.entries[index].value } else { args[2] } }
		.contains { return boolean(index >= 0) }
		.set {
			mut target := unsafe { &Hashtable(table) }
			target.store(hash, args[1], args[2], index)
		}
		.delete {
			mut target := unsafe { &Hashtable(table) }
			target.remove(hash, index, previous)
		}
		.update { return failure('invalid native hashtable update') }
	}
	return unspecified()
}

@[direct_array_access]
fn (mut m Machine) start_hashtable(operation HashtableOperation) ! {
	table := m.env.slots[0].hashtable_pointer()
	if operation == .update {
		// Public update arguments are (table key proc default).
		procedure := m.env.slots[2]
		m.env.slots[2] = m.env.slots[3]
		m.env.slots[3] = procedure
	} else {
		m.env.slots[3] = unspecified()
	}
	mut state := &HashtableOperationState{ operation: operation }
	if table.mode == .custom {
		state.phase = .hash
	} else {
		state.hash = identity_key_hash(m.env.slots[1])
		state.begin_lookup(table)
	}
	m.env.slots[5] = payload_value(.hashtable_operation, state)
}

@[direct_array_access]
fn (mut m Machine) step_hashtable(mut vm VM) ! {
	mut state := table_operation(m.env.slots[5])
	table := m.env.slots[0].hashtable_pointer()
	if state.phase == .hash {
		state.phase = .hash_wait
		m.push(table.hash_function)
		m.push(m.env.slots[1])
		m.apply(mut vm, 1, false)!
		return
	}
	if state.phase == .lookup {
		for state.index >= 0 {
			m.charge(vm.options.max_steps)!
			entry := table.entries[state.index]
			if table.mode == .custom {
				m.env.slots[4] = entry.key
				state.phase = .equiv_wait
				m.push(table.equivalence)
				m.push(m.env.slots[1])
				m.push(entry.key)
				m.apply(mut vm, 2, false)!
				return
			}
			if eqv(m.env.slots[1], entry.key) { break }
			state.previous = state.index
			state.index = entry.next
		}
		state.phase = .found
	}
	if state.phase != .found { return failure('invalid hashtable bridge phase') }
	if state.operation == .update && !state.committing {
		state.phase = .update_wait
		m.push(m.env.slots[3])
		m.push(if state.index >= 0 { table.entries[state.index].value } else { m.env.slots[2] })
		m.apply(mut vm, 1, false)!
		return
	}
	match state.operation {
		.ref {
			m.finish_call(if state.index >= 0 {
				table.entries[state.index].value
			} else {
				m.env.slots[2]
			})
		}
		.contains { m.finish_call(boolean(state.index >= 0)) }
		.set, .update {
			mut target := m.env.slots[0].hashtable_pointer()
			target.store(state.hash, m.env.slots[1], m.env.slots[2], state.index)
			m.finish_call(unspecified())
		}
		.delete {
			mut target := m.env.slots[0].hashtable_pointer()
			target.remove(state.hash, state.index, state.previous)
			m.finish_call(unspecified())
		}
	}
}

@[direct_array_access]
fn (mut m Machine) collect_hashtable() ! {
	result := m.pop_value()
	if result.tag == .multiple { return failure('hashtable callback must return one value') }
	mut state := table_operation(m.env.slots[5])
	if m.env.escaped {
		mut scope := m.detach_bridge()
		state = &HashtableOperationState{ ...state }
		scope.slots[5] = payload_value(.hashtable_operation, state)
	}
	table := m.env.slots[0].hashtable_pointer()
	match state.phase {
		.hash_wait {
			state.hash = hashtable_callback_hash(result)!
			state.begin_lookup(table)
		}
		.equiv_wait {
			m.env.slots[4] = unspecified()
			if state.revision != table.revision {
				// A saved callback can resume after mutations outside its dynamic
				// extent. Discard the stale candidate answer, not the continuation.
				state.begin_lookup(table)
			} else if result.is_true() {
				state.phase = .found
			} else {
				state.previous = state.index
				state.index = table.entries[state.index].next
				state.phase = .lookup
			}
		}
		.update_wait {
			m.env.slots[2] = result
			state.committing = true
			// Equivalent to a new set! lookup. Never rerun the updater when a
			// continuation supplies another return value or table contents changed.
			state.begin_lookup(table)
		}
		else { return failure('invalid hashtable callback return') }
	}
}

fn hashtable_predicate(mut _vm VM, args []Value) !Value {
	check_arity('hashtable?', args.len, 1, 1)!
	return boolean(args[0].tag == .hashtable)
}

fn hashtable_size(mut vm VM, args []Value) !Value {
	check_arity('hashtable-size', args.len, 1, 1)!
	return integer(i64(vm.checked_hashtable(args[0])!.size))
}

fn hashtable_mutable(mut vm VM, args []Value) !Value {
	check_arity('hashtable-mutable?', args.len, 1, 1)!
	return boolean(vm.checked_hashtable(args[0])!.mutable)
}

fn hashtable_equivalence(mut vm VM, args []Value) !Value {
	check_arity('hashtable-equivalence-function', args.len, 1, 1)!
	return vm.checked_hashtable(args[0])!.equivalence
}

fn hashtable_hash_function(mut vm VM, args []Value) !Value {
	check_arity('hashtable-hash-function', args.len, 1, 1)!
	return vm.checked_hashtable(args[0])!.hash_function
}

fn hashtable_copy(mut vm VM, args []Value) !Value {
	check_arity('hashtable-copy', args.len, 1, 2)!
	table := vm.checked_hashtable(args[0])!
	mut result_table := new_hashtable(vm.owner, table.mode, table.hash_function, table.equivalence, args.len == 2 && args[1].is_true(), table.size)
	for entry in table.entries {
		if entry.live { result_table.store(entry.hash, entry.key, entry.value, -1) }
	}
	return payload_value(.hashtable, result_table)
}

fn hashtable_clear(mut vm VM, args []Value) !Value {
	check_arity('hashtable-clear!', args.len, 1, 2)!
	mut table := vm.checked_hashtable(args[0])!
	vm.check_hashtable_mutation(table)!
	capacity := hashtable_capacity(args, 1)!
	for i in 0 .. table.entries.len {
		container_store_validated(mut table.entries, i, HashtableEntry{})
	}
	if args.len == 2 {
		table.entries = []HashtableEntry{cap: capacity}
		table.buckets = map[u64]int{}
		if capacity > 0 { table.buckets.reserve(u32(capacity)) }
	} else {
		unsafe { table.entries.len = 0 }
		table.buckets.clear()
	}
	table.free = -1
	table.size = 0
	table.revision++
	return unspecified()
}

fn hashtable_keys(mut vm VM, args []Value) !Value {
	check_arity('hashtable-keys', args.len, 1, 1)!
	table := vm.checked_hashtable(args[0])!
	mut keys := value_storage(table.size)
	mut index := 0
	for entry in table.entries {
		if entry.live {
			container_store_validated(mut keys, index, entry.key)
			index++
		}
	}
	return payload_value(.vector, &Vector{ items: keys })
}

fn hashtable_entries(mut vm VM, args []Value) !Value {
	check_arity('hashtable-entries', args.len, 1, 1)!
	table := vm.checked_hashtable(args[0])!
	mut keys := value_storage(table.size)
	mut entry_values := value_storage(table.size)
	mut index := 0
	for entry in table.entries {
		if entry.live {
			container_store_validated(mut keys, index, entry.key)
			container_store_validated(mut entry_values, index, entry.value)
			index++
		}
	}
	return payload_value(.multiple, &Vector{
		items: [
			payload_value(.vector, &Vector{ items: keys }),
			payload_value(.vector, &Vector{ items: entry_values }),
		]
	})
}
