module main

import scheme

fn main() {
	$if !gcboehm ? {
		panic('Boehm GC required')
	}
	for name in ['vector-sort', 'list-sort', 'filter', 'fold-left'] {
		mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { panic(err) }
		operation := vm.lookup(name) or { panic(err) }
		callback := vm.eval(if name.ends_with('sort') {
			'<'
		} else if name == 'filter' {
			'(lambda (x) #t)'
		} else {
			'+'
		}) or { panic(err) }
		for length in [0, 1, 32, 1024, 4096] {
			mut items := []scheme.Value{len: length}
			for i in 0 .. length { items[i] = scheme.integer(i64(length - i)) }
			input := if name == 'vector-sort' { scheme.vector(items) } else { scheme.list(items) }
			args := if name == 'fold-left' {
				[callback, scheme.integer(0), input]
			} else {
				[callback, input]
			}
			vm.call(operation, args) or { panic(err) }
			gc_collect()
			before := gc_heap_usage().total_bytes
			result := vm.call(operation, args) or { panic(err) }
			allocated := gc_heap_usage().total_bytes - before
			if name == 'fold-left' {
				if result.as_integer() or { panic(err) } != i64(length * (length + 1) / 2) {
					panic('invalid fold result')
				}
			} else {
				values := if name == 'vector-sort' {
					result.vector_items() or { panic(err) }
				} else {
					result.list_items() or { panic(err) }
				}
				if values.len != length { panic('invalid result length') }
				if name.ends_with('sort') && length > 0 {
					if values[0].as_integer() or { panic(err) } != 1 || values.last().as_integer() or { panic(err) } != i64(length) {
						panic('invalid sort result')
					}
				}
			}
			println('${name} ${length} ${allocated}')
		}
	}
}
