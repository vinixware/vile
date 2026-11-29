module scheme

import arena
import math.big
import os

fn test_big_integer_arithmetic_matches_independent_signed_boundary_oracles() {
	mut vm := new()
	fixture := os.read_file(os.join_path(os.dir(@FILE), 'testdata', 'big_integer_arithmetic.tsv'))!
	mut checked := 0
	for line in fixture.split_into_lines()[2..] {
		if line == '' { continue }
		row := line.split('\t')
		assert row.len == 5
		a := vm.eval(row[1])!
		b := vm.eval(row[2])!
		before_a, before_b := write(a)!, write(b)!
		result := match row[0] {
			'+' { numeric_add(a, b)! }
			'-' { numeric_subtract(a, b)! }
			'*' { numeric_multiply(a, b)! }
			else { panic('unknown fixture operation') }
		}
		assert write(result)! == row[3], line
		assert result.tag == if row[4] == 'integer' { Kind.integer } else { Kind.big_integer }, line
		assert write(a)! == before_a && write(b)! == before_b, line
		checked++
	}
	assert checked == 555
}

fn big_integer_arithmetic_owned_results() ![]Value {
	mut inputs := arena.new()
	defer { inputs.free() }
	inputs.push()
	a := integer_from_big(big.integer_from_string('340282366920938463463374607431768211459')!)
	b := integer_from_big(big.integer_from_string('340282366920938463463374607431768211451')!)
	inputs.pop()
	// Results live in the outer allocator and must not borrow the inputs' limbs.
	return [numeric_add(a, b)!, numeric_subtract(a, b)!, numeric_multiply(a, b)!,
		numeric_add(a, integer(7))!, numeric_subtract(integer(7), a)!, numeric_multiply(a, integer(2))!]
}

fn test_big_integer_arithmetic_results_outlive_released_operand_arena() {
	values := big_integer_arithmetic_owned_results()!
	gc_collect()
	expected := ['680564733841876926926749214863536422910', '8',
		'115792089237316195423570985008687907852589419931798687112530834793049593217009',
		'340282366920938463463374607431768211466', '-340282366920938463463374607431768211452',
		'680564733841876926926749214863536422918']
	for i, value in values { assert write(value)! == expected[i] }
}

fn test_big_integer_arithmetic_keeps_fraction_division_complex_and_type_boundaries() {
	mut vm := new()
	for source, expected in {
		'(/ 340282366920938463463374607431768211456 3)': '340282366920938463463374607431768211456/3'
		'(+ 340282366920938463463374607431768211456 1/3)': '1020847100762815390390123822295304634369/3'
		'(- 1/3 340282366920938463463374607431768211456)': '-1020847100762815390390123822295304634367/3'
		'(* 340282366920938463463374607431768211456 3/2)': '510423550381407695195061911147652317184'
		'(/ 340282366920938463463374607431768211456 -340282366920938463463374607431768211456)': '-1'
		'(+ 340282366920938463463374607431768211456+1i 340282366920938463463374607431768211456)': '680564733841876926926749214863536422912+1i'
	} { assert write(vm.eval(source)!)! == expected, source }
	for source in ['(+ 340282366920938463463374607431768211456 "bad")',
		'(* "bad" 340282366920938463463374607431768211456)',
		'(/ 340282366920938463463374607431768211456 0)'] {
		if _ := vm.eval(source) { assert false, source }
		else { assert err is EvalError }
	}
}

fn test_big_integer_arithmetic_vile_frontend_preserves_promoted_and_demoted_results() {
	mut vm := new()
	assert write(vm.eval_alt('n:=9223372036854775808\n(n + 7) * 2')!)! == '18446744073709551630'
	assert vm.eval_alt('n - 9223372036854775807')!.whole() == 1
	assert vm.eval_alt('n * -2')!.tag == .big_integer
	assert write(vm.eval_alt('n * -2')!)! == '-18446744073709551616'
	assert write(vm.eval_alt('n / 3')!)! == '9223372036854775808/3'
}
