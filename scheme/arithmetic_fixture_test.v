module scheme

import math
import os
import strconv

fn test_independent_exact_and_binary64_arithmetic_fixtures() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/arithmetic.tsv') or { panic(err) }
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	mut count := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		assert fields.len == 3, line
		kind, source, expected := fields[0], fields[1], fields[2]
		value := vm.eval(source) or {
			assert kind == 'error', '${source}: ${err}'
			assert expected == '' || err.msg().contains(expected), '${source}: ${err}'
			count++
			continue
		}
		assert kind != 'error', source
		if kind == 'text' {
			assert write(value) or { panic(err) } == expected, source
		} else {
			assert value.tag == .real, source
			x := value.floating()
			if expected == 'nan' {
				assert math.is_nan(x), source
			} else if expected == '+inf' {
				assert math.is_inf(x, 1), source
			} else if expected == '-inf' {
				assert math.is_inf(x, -1), source
			} else {
				wanted := strconv.parse_uint(expected, 10, 64) or { panic(err) }
				actual := math.f64_bits(x)
				distance := if actual > wanted { actual - wanted } else { wanted - actual }
				assert actual == wanted || (kind == 'ulp' && distance <= 4), '${source}: got ${x} bits${actual}, expected${wanted}'
			}
		}
		assert vm.active.len == 0
		count++
	}
	assert count > 10000
}
