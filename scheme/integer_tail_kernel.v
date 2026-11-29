module scheme

// These types select checked arithmetic at compilation. No marker value or
// procedure is created at runtime.
struct IntegerTailAdd {}
struct IntegerTailSubtract {}
struct IntegerTailMultiply {}

struct IntegerTailKernelState {
mut:
	left i64
	right i64
	steps int
	advanced bool
}

@[inline]
fn integer_tail_typed_update[T](a i64, b i64) ?i64 {
	$if T is IntegerTailAdd {
		return small_add(a, b)
	} $else $if T is IntegerTailSubtract {
		return small_subtract(a, b)
	} $else $if T is IntegerTailMultiply {
		return small_multiply(a, b)
	} $else {
		return none
	}
}

// The caller owns all six operands and this scalar state for the complete
// call. Neither pointer escapes. Keep parameters/charges in locals through
// the recurrence and commit only complete simultaneous updates.
@[direct_array_access; noinline]
fn integer_tail_kernel[A, B](mut state IntegerTailKernelState, condition Primitive,
	operands &[6]IntegerTailOperand, on_true bool, max_steps int) {
	mut left, mut right := state.left, state.right
	mut steps := state.steps
	mut advanced := false
	cost := 19
	for integer_tail_condition(condition, unsafe { operands[0].get(left, right) },
		unsafe { operands[1].get(left, right) }) == on_true {
		if steps > max_int - cost || (max_steps > 0 && max_steps - steps < cost) { break }
		next_left := integer_tail_typed_update[A](unsafe { operands[2].get(left, right) },
			unsafe { operands[3].get(left, right) }) or { break }
		next_right := integer_tail_typed_update[B](unsafe { operands[4].get(left, right) },
			unsafe { operands[5].get(left, right) }) or { break }
		left, right = next_left, next_right
		steps += cost
		advanced = true
	}
	state.left = left
	state.right = right
	state.steps = steps
	state.advanced = advanced
}

// The two operation choices happen once per entry, outside all recurrence
// iterations. The admission guard has already limited both to these modes.
@[inline]
fn integer_tail_choose_right[A](right_op Primitive, mut state IntegerTailKernelState,
	condition Primitive, operands &[6]IntegerTailOperand, on_true bool, max_steps int) {
	match right_op {
		.add { integer_tail_kernel[A, IntegerTailAdd](mut state, condition, operands, on_true, max_steps) }
		.subtract { integer_tail_kernel[A, IntegerTailSubtract](mut state, condition, operands, on_true, max_steps) }
		.multiply { integer_tail_kernel[A, IntegerTailMultiply](mut state, condition, operands, on_true, max_steps) }
		else {}
	}
}
