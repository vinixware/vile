module scheme

import arena

// Keep this cold-cache check in its own executable.
fn testsuite_begin() {
	assert isnil(goops_protocol_cache.program)
}

fn test_first_protocol_compilation_outlives_an_arena_owned_vm() {
	mut temporary := arena.new()
	temporary.push()
	mut first := new()
	assert first.goops.deferred && !first.goops.protocols_ready
	assert isnil(goops_protocol_cache.program)
	_ := first.lookup('class-of')!
	assert first.goops.protocols_ready && !first.goops.deferred
	program := goops_protocol_cache.program
	assert !isnil(program) && !temporary.owns(program)
	assert !temporary.owns(program.code.doc.forms.data)
	assert !temporary.owns(program.code.doc.arena.source_text().str)
	temporary.pop()
	temporary.free()
	gc_collect()
	mut second := new()
	assert second.goops.deferred
	assert second.eval('(class-name (class-of 1))')!.text() == '<integer>'
}
