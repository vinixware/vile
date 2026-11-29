module main

import arena
import context
import scheme
import time

// Text borrows the region until main copies it after this function pops it.
fn run_borrowed(region &arena.Arena, mut ctx context.Context) string {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { return err.msg() }
	value := vm.with_context(mut ctx, fn (mut vm scheme.VM) !scheme.Value {
		return vm.eval('(let loop () (loop))')
	}) or {
		if err is scheme.CancellationRequest { return err.msg() }
		return 'evaluation failed: ${err.msg()}'
	}
	return scheme.write(value) or { err.msg() }
}

fn main() {
	// Contexts, channels, and timer/cancel machinery belong to the host.
	// A standard timer goroutine may remain alive after cancel() returns.
	mut background := context.background()
	mut ctx, cancel := context.with_timeout(mut background, 20 * time.millisecond)
	defer { cancel() }
	mut region := arena.new()
	borrowed := run_borrowed(&region, mut ctx)
	text := borrowed.clone()
	region.free()
	println(text)
	unsafe { text.free() }
}
