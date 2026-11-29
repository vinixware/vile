module unicode17

import arena

fn test_scalar_codecs_use_only_fixed_local_c_storage() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1000 {
		a, b, _, count := fold(`ß`)
		assert count == 2 && a == i32(`s`) && b == i32(`s`)
		bytes, width := encode(`😀`)
		assert bytes == u32(0x80989ff0) && width == 4
		ch, consumed := decode(bytes, width)
		assert ch == `😀` && consumed == 4
		assert matches_ascii('bacKspace', 0, 'bacKspace'.len, 'backspace', true)
	}
	assert region.used() == before
	_, empty := decode(0, 0)
	_, too_long := decode(0, 5)
	_, invalid := decode(0x80, 1)
	_, partial := decode(0x80989ff0, 3)
	assert empty < 0 && too_long < 0 && invalid < 0 && partial < 0
}
