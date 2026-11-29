module scheme

import os

fn test_selected_extension_procedures_exist_in_root_and_pristine_report_environments() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/extension-procedures.txt') or { panic(err) }
	mut vm := new()
	report := vm.report_environment(5) or { panic(err) }
	mut count := 0
	for name in fixture.split_into_lines() {
		if name == '' || name[0] == `;` { continue }
		root := vm.lookup(name) or { panic('${name}: ${err}') }
		if root.kind() != .procedure { panic('${name}: expected procedure') }
		original := vm.eval_value(symbol(name) or { panic(err) }, report) or { panic(err) }
		if !eqv(root, original) { panic('${name}: report binding differs from root') }
		vm.define(name, integer(0)) or { panic(err) }
		retained := vm.eval_value(symbol(name) or { panic(err) }, report) or { panic(err) }
		if !eqv(retained, original) {
			panic('${name}: report binding changed after root redefinition')
		}
		count++
	}
	if count == 0 { panic('empty extension procedure fixture') }
}
