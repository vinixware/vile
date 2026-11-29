module scheme

import os

fn test_independent_valid_codec_and_malformed_subsequence_transcoder_fixtures() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/transcoders.tsv') or { panic(err.msg()) }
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
		actual := write(value) or { panic(err.msg()) }
		assert actual == expected, '${source}: ${actual}, expected ${expected}'
		assert vm.active.len == 0
		count++
	}
	assert count > 4000
}
