module scheme

import math

fn test_native_floating_vile_syntax_matches_scheme_and_preserves_results() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval_alt('work := fn(x) { (x + 0.25) * 2.0 }')!
	vm.eval('(define(scheme-work x)(* (+ x 0.25) 2.0))')!
	args := [integer(5), real(-1.5), real(-0.0), real(math.f64_from_bits(1))]
	mut expected := []Value{}
	for arg in args { expected << vm.call(vm.lookup('scheme-work')!, [arg])! }
	vm.with_native_execution(fn [args, expected] (mut vm VM) !Value {
		for name in ['work', 'scheme-work'] {
			for i, arg in args {
				actual := vm.call(vm.lookup(name)!, [arg])!
				assert actual.tag == .real
				assert math.f64_bits(actual.floating()) == math.f64_bits(expected[i].floating())
			}
		}
		hits, deopts := vm.native_execution_stats()
		assert hits == u64(2 * args.len) && deopts == 0
		return unspecified()
	})!
}
