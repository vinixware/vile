module main

import arena
import scheme

struct Outcome {
	text    string
	limited bool
	used    i64
	limit   i64
}

// Value and IError stay in this region. Only borrowed text and scalar fields
// return; main copies the text after this helper's defer restores the host.
fn evaluate_borrowed(region &arena.Arena) Outcome {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 4 }) or { return Outcome{ text: err.msg() } }
	// This is absolute used(), including VM setup and controller allocations.
	limit := i64(region.used()) + 128 * 1024
	value := vm.with_arena_usage_limit(region, limit, fn (mut vm scheme.VM) !scheme.Value {
		return vm.eval('(let loop ((n 0)) (cons n n) (loop (+ n 1)))')
	}) or {
		if err is scheme.ArenaUsageLimitRequest {
			return Outcome{ text: err.msg(), limited: true, used: err.used, limit: err.limit }
		}
		return Outcome{ text: err.msg() }
	}
	return Outcome{ text: scheme.write(value) or { err.msg() } }
}

fn main() {
	mut region := arena.new()
	borrowed := evaluate_borrowed(&region)
	owned := Outcome{ ...borrowed, text: borrowed.text.clone() }
	region.free()
	println(owned.text)
	unsafe { owned.text.free() }
}
