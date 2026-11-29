import scheme

fn double(mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('double', args.len, 1, 1)!
	n := args[0].as_integer()!
	return scheme.integer(n * 2)
}

fn main() {
	mut vm := scheme.new()
	vm.register('double', double)!

	result := vm.eval_alt('double(21)')!
	println(result.as_integer()!)
}
