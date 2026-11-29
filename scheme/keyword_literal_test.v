module scheme

import io

fn keyword_literal_require(ok bool, message string) {
	if !ok { panic(message) }
}

fn keyword_literal_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_keyword_literals_self_evaluate_quote_and_pass_between_frontends() {
	mut vm := new()
	for row in [
		['#:name', '#:name'],
		["'#:name", '#:name'],
		["(list #:name #:NAME (symbol->keyword 'name))", '(#:name #:name #:name)'],
		['#(#:name #:other)', '#(#:name #:other)'],
		['(let ((k #:name)) (list `(,k #:other) `#(,k #:other)))',
			'((#:name #:other) #(#:name #:other))'],
		["(eval (symbol->keyword 'name) (interaction-environment))", '#:name'],
		["(list (eq? #:name 'name) (eq? #:name (symbol->keyword 'name)))", '(#f #t)'],
	] {
		actual := keyword_literal_text(mut vm, row[0])
		keyword_literal_require(actual == row[1], '${row[0]}: ${actual}')
	}
	value := vm.eval_alt('k := #:name\n[keyword?(k), keyword->symbol(k), #:||, #:|123|]') or { panic(err) }
	keyword_literal_require(write(value) or { panic(err) } == '#(#t name #:|| #:|123|)', 'alt literal arguments and evaluated array')
	keyword_literal_require(keyword_literal_text(mut vm, '(eq? k #:name)') == '#t', 'shared dialect values')
}

fn test_keyword_literals_preserve_names_through_runtime_and_arena_writers() {
	mut vm := new()
	for name in ['', '123', 'name', 'Exact', 'space name', 'λ', 'ΣTRASSE', 'a\x00b', 'a|b\\c',
		'a\nb', '#:x', '#t', '.', '+', '...'] {
		value := keyword(name) or { panic(err) }
		for printed in [write(value) or { panic(err) }, display(value) or { panic(err) }] {
			actual := vm.eval(printed) or { panic('${printed}: ${err}') }
			keyword_literal_require(eqv(value, actual), 'runtime keyword roundtrip ${printed}')
			input := vm.open_input_string(printed) or { panic(err) }
			keyword_literal_require(eqv(value, vm.read(input) or { panic('port ${printed}: ${err}') }), 'port keyword roundtrip ${printed}')
		}
	}
	input := vm.eval("'(#!no-fold-case #:Exact #:|Space Name| lower)") or { panic(err) }
	printed := write(input) or { panic(err) }
	port := vm.open_input_string(printed) or { panic(err) }
	keyword_literal_require(equal(input, vm.read(port) or { panic(err) }), 'mixed container directive state')
}

fn test_keyword_literals_are_atomic_in_syntax_rules_case_templates_and_macro_results() {
	mut vm := new()
	mut actual := keyword_literal_text(mut vm, "(define-syntax key-match
	 (syntax-rules () ((_ #:name x) (list #:name x)) ((_ other x) #f)))
	 (list (key-match #:name 42) (key-match #:other 42)
	  (syntax-case (symbol->keyword 'name) () (#:name #t) (_ #f))
	  (syntax-case (symbol->keyword 'other) () (#:name #t) (_ #f)))")
	keyword_literal_require(actual == '((#:name 42) #f #t #f)', actual)
	actual = keyword_literal_text(mut vm, "(define-syntax returned-key (lambda (stx) (symbol->keyword 'name)))
	 (define-syntax literal-key (lambda (stx) (syntax #:name)))
	 (define-syntax echo-key (lambda (stx) (syntax-case stx () ((_ k) (syntax k)))))
	 (list (returned-key) (literal-key) (echo-key #:name)
	  (keyword? (syntax->datum (syntax #:name))) (identifier? (syntax #:name)))")
	keyword_literal_require(actual == '(#:name #:name #:name #t #f)', actual)
	actual = keyword_literal_text(mut vm, '(define-syntax key-vector (syntax-rules () ((_ x ...) #(#:name x ...))))
	 (key-vector 1 2 3)')
	keyword_literal_require(actual == '#(#:name 1 2 3)', actual)
}

fn test_keyword_literals_survive_library_staging_imports_and_shared_graphs() {
	mut vm := new()
	mut actual := keyword_literal_text(mut vm, '(define-library (example keys)
	 (export value make-key) (import (vile base))
	 (begin (define value #:value) (define (make-key) #:key)))
	 (import (example keys)) (list value (make-key))')
	keyword_literal_require(actual == '(#:value #:key)', actual)
	actual = keyword_literal_text(mut vm, "(define data '#1=(#:key #2=#:name #2# . #1#))
	 (list (eq? (cadr data) (caddr data)) (keyword? (car data)) (eq? data (cdddr data)))")
	keyword_literal_require(actual == '(#t #t #t)', actual)
}

@[heap]
struct KeywordChunkSource {
	text  []u8
	chunk int
	split int = -1
mut:
	position int
}

fn (mut source KeywordChunkSource) read(mut target []u8) !int {
	if source.position == source.text.len { return io.Eof{} }
	mut count := int_min(target.len, int_min(source.chunk, source.text.len - source.position))
	if source.position < source.split { count = int_min(count, source.split - source.position) }
	unsafe { vmemcpy(target.data, &u8(source.text.data) + source.position, count) }
	source.position += count
	return count
}

const keyword_stream_rows = [
	['#:name ', 'name'],
	['#: name ', 'name'],
	['#:|space name| ', 'space name'],
	['#:|| ', ''],
	[r'#:|123| ', '123'],
	[r'#:|a\x0;b| ', 'a\x00b'],
	['#:ΣTRASSE ', 'σtrasse'],
	['#:#;12 name ', 'name'],
	['#:#;#;a b name ', 'name'],
	['#:#| λ #| nested |# comment |# name ', 'name'],
	['#:; comment\n name ', 'name'],
	['#:#!no-fold-case Mixed ', 'Mixed'],
	['#;#:ignored #:kept ', 'kept'],
	['#1=#:name ', 'name'],
]!

fn keyword_stream_result(mut vm VM, input Value, name string, context string) {
	value := vm.read(input) or { panic('${context}: ${err}') }
	keyword_literal_require(value.kind() == .keyword, '${context}: wrong kind ${value.kind()}')
	keyword_literal_require(value.keyword_name() or { panic(err) } == name, '${context}: wrong keyword name')
	next := vm.read(input) or { panic('${context}: following datum: ${err}') }
	keyword_literal_require(next.as_integer() or { panic(err) } == 91, '${context}: swallowed following datum')
	keyword_literal_require(vm.read(input) or { panic(err) }.kind() == .eof, '${context}: trailing EOF')
}

fn test_keyword_native_ports_handle_every_byte_split_without_merging_the_next_datum() {
	mut vm := new()
	for row in keyword_stream_rows {
		text := row[0] + '91 '
		for split in 1 .. text.len {
			mut source := &KeywordChunkSource{ text: text.bytes(), chunk: 4096, split: split }
			input := vm.input_port(source, read_size: 19) or { panic(err) }
			keyword_stream_result(mut vm, input, row[1], '${row[0]} split${split}')
		}
		for chunk in [1, 2, 3, 7, 16, 17] {
			mut source := &KeywordChunkSource{ text: text.bytes(), chunk: chunk }
			input := vm.input_port(source, read_size: 19) or { panic(err) }
			keyword_stream_result(mut vm, input, row[1], '${row[0]} chunk${chunk}')
		}
	}
}

fn test_keyword_custom_text_and_attached_utf8_ports_preserve_frame_boundaries() {
	mut vm := new()
	vm.eval('(define (keyword-text-source text stride)
	 (let ((i 0)) (make-custom-textual-input-port "keywords"
	  (lambda (b s n) (let ((k (min stride n (- (string-length text) i))))
	   (string-copy! b s text i (+ i k)) (set! i (+ i k)) k)) #f #f #f)))
	 (define (keyword-binary-source text stride)
	 (let ((i 0) (bytes (string->utf8 text)))
	  (transcoded-port (make-custom-binary-input-port "keywords"
	   (lambda (b s n) (let ((k (min stride n (- (bytevector-length bytes) i))))
	    (bytevector-copy! b s bytes i (+ i k)) (set! i (+ i k)) k)) #f #f #f)
	   (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise)))))') or { panic(err) }
	for factory in ['keyword-text-source', 'keyword-binary-source'] {
		make := vm.lookup(factory) or { panic(err) }
		for row in keyword_stream_rows {
			for stride in [1, 2, 7] {
				input := vm.call(make, [string_value(row[0] + '91 '), integer(stride)]) or { panic(err) }
				keyword_stream_result(mut vm, input, row[1], '${factory} ${row[0]} stride${stride}')
				keyword_literal_require(!input.input_pointer().busy, 'custom reader stayed busy')
			}
		}
	}
}

fn test_keyword_streams_reject_malformed_or_unfinished_prefixes() {
	mut vm := new()
	for text in ['#:', '#:#;ignored', '#:123 ', "#:'foo ", '#:#1=name ', '#;#:123 kept '] {
		mut source := &KeywordChunkSource{ text: text.bytes(), chunk: 1 }
		input := vm.input_port(source, read_size: 3) or { panic(err) }
		if _ := vm.read(input) { panic('accepted malformed keyword ${text}') }
	}
}
