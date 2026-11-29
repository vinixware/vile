module scheme

import arena
import math.complex

fn test_complex_public_constructors_and_parts_snapshot_both_boxed_components() {
	for small in [false, true] {
		mut source := arena.new()
		source.push()
		mut vm := new()
		re := vm.eval(if small { '3/7' } else { '18446744073709551617/18446744073709551619' }) or { panic(err) }
		im := vm.eval(if small { '-5/11' } else { '-18446744073709551621/18446744073709551623' }) or { panic(err) }
		source.pop()
		mut target := arena.new()
		target.push()
		owned := complex_value(re, im) or { panic(err) }
		collapsed := complex_value(re, integer(0)) or { panic(err) }
		target.pop()
		source.free()
		assert owned.tag == .exact_complex
		assert write(collapsed) or { panic(err) } == if small {
			'3/7'
		} else {
			'18446744073709551617/18446744073709551619'
		}
		x, y := owned.as_complex_parts() or { panic(err) }
		cx, cy := collapsed.as_complex_parts() or { panic(err) }
		target.free()
		assert write(x) or { panic(err) } == if small {
			'3/7'
		} else {
			'18446744073709551617/18446744073709551619'
		}
		assert write(y) or { panic(err) } == if small {
			'-5/11'
		} else {
			'-18446744073709551621/18446744073709551623'
		}
		assert eqv(x, cx) && cy.tag == .integer && cy.whole() == 0
		mut another := new()
		another.define('owned-real', x) or { panic(err) }
		assert eqv(another.eval('owned-real') or { panic(err) }, x)
		gc_collect()
		assert write(y) or { panic(err) }.contains('/')
	}
	if _ := complex_value(integer(1), string_value('bad')) {
		assert false
	} else {
		assert err is EvalError
	}
	if _, _ := string_value('bad').as_complex_parts() {
		assert false
	} else {
		assert err is EvalError
	}
}

fn complex_region_text(region &arena.Arena) !string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	return write(vm.eval('(list (/ 1/2+3/4i 5/6-7/8i) (sqrt -18446744073709551616) (sin 1+2i))')!)
}

fn test_complex_gc_free_regions_export_text_and_reuse_bounded_storage() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	mut retained := ''
	mut warmed := i64(0)
	for index in 0 .. 24 {
		borrowed := complex_region_text(&region) or { panic(err) }
		text := borrowed.clone()
		if index == 0 {
			retained = text
		} else {
			assert text == retained
			unsafe { text.free() }
		}
		if index == 1 { warmed = i64(region.capacity()) }
		if index > 1 {
			assert i64(region.capacity()) == warmed
		}
		region.reset()
		assert region.used() == 0
	}
	region.free()
	assert retained.contains('4294967296i')
	unsafe { retained.free() }
}

fn test_unboxed_complex_libm_and_regular_division_allocate_no_arena_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	z := complex.complex(1, 2)
	w := complex.complex(3, -4)
	before := region.used()
	for _ in 0 .. 200 {
		assert complex_libm(5, z, complex.Complex{}).im > 0
		assert principal_complex_root(z).re > 0
		assert scaled_complex_divide(z, w) or { panic(err) }.im > 0
	}
	assert region.used() == before
	region.pop()
}
