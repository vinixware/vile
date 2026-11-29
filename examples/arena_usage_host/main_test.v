module main

import arena

fn test_public_usage_control_example_exports_diagnostic_and_scalar_observation() {
	mut region := arena.new()
	borrowed := evaluate_borrowed(&region)
	assert borrowed.limited && borrowed.used > borrowed.limit
	text := borrowed.text.clone()
	region.reset()
	assert region.used() == 0 && text.contains('arena usage limit exceeded')
	region.free()
	assert text.contains('bytes used; limit')
	unsafe { text.free() }
}
