module scheme

// This compiler's array-assignment temporary is a C int even though V int
// and array lengths are 64-bit. Keep the ordinary bounds check, then store
// through a full-width pointer index. No pointer survives this call.
@[inline]
fn container_store[T](mut items []T, index int, value T) {
	if index < 0 || index >= items.len { panic('container index out of range') }
	unsafe { (&T(items.data))[index] = value }
}

// Callers use this after validating a public range, or for a private index
// proven within the current initialized length. It does not accept spare cap.
@[inline]
fn container_store_validated[T](mut items []T, index int, value T) {
	unsafe { (&T(items.data))[index] = value }
}

// Value's default representation is all zero. Capacity-only allocation avoids
// the compiler's per-element struct initializer, which has the same narrowing.
fn value_storage(length int) []Value {
	mut items := []Value{cap: length}
	if length > 0 { unsafe { vmemset(items.data, 0, length * int(sizeof(Value))) } }
	unsafe { items.len = length }
	return items
}

// A fully initialized scanned array is published only after the loop. The
// pointer remains local to this allocation and never crosses a callback.
fn filled_storage[T](length int, value T) []T {
	mut items := []T{cap: length}
	for i in 0 .. length {
		unsafe { (&T(items.data))[i] = value }
	}
	unsafe { items.len = length }
	return items
}

// Explicit ends equal to max_i32 have a special meaning to array.slice.
// Copy the validated exact range directly instead, including that boundary.
@[inline]
fn copy_values(items []Value, start int, end int) []Value {
	return copy_container_range(items, start, end)
}

fn copy_container_range[T](items []T, start int, end int) []T {
	if start < 0 || end < start || end > items.len { panic('container range out of bounds') }
	count := end - start
	mut result := []T{cap: count}
	if count > 0 {
		unsafe { vmemcpy(result.data, &T(items.data) + start, count * int(sizeof(T))) }
	}
	unsafe { result.len = count }
	return result
}
