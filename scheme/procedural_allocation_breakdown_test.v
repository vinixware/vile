module scheme

import arena
import reader

fn test_diagnostic_procedural_allocation_breakdown() {
	mut vm := new()
	vm.eval('(define-syntax pass (lambda (stx) (syntax-case stx () ((_ e) (syntax e)))))') or { panic(err) }
	doc := reader.read_all('(pass 1)') or { panic(err) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	transformer := (vm.syntax.entries['pass'] or { panic('missing pass') }).transformer
	mut scratch := arena.new(chunk_size: 4096)
	scratch.push()
	mut origins := SyntaxInputOrigins{ storage: scratch }
	scratch.pop()
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	a := region.used()
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	b := region.used()
	input := builder.procedural_input(doc.forms[0], mut origins) or { panic(err) }
	c := region.used()
	output := vm.call(transformer.procedure, [input]) or { panic(err) }
	d := region.used()
	_ := builder.hydrate_procedural_output(output, (syntax_object_ref(input) or { panic(err) }).data, &origins, doc.forms[0]) or { panic(err) }
	e := region.used()
	assert context.globals.len >= 540
	assert (syntax_to_datum(output) or { panic(err) }).as_integer() or { panic(err) } == 1
	region.pop()
	println('context=${b - a} input=${c - b} call=${d - c} hydrate=${e - d}')
	scratch.free()
	region.free()
}
