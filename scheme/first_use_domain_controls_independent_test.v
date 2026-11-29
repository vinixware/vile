module scheme

import arena

// Warm execution entry bookkeeping without initializing macro mark identity.
// Keep these separate from the original cold-VM controls, which catch a stale
// vm.active buffer even before the syntax-domain pointer is dereferenced.
fn test_independent_first_temporary_domain_with_only_active_buffer_warmed() {
	mut vm := new()
	assert (vm.eval('0') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 0
	assert vm.active.len == 0
	assert isnil(vm.owner.syntax_domain)
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval("(if (identifier? (car (generate-temporaries '(ignored)))) 42 0)") or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	temporary.pop()
	temporary.free()
	gc_collect()
	assert (vm.eval("(if (bound-identifier=? (car (generate-temporaries '(a))) (car (generate-temporaries '(b)))) 0 43)") or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
}

fn test_independent_first_legacy_domain_with_only_active_buffer_warmed() {
	mut vm := new()
	assert (vm.eval('0') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 0
	vm.eval('(define-syntax pass (syntax-rules () ((_ x) (+ x 1))))') or { panic(err.msg()) }
	assert vm.active.len == 0
	assert isnil(vm.owner.syntax_domain)
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval('(pass 41)') or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	temporary.pop()
	temporary.free()
	gc_collect()
	assert (vm.eval('(pass 42)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
	assert (vm.eval("(if (identifier? (car (generate-temporaries '(a)))) 44 0)") or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 44
}
