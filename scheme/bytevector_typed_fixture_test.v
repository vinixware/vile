module scheme

import math
import os
import strconv

fn test_independent_bytevector_integer_ieee_and_unicode_codec_fixtures() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/bytevector_typed.tsv') or { panic(err.msg()) }
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err.msg()) }
	mut count := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		assert fields.len == 3, line
		kind, source, expected := fields[0], fields[1], fields[2]
		value := vm.eval(source) or {
			assert kind == 'error', '${source}: ${err.msg()}'
			count++
			continue
		}
		assert kind != 'error', source
		if kind == 'float' {
			assert value.tag == .real, source
			if expected == 'nan' {
				assert math.is_nan(value.floating()), source
			} else {
				assert math.f64_bits(value.floating()) == strconv.parse_uint(expected, 10, 64) or { panic(err.msg()) }, source
			}
		} else {
			actual := write(value) or { panic(err.msg()) }
			assert actual == expected, '${source}: got ${actual}, expected ${expected}'
		}
		assert vm.active.len == 0
		count++
	}
	assert count > 3000
}
