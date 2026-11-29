module main

import arena
import scheme

// Only this host-owned result escapes the region. A Value, VM, or IError may
// contain pointers into it; copying their containers would not copy that graph.
enum ResultKind {
	value
	failure
	exit_request
}

struct HostResult {
	kind      ResultKind
	text      string
	status    i64
	emergency bool
}

// With -gc none, VM and formatter allocations use the caller's region.
// The defer pops it on both the value and error paths, before export_result
// clones text into the allocator that was active in the host.
fn evaluate_borrowed(region &arena.Arena, source string) HostResult {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new()
	value := vm.eval(source) or { return borrowed_failure(err) }
	text := scheme.write(value) or { return borrowed_failure(err) }
	return HostResult{ text: text }
}

fn borrowed_failure(err IError) HostResult {
	if err is scheme.ExitRequest {
		return HostResult{ kind: .exit_request, text: err.msg(), status: err.status, emergency: err.emergency }
	}
	return HostResult{ kind: .failure, text: err.msg() }
}

// Call only after evaluate_borrowed has popped its arena, and before reset/free.
// In a nested arena this clone belongs to the enclosing region, not forever.
fn export_result(borrowed HostResult) HostResult {
	return HostResult{ ...borrowed, text: borrowed.text.clone() }
}

fn evaluate(region &arena.Arena, source string) HostResult {
	return export_result(evaluate_borrowed(region, source))
}

fn main() {
	mut region := arena.new()
	defer { region.free() }
	for source in ['(list "hello" (+ 20 22))', '(car 3)', '(exit 7)'] {
		result := evaluate(&region, source)
		region.reset()
		// The output is still valid after reset. Release each exported string
		// explicitly in a long-running -gc none host.
		match result.kind {
			.value { print('value: ') }
			.failure { print('failure: ') }
			.exit_request { print('exit_request: ') }
		}
		println(result.text)
		unsafe { result.text.free() }
	}
}
