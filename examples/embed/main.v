module main

import scheme

fn host_double(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('host-double', args.len, 1, 1)!
	// Native procedures can call Scheme too, without converting values to text.
	plus := vm.lookup('+')!
	return vm.call(plus, [args[0], args[0]])
}

fn main() {
	mut vm := scheme.new()
	vm.register('host-double', host_double) or { panic(err) }
	vm.eval('(define (sum-to n) (let loop ((i n) (sum 0)) (if (= i 0) sum (loop (- i 1) (+ sum i)))))') or { panic(err) }
	sum_to := vm.lookup('sum-to') or { panic(err) }
	result := vm.call(sum_to, [scheme.integer(100)]) or { panic(err) }
	println(result.as_integer() or { panic(err) }) // 5050
	println(scheme.write(vm.eval('(host-double 21)') or { panic(err) }) or { panic(err) }) // 42
	println(scheme.write(vm.eval('(+ 1/2 1/3)') or { panic(err) }) or { panic(err) }) // 5/6
}
