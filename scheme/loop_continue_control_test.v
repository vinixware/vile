module scheme

import reader

fn test_continue_winding_landing_and_saved_after_callbacks_replay_immutable_destinations() {
	mut vm := new()
	vm.eval('(define after-k #f) (define steps (list)) (define path (list))
 (define (before) (set! path (cons 1 path)))
 (define (after) (set! path (cons 2 path))
   (call/cc (lambda (k) (if after-k #f (set! after-k k)) #f)))') or { panic(err.msg()) }
	source := '(do ((i 0 (begin (set! steps (cons (+ i 1) steps)) (+ i 1))))
 ((= i 3) (reverse steps)) (continue) missing)'
	mut code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	context := vm.next_context()
	mut machine := &Machine{ context: context, logical_context: context, function: compile_program(code, code.doc.forms) }
	vm.active << machine
	mut injected := false
	for _ in 0 .. 1000 {
		instruction := machine.function.instructions[machine.ip]
		machine.ip++
		machine.origin = instruction.origin
		if instruction.op == .loop_continue {
			// The public syntaxes prohibit jumping across a procedure boundary.
			// Inject an enclosing host/control extent at the actual opcode to
			// exercise its general winder path and a real Scheme after callback.
			machine.wind = &WindFrame{
				depth:  1
				before: vm.lookup('before') or { panic(err.msg()) }
				after:  vm.lookup('after') or { panic(err.msg()) }
			}
			machine.execute(mut vm, instruction) or { panic(err.msg()) }
			injected = true
			break
		}
		machine.execute(mut vm, instruction) or { panic(err.msg()) }
	}
	assert injected
	first := machine.run(mut vm) or { panic(err.msg()) }
	vm.leave_context()
	assert write(first) or { panic(err.msg()) } == '(1 2 3)'
	for index, arguments in [[]Value{}, [integer(42)], [integer(20), integer(22)]] {
		gc_collect()
		result := vm.call(vm.lookup('after-k') or { panic(err.msg()) }, arguments) or { panic(err.msg()) }
		expected := ['(1 2 3 1 2 3)', '(1 2 3 1 2 3 1 2 3)', '(1 2 3 1 2 3 1 2 3 1 2 3)'][index]
		assert write(result) or { panic(err.msg()) } == expected
		assert vm.active.len == 0
	}
	assert write(vm.eval('path') or { panic(err.msg()) }) or { panic(err.msg()) } == '(2)'
	assert write(first) or { panic(err.msg()) } == '(1 2 3)'
}
