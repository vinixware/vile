module scheme

import arena

fn keyword_check(actual bool, message string) {
	if !actual { panic(message) }
}

fn keyword_eval_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_keyword_core_conversions_predicates_and_type_separation() {
	mut vm := new()
	actual := keyword_eval_text(mut vm, "(define k (symbol->keyword 'name))
	 (list (keyword? k) (symbol? k) (keyword? 'name) (keyword? 1)
	  (symbol? (keyword->symbol k)) (eq? (keyword->symbol k) 'name)
	  (eq? k 'name) (eqv? k 'name) (equal? k 'name)
	  (eq? k (symbol->keyword 'name)) (eqv? k (symbol->keyword 'name))
	  (equal? k (symbol->keyword 'name)))")
	keyword_check(actual == '(#t #f #f #f #t #t #f #f #f #t #t #t)', actual)
	keyword_check(sizeof(Value) == 16, 'keywords must preserve the Value layout')
}

fn test_keyword_names_own_host_bytes_and_accessor_returns_independent_storage() {
	mut bytes := 'Mixed\x00λ name'.bytes()
	borrowed := unsafe { tos(bytes.data, bytes.len) }
	value := keyword(borrowed) or { panic(err) }
	bytes[0] = `x`
	name := value.keyword_name() or { panic(err) }
	keyword_check(name == 'Mixed\x00λ name', 'host constructor must snapshot exact UTF-8 bytes')
	keyword_check(name.str != value.text().str, 'keyword_name must return an independent host string')
	keyword_check(value.kind() == .keyword, 'host constructor tag')
	keyword_check((keyword('') or { panic(err) }).keyword_name() or { panic(err) } == '', 'empty keyword')
	if _ := keyword([u8(0xff)].bytestr()) { panic('invalid UTF-8 keyword accepted') }
	if _ := integer(1).keyword_name() { panic('keyword_name accepted another type') }
}

fn test_keyword_retagging_retains_payload_and_allocates_nothing() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	name := symbol('|Exact Name|', fold_case: false) or { panic(err) }
	args := [name]
	first := symbol_to_keyword(mut vm, args) or { panic(err) }
	back_args := [first]
	before := region.used()
	for _ in 0 .. 10000 {
		forward := symbol_to_keyword(mut vm, args) or { panic(err) }
		back := keyword_to_symbol(mut vm, back_args) or { panic(err) }
		keyword_check(forward.pointer() == name.pointer(), 'conversion copied the name payload')
		keyword_check(back.pointer() == name.pointer(), 'reverse conversion copied the name payload')
	}
	keyword_check(region.used() == before, 'conversions allocated in a steady loop')
	keyword_check(region.owns(first.pointer()), 'keyword must retain the source arena allocation')
	region.pop()
	region.free()
}

fn test_keyword_name_is_independent_of_mutable_source_string() {
	mut vm := new()
	actual := keyword_eval_text(mut vm, '(define s (string-copy "name"))
	 (define k (symbol->keyword (string->symbol s)))
	 (string-set! s 0 #\\x)
	 (define out (string-copy (symbol->string (keyword->symbol k))))
	 (string-set! out 1 #\\z)
	 (list k (keyword->symbol k) s out)')
	keyword_check(actual == '(#:name name "xame" "nzme")', actual)
}

fn test_keyword_content_hashing_supports_identity_and_structural_tables() {
	mut vm := new()
	for constructor in ['make-eq-hashtable', 'make-eqv-hashtable',
		'(lambda () (make-hashtable equal-hash equal?))'] {
		actual := keyword_eval_text(mut vm, "(define h (${constructor}))
		 (hashtable-set! h (symbol->keyword (string->symbol (string-copy \"key\"))) 42)
		 (hashtable-set! h 'key 99)
		 (list (hashtable-size h) (hashtable-ref h (symbol->keyword 'key) #f)
		  (hashtable-ref h 'key #f) (hashtable-ref h (symbol->keyword 'different) #f))")
		keyword_check(actual == '(2 42 99 #f)', '${constructor}: ${actual}')
	}
	actual := keyword_eval_text(mut vm, '(define h (make-hashtable equal-hash equal?))
	 (define a (cons (symbol->keyword \'key) \'())) (set-cdr! a a)
	 (define b (cons (symbol->keyword (string->symbol (string-copy "key"))) \'())) (set-cdr! b b)
	 (hashtable-set! h a 73)
	 (list (equal? a b) (= (equal-hash a) (equal-hash b)) (hashtable-ref h b #f))')
	keyword_check(actual == '(#t #t 73)', actual)
}

fn test_keyword_type_and_arity_errors_leave_the_vm_usable() {
	mut vm := new()
	for source in ['(keyword?)', '(keyword? 1 2)', '(symbol->keyword)', '(symbol->keyword 1)',
		'(symbol->keyword "name")', "(symbol->keyword 'a 'b)", '(keyword->symbol)',
		"(keyword->symbol 'name)", '(keyword->symbol "name")',
		"(keyword->symbol (symbol->keyword 'a) 2)", "(symbol->keyword (symbol->keyword 'a))"] {
		if _ := vm.eval(source) { panic('accepted invalid call: ${source}') }
		keyword_check(keyword_eval_text(mut vm, '(+ 20 22)') == '42', 'VM poisoned by ${source}')
	}
}

fn test_keyword_binding_collection_uses_r7rs_imports_and_pristine_bindings() {
	mut vm := new()
	mut actual := keyword_eval_text(mut vm, "(define old symbol->keyword)
	 (set! symbol->keyword (lambda (x) #f))
	 (import (prefix (vile keywords) kw:))
	 (list (kw:keyword? (kw:symbol->keyword 'hello))
	  (eq? kw:symbol->keyword old) (kw:keyword->symbol (kw:symbol->keyword 'hello)))")
	keyword_check(actual == '(#t #t hello)', actual)
	actual = keyword_eval_text(mut vm, "(define-library (example keyword-alias)
	 (export convert test) (import (rename (vile keywords) (symbol->keyword convert) (keyword? test))))
	 (import (example keyword-alias)) (test (convert 'name))")
	keyword_check(actual == '#t', actual)
	other := vm.new_environment() or { panic(err) }
	value := vm.eval_alt_in("import(prefix((vile,keywords), kw:))\nkw:keyword?(kw:symbol->keyword('hello))", other) or { panic(err) }
	keyword_check(value.tag == .boolean && value.whole() == 1, 'alt library import/conversion')
}

fn test_keyword_values_are_vm_independent_and_survive_gc_in_containers() {
	mut source := new()
	value := source.eval("(symbol->keyword 'kept)") or { panic(err) }
	mut destination := new()
	destination.define('key', value) or { panic(err) }
	destination.eval('(define saved (vector key))') or { panic(err) }
	gc_collect()
	keyword_check(keyword_eval_text(mut destination, '(keyword->symbol (vector-ref saved 0))') == 'kept', 'cross-VM scalar')
	keyword_check(keyword_eval_text(mut destination, "(eq? key (symbol->keyword 'kept))") == '#t', 'cross-VM equality')
}

fn test_keyword_scalar_printing_and_partial_syntax_conversion() {
	for row in [['name', '#:name'], ['', '#:||'], ['123', '#:|123|'], ['space name', '#:|space name|'],
		['a\x00b', r'#:|a\x0;b|'], ['a|b\\c', r'#:|a\|b\x5c;c|'], ['λ', '#:|λ|'],
		['Exact', '#!no-fold-case #:Exact']] {
		value := keyword(row[0]) or { panic(err) }
		keyword_check(write(value) or { panic(err) } == row[1], 'write ${row[1]}')
		keyword_check(display(value) or { panic(err) } == row[1], 'display ${row[1]}')
	}
	mut vm := new()
	actual := keyword_eval_text(mut vm, "(define k (symbol->keyword 'name))
	 (list (eq? (datum->syntax (syntax anchor) k) k)
	  (eq? (syntax->datum k) k) (identifier? k)
	  (equal? (syntax->datum (cons k (list (syntax anchor)))) (list k 'anchor)))")
	keyword_check(actual == '(#t #t #f #t)', actual)
}
