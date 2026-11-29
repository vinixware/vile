module scheme

import arena

fn closed_port_require(ok bool, message string) {
	if !ok { panic(message) }
}

fn test_closing_memory_ports_needs_no_arena_storage() {
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	mut vm := new()
	input := vm.open_input_string('input') or { panic(err) }
	output := vm.open_output_string() or { panic(err) }
	before := storage.used()
	vm.close_input_port(input) or { panic(err) }
	vm.close_output_port(output) or { panic(err) }
	after := storage.used()
	if after != before { panic('closing ports allocated ${after - before} bytes') }
	closed_port_require(input.input_pointer().closed, 'input was not closed')
	closed_port_require(output.output_pointer().closed, 'output was not closed')
	vm.close_input_port(input) or { panic(err) }
	vm.close_output_port(output) or { panic(err) }
	closed_port_require(storage.used() == after, 'repeated close allocated storage')
}

fn test_closed_stub_interfaces_preserve_errors_and_type() {
	mut vm := new()
	input := vm.open_input_string('input') or { panic(err) }
	output := vm.open_output_string() or { panic(err) }
	vm.close_input_port(input) or { panic(err) }
	vm.close_output_port(output) or { panic(err) }
	closed_port_require(input.input_pointer().source is ClosedPort, 'closed reader type changed')
	closed_port_require(output.output_pointer().sink is ClosedPort, 'closed writer type changed')
	mut source := input.input_pointer().source
	mut sink := output.output_pointer().sink
	mut bytes := [u8(0)]
	if _ := source.read(mut bytes) {
		panic('closed reader succeeded')
	} else {
		closed_port_require(err.msg() == 'input port is closed', 'closed reader error changed')
	}
	if _ := sink.write(bytes) {
		panic('closed writer succeeded')
	} else {
		closed_port_require(err.msg() == 'output port is closed', 'closed writer error changed')
	}
}

fn closed_port_abandon_without_allocation(mut vm VM, storage &arena.Arena, operation PortIoOperation, target Value) {
	state := if target.tag == .input_output_port {
		vm.prepare_custom_combined_operation(operation, target, [target]) or { panic(err) }
	} else {
		vm.prepare_custom_port_operation(operation, target, [target]) or { panic(err) }
	}
	lease := state.lease
	lease.enter(42) or { panic(err) }
	before := storage.used()
	lease.release(42)
	after := storage.used()
	if after != before { panic('abandoning a port lease allocated ${after - before} bytes') }
	closed_port_require(isnil(lease.resource.active), 'lease stayed active')
	closed_port_require(lease.resource.active_context == 0, 'lease context stayed active')
	closed_port_require(lease.resource.closed, 'resource stayed open')
	if target.tag in [.input_port, .input_output_port] {
		closed_port_require(target.input_pointer().closed && !target.input_pointer().busy, 'input stayed open or busy')
		closed_port_require(target.input_pointer().source is ClosedPort, 'input retained its old reader')
	}
	if target.tag in [.output_port, .input_output_port] {
		closed_port_require(target.output_pointer().closed && !target.output_pointer().busy, 'output stayed open or busy')
		closed_port_require(target.output_pointer().sink is ClosedPort, 'output retained its old writer')
	}
	lease.release(42)
	closed_port_require(storage.used() == after, 'repeated abandonment allocated')
}

fn test_custom_close_abandonment_needs_no_arena_storage() {
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	mut vm := new()
	input := vm.eval('(make-custom-binary-input-port "input" (lambda (bv start count) 0) #f #f #f)') or { panic(err) }
	output := vm.eval('(make-custom-binary-output-port "output" (lambda (bv start count) count) #f #f #f)') or { panic(err) }
	duplex := vm.eval('(make-custom-binary-input/output-port "duplex" (lambda (bv start count) 0) (lambda (bv start count) count) #f #f #f)') or { panic(err) }
	closed_port_abandon_without_allocation(mut vm, &storage, .close_input, input)
	closed_port_abandon_without_allocation(mut vm, &storage, .close_output, output)
	closed_port_abandon_without_allocation(mut vm, &storage, .close_any, duplex)
}
