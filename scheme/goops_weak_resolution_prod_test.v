module scheme

fn test_weak_hook_resolution_rejects_nonprocedures_and_recovers_after_each_error() {
	mut vm := new()
	vm.eval('(define-class <weak-resolution-generic> (<generic>))
 (define g (make <weak-resolution-generic>))
 (add-method! g (method ((x <integer>)) (+ x 1)))') or { panic(err) }
	g := vm.lookup('g') or { panic(err) }
	original := vm.lookup('compute-applicable-methods') or { panic(err) }
	invalid := [boolean(false), boolean(true), integer(0), integer(-1), real(0.0), nil_value(),
		unspecified(), string_value('disabled')]
	for value in invalid {
		vm.define('compute-applicable-methods', value) or { panic(err) }
		for _ in 0 .. 2 {
			if _ := vm.call(g, [integer(41)]) {
				panic('nonprocedure applicability hook used a previous cached result')
			}
			if vm.active.len != 0 { panic('failed applicability hook retained an active machine') }
		}
		vm.define('compute-applicable-methods', original) or { panic(err) }
		result := vm.call(g, [integer(41)]) or { panic(err) }
		if (result.as_integer() or { panic(err) }) != 42 {
			panic('restored applicability hook did not recover after a nonprocedure')
		}
	}
}
