module scheme

import os

fn test_enumeration_sets_match_independent_python_integer_fixtures_at_word_boundaries() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/enumeration_sets.tsv') or { panic(err) }
	mut vm := new()
	mut count := 0
	for row in fixture.split_into_lines() {
		fields := row.split('\t')
		assert fields.len == 8
		size := fields[0].int()
		mut symbols := []Value{len: size}
		for i in 0 .. size { symbols[i] = symbol('s${i}') or { panic(err) } }
		universe := vm.call(vm.lookup('make-enumeration') or { panic(err) }, [list(symbols)]) or { panic(err) }
		constructor := vm.call(vm.lookup('enum-set-constructor') or { panic(err) }, [universe]) or { panic(err) }
		a := vm.call(constructor, [vm.eval("'${fields[1]}") or { panic(err) }]) or { panic(err) }
		b := vm.call(constructor, [vm.eval("'${fields[2]}") or { panic(err) }]) or { panic(err) }
		to_list := vm.lookup('enum-set->list') or { panic(err) }
		for i, name in ['enum-set-union', 'enum-set-intersection', 'enum-set-difference',
			'enum-set-complement'] {
			args := if i == 3 { [a] } else { [a, b] }
			result := vm.call(vm.lookup(name) or { panic(err) }, args) or { panic('${row}: ${err}') }
			actual := write(vm.call(to_list, [result]) or { panic(err) }) or { panic(err) }
			assert actual == fields[i + 3], '${size} ${name}: ${actual} != ${fields[i + 3]}'
		}
		assert write(vm.call(vm.lookup('enum-set-subset?') or { panic(err) }, [a, b]) or { panic(err) }) or { panic(err) } == fields[7]
		assert write(vm.call(to_list, [a]) or { panic(err) }) or { panic(err) } == fields[1]
		assert write(vm.call(to_list, [b]) or { panic(err) }) or { panic(err) } == fields[2]
		assert a.enumeration_pointer().high.len == if size == 0 { 0 } else { (size - 1) / 64 }
		count++
	}
	assert count == 81
}
