module scheme

import os

fn test_independent_record_hierarchy_field_and_inspection_model() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/records.tsv') or { panic(err) }
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	mut cases := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		assert fields.len == 2
		actual := write(vm.eval(fields[0]) or { panic('case${cases}: ${err}') }) or { panic(err) }
		assert actual == fields[1], 'case${cases}'
		assert vm.active.len == 0
		cases++
	}
	assert cases == 120
}
