module scheme

import arena
import reader

fn test_record_source_keywords_use_decoded_spelling_and_occurrence_case() {
	for spelling, expected in {
		'define-record-type':                  true
		'DEFINE-RECORD-TYPE':                  true
		'|define-record-type|':                true
		r'\x64;efine-record-type':             true
		'#!no-fold-case DEFINE-RECORD-TYPE':   false
		'#!no-fold-case define-record-type':   true
		'#!no-fold-case |DEFINE-RECORD-TYPE|': false
		'define-record-types':                 false
	} {
		mut code := &Code{ doc: reader.read_all(spelling) or { panic(err.msg()) } }
		id := code.doc.forms[0]
		assert code.record_source_keyword(id, 'define-record-type') or { panic(err.msg()) } == expected, spelling
		mut region := arena.new()
		region.push()
		before := region.used()
		for _ in 0 .. 1001 {
			assert code.record_source_keyword(id, 'define-record-type') or { panic(err.msg()) } == expected
		}
		assert region.used() == before
		assert code.names.len == 0
		region.pop()
		region.free()
	}
}

fn test_cyclic_quoted_record_shaped_data_does_not_run_uid_scanning_forever() {
	mut vm := new()
	value := vm.eval('(define-syntax keep (syntax-rules () ((_ datum) (quote datum))))
  (begin (define data (keep #1=(define-record-type t . #1#))))
  (eq? data (cddr data))') or { panic(err.msg()) }
	assert value.is_true()
	assert vm.active.len == 0
}

fn test_generated_record_auxiliary_keyword_matching_borrows_the_existing_name() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .keyword, name: 'record-aux:nongenerative' } }) or { panic(err.msg()) }
	id := code.syntax_symbol(name, 'nongenerative', reader.no_node) or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	before := region.used()
	for _ in 0 .. 1001 {
		assert code.record_source_keyword(id, 'nongenerative') or { panic(err.msg()) }
		assert !(code.record_source_keyword(id, 'fields') or { panic(err.msg()) })
	}
	assert region.used() == before
	region.pop()
	region.free()
}

fn test_escaped_record_auxiliaries_preserve_anonymous_uid_on_staged_replay() {
	mut vm := new()
	first := vm.eval(r'(define saved #f) (call/cc (lambda (k) (set! saved k) 0))
  (begin (begin (|define-record-type| packet (\x6e;ongenerative) (fields bytes))))
  (record-type-descriptor packet)') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		gc_collect()
		resumed := vm.eval('(saved 0)') or { panic(err.msg()) }
		assert eqv(first, resumed)
	}
}

fn test_records_bytevector_literals_and_transcoders_share_both_frontends() {
	for alternate in [false, true] {
		mut vm := new()
		source := if alternate {
			'define-record-type(packet,fields(bytes))\np:=make-packet(#u8(65,206,187))\nbytevector->string(packet-bytes(p),make-transcoder(utf-8-codec(),eol-style(none),error-handling-mode(raise)))'
		} else {
			'(define-record-type packet (fields bytes))
   (define p (make-packet #u8(65 206 187)))
   (bytevector->string (packet-bytes p)
    (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise)))'
		}
		value := if alternate {
			vm.eval_alt(source) or { panic(err.msg()) }
		} else {
			vm.eval(source) or { panic(err.msg()) }
		}
		assert value.as_string() or { panic(err.msg()) } == 'Aλ'
	}
}
