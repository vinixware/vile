module scheme

import math
import strconv

fn test_big_numbers_match_independent_python_int_fraction_and_ieee_oracles() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	mut count := 0
	for row in $embed_file('testdata/bignum_cases.tsv').to_string().split_into_lines() {
		if row == '' || row[0] == `#` { continue }
		fields := row.split('\t')
		assert fields.len == 7, row
		value := vm.eval(fields[2]) or {
			assert fields[3] == 'error', '${fields[0]} ${fields[1]}: ${fields[2]}: ${err}'
			assert err is EvalError, row
			count++
			continue
		}
		assert fields[3] != 'error', '${fields[0]} unexpectedly succeeded: ${fields[2]}'
		assert value.kind().str() == fields[5], '${fields[0]} kind ${value.kind()} != ${fields[5]}: ${fields[2]}'
		if fields[3] == 'f64_bits' {
			bits := strconv.parse_uint(fields[6], 16, 64) or { panic(err) }
			assert math.f64_bits(value.floating()) == bits, '${fields[0]}: ${fields[2]}'
		} else {
			actual := write(value) or { panic(err) }
			assert actual == fields[4], '${fields[0]}: ${fields[2]}: ${actual} != ${fields[4]}'
		}
		count++
	}
	assert count == 1241
}
