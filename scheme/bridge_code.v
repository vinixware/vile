module scheme

// Only process-lifetime, instruction-only bridge constants call this helper.
// Their opcodes never patch bindings, and their backing must never be freed or
// grown. Fixed-array slicing copies on the pinned compiler; borrow its global
// address explicitly through V's existing array header instead.
@[unsafe]
fn static_bridge_instructions(data &Instruction, length int) []Instruction {
	return unsafe {
		[]Instruction(array{
			data: data
			len: length
			cap: length
			element_size: sizeof(Instruction)
			flags: .nogrow | .nofree
		})
	}
}
