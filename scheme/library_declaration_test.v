module scheme

import reader

fn parsed_library_declaration(source string) &LibraryDeclaration {
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	return b.library_declaration(code.nodes(code.doc.forms[0]) or { panic(err) }) or { panic('${source}: ${err}') }
}

fn test_library_declarations_collect_imports_and_exports_separately_from_ordered_bodies() {
	declaration := parsed_library_declaration('(define-library (EXAMPLE state 1)
	 (export value (rename next! advance))
	 (begin (define value 40))
	 (import (only (scheme base) define set! +))
	 (begin (define (next!) (set! value (+ value 1)) value))
	 (import (prefix (example helpers) h-))
	 (export next!))')
	assert declaration.name.display == '(example state 1)'
	assert declaration.imports.len == 2
	assert declaration.imports[0].library.display == '(scheme base)'
	assert declaration.imports[1].transforms[0].prefix == 'h-'
	assert declaration.exports.map(it.internal) == ['value', 'next!', 'next!']
	assert declaration.exports.map(it.external) == ['value', 'advance', 'next!']
	assert declaration.forms.len == 2
	mut code := declaration.code
	assert write(code.datum(declaration.forms[0]) or { panic(err) }) or { panic(err) } == '(define value 40)'
	assert write(code.datum(declaration.forms[1]) or { panic(err) }) or { panic(err) } == '(define (next!) (set! value (+ value 1)) value)'
	assert isnil(code.compiler_vm) && isnil(code.known_globals)
}

fn test_empty_library_bodies_imports_and_exports_are_well_defined() {
	for source in ['(define-library (example))', '(define-library (example) (export) (import) (begin))'] {
		declaration := parsed_library_declaration(source)
		assert declaration.forms.len == 0 && declaration.imports.len == 0 && declaration.exports.len == 0
	}
}

fn test_library_declaration_parser_rejects_invalid_names_clauses_and_export_specs() {
	for source in ['(define-library)', '(define-library ())', '(define-library (example) ())',
		'(define-library (example) (nonsense))', '(define-library (example) (42 x))',
		'(define-library (example) (export 42))', '(define-library (example) (export (foo x y)))',
		'(define-library (example) (export (rename x)))',
		'(define-library (example) (export (rename x y z)))',
		'(define-library (example) (export (rename 1 x)))',
		'(define-library (example) (export (rename x 1)))', '(define-library (example) (begin . rest))',
		'(define-library (example) (import (only (example) 42)))'] {
		code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		mut b := Builder{ code: code, function: &Function{ code: code } }
		if _ := b.library_declaration(code.nodes(code.doc.forms[0]) or { panic(err) }) {
			assert false, source
		}
	}
}

fn test_generated_library_bodies_own_their_expansion_subtrees_after_parent_compilation_finishes() {
	mut vm := new()
	vm.eval('(define-syntax library-maker (syntax-rules () ((_ public)
	 (define-library (example generated) (export public)
	  (begin (define private 42) (define (public) private))))))') or { panic(err) }
	mut code := vm.new_code(reader.read_all('(library-maker answer)') or { panic(err) }, vm.next_context(), unsafe { nil }, 'library.scm')
	mut b := Builder{ code: code, function: &Function{ code: code } }
	root := b.expand_syntax_head(code.doc.forms[0]) or { panic(err) }
	declaration := b.library_declaration(code.nodes(root) or { panic(err) }) or { panic(err) }
	assert declaration.exports[0].internal == 'answer'
	assert declaration.exports[0].external == 'answer'
	assert declaration.code.source_path == 'library.scm'
	assert !isnil(declaration.code.generated)
	b.finish_program()
	assert code.generated.nodes.len == 0
	assert declaration.code.generated.nodes.len > 0
	gc_collect()
	mut body_code := declaration.code
	assert write(body_code.datum(declaration.forms[0]) or { panic(err) }) or { panic(err) } == '(define private 42)'
	assert write(body_code.datum(declaration.forms[1]) or { panic(err) }) or { panic(err) } == '(define (answer) private)'
}
