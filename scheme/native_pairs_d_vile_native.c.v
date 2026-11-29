module scheme

// Share the generated-C private pair type rather than aliasing a VM Pair.
// Host pairs use a negative marker only while preparing an entry; C never sees it.
const native_host_pair = i64(-1)
const native_pair_capacity = 4096

@[typedef]
struct C.VileNativePair {
mut:
	car i64
	cdr &C.VileNativePair = unsafe { nil }
}

struct NativePairInput {
	cells &C.VileNativePair
mut:
	used int
	visited u64
}

fn native_input_scalar(value Value) ?NativeScalar {
	if value.tag == .pair {
		return NativeScalar{x: i64(u64(value.pointer())), k: native_host_pair}
	}
	scalar := native_scalar(value)
	if scalar.k == 0 { return none }
	return scalar
}

// A failed import changes no VM state. Capacity bounds cycles and long lists;
// rejecting further pair imports for this plan prevents quadratic VM replay.
@[direct_array_access]
fn (mut input NativePairInput) import_list(value C.VileNativeValue) ?C.VileNativeValue {
	if value.k != native_host_pair { return value }
	start := input.used
	mut current := Value{tag: .pair, bits: ValueBits{payload: unsafe { voidptr(value.x) }}}
	for current.tag == .pair {
		if input.used >= native_pair_capacity { return none }
		input.visited++
		pair := current.pair_pointer()
		if pair.car.tag != .integer { return none }
		unsafe {
			input.cells[input.used] = C.VileNativePair{car: pair.car.whole()}
			if input.used > start { input.cells[input.used - 1].cdr = &input.cells[input.used] }
		}
		input.used++
		current = pair.cdr
	}
	if current.tag != .nil { return none }
	return C.VileNativeValue{x: i64(u64(unsafe { &input.cells[start] })), k: 3}
}

fn (mut scope NativeScope) import_pair_inputs(mut plan NativePlan, args &C.VileNativeValue, argc int, pool voidptr) ?int {
	mut input := NativePairInput{cells: unsafe { &C.VileNativePair(pool) }}
	defer { scope.pair_nodes_visited += input.visited }
	for i in 0 .. argc {
		value := input.import_list(unsafe { args[i] }) or {
			plan.pair_inputs_rejected = true
			scope.pair_input_rejections++
			return none
		}
		unsafe { args[i] = value }
	}
	for i, capture in plan.captures {
		if capture.alias < i {
			scope.capture_values[i] = scope.capture_values[capture.alias]
			continue
		}
		scope.capture_values[i] = input.import_list(scope.capture_values[i]) or {
			plan.pair_inputs_rejected = true
			scope.pair_input_rejections++
			return none
		}
	}
	return input.used
}
