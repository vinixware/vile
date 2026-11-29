module scheme

import os

fn sorting_indices(text string) []int {
	if text == '' { return []int{} }
	return text.split(',').map(it.int())
}

fn test_stable_sort_matches_independent_python_fixtures_for_lists_vectors_and_in_place_sorting() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/list_sort.tsv') or { panic(err) }
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 5 }) or { panic(err) }
	ascending := vm.eval('(lambda (a b) (< (car a) (car b)))') or { panic(err) }
	descending := vm.eval('(lambda (a b) (> (car a) (car b)))') or { panic(err) }
	mut count := 0
	for row in fixture.split_into_lines() {
		parts := row.split('\t')
		assert parts.len == 3
		keys := sorting_indices(parts[0])
		mut elements := []Value{len: keys.len}
		for i, key in keys { elements[i] = cons(integer(i64(key)), integer(i64(i))) }
		for direction, cmp in [ascending, descending] {
			expected := sorting_indices(parts[direction + 1])
			for name in ['list-sort', 'vector-sort', 'vector-sort!'] {
				input := if name == 'list-sort' { list(elements) } else { vector(elements) }
				result := vm.call(vm.lookup(name) or { panic(err) }, [cmp, input]) or { panic('${count} ${name}: ${err}') }
				actual := if name == 'list-sort' {
					result.list_items() or { panic(err) }
				} else if name == 'vector-sort' {
					result.vector_items() or { panic(err) }
				} else {
					input.vector_items() or { panic(err) }
				}
				assert actual.len == expected.len
				for i, index in expected {
					assert eqv(actual[i], elements[index]), '${count} ${name} ${direction} at ${i}'
				}
				if name != 'vector-sort!' {
					preserved := if name == 'list-sort' {
						input.list_items() or { panic(err) }
					} else {
						input.vector_items() or { panic(err) }
					}
					for i, old in preserved {
						assert eqv(old, elements[i])
					}
				}
			}
		}
		count++
	}
	assert count == 129
}
