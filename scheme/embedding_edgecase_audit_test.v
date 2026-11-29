module scheme

import arena
import reader

fn test_imported_record_auxiliary_matching_borrows_its_existing_binding_name() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .keyword, name: 'record-aux:fields' } }) or { panic(err.msg()) }
	id := code.syntax_symbol(name, 'fields', reader.no_node) or { panic(err.msg()) }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	// Populate the ordinary identifier cache before measuring this separate
	// auxiliary resolver; the source-keyword resolver has its own coverage.
	assert builder.record_auxiliary(id) or { panic(err.msg()) } == 'fields'
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		resolved := builder.record_auxiliary(id) or { panic(err.msg()) }
		assert resolved == 'fields'
	}
	assert region.used() == before
}

fn embedding_audit_graph_record(region &arena.Arena) (Value, Value, Value, Value) {
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.eval("(define data (cons #u8(65 206 187) '())) (set-cdr! data data)
  (eval (list 'define-library '(embedding graph) '(export graph) '(import (scheme base))
   (list 'begin (list 'define 'graph (list 'quote data)))) (interaction-environment))
  (import (embedding graph))") or { panic(err.msg()) }
	record := vm.eval(r'#!no-fold-case
  (define-record-type (Packet make-packet packet?)
   (fields (immutable |Data Bytes| packet-bytes)
           (immutable |λField| packet-graph)
           (immutable |\x0;Mode| packet-mode)))
  (make-packet (string->bytevector "Aλ" (make-transcoder (utf-8-codec) (eol-style none)))
   graph (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise)))') or { panic(err.msg()) }
	fields := record.record_fields() or { panic(err.msg()) }
	rtd := record.record_type() or { panic(err.msg()) }
	assert region.owns(record.pointer()) && region.owns(fields[1].pointer())
	assert fields[1].read_only
	assert eqv(fields[1], fields[1].pair_pointer().cdr)
	return fields[0], fields[1], fields[2], rtd
}

fn test_graph_records_and_transcoder_exports_survive_repeated_region_reuse() {
	mut region := arena.new()
	for _ in 0 .. 4 {
		bytes_value, graph, mode, rtd := embedding_audit_graph_record(&region)
		assert !region.is_current()
		bytes := bytes_value.bytevector_items() or { panic(err.msg()) }
		graph_text := write_shared(graph) or { panic(err.msg()) }
		names := rtd.record_field_names() or { panic(err.msg()) }
		type_name := rtd.record_type_name() or { panic(err.msg()) }
		region.reset()
		assert bytes == [u8(65), 206, 187]
		assert graph_text == '#0=(#u8(65 206 187) . #0#)'
		assert names == ['Data Bytes', 'λField', '\x00Mode']
		assert type_name == 'Packet'
		// The inline mode is the only retained Value. Use it with a fresh VM
		// after its source VM, code and record graph have all been destroyed.
		mut consumer := new()
		text := consumer.call(consumer.lookup('bytevector->string') or { panic(err.msg()) }, [
			bytevector(bytes),
			mode,
		]) or { panic(err.msg()) }
		assert text.as_string() or { panic(err.msg()) } == 'Aλ'
		unsafe {
			bytes.free()
			graph_text.free()
			names.free()
			type_name.free()
		}
	}
	region.free()
}

fn embedding_audit_reentrant_codec(mut vm VM, args []Value) !Value {
	check_arity('host-decode', args.len, 2, 2)!
	// A failed nested entry must discard only its own machine. The callback
	// can still use the original arguments and the parent's parameter extent.
	if _ := vm.eval('(bytevector-u32-set! target 1 4294967296 (endianness big))') {
		return error('expected nested range rejection')
	}
	assert vm.eval('(p)')!.whole() == 42
	assert vm.eval('(bytevector-u8-ref target 0)')!.whole() == 9
	gc_collect()
	return vm.call(vm.lookup('bytevector->string')!, args)
}

fn test_failed_native_reentry_preserves_record_protocol_arguments_and_dynamic_parameters() {
	mut vm := new()
	vm.register('host-decode', embedding_audit_reentrant_codec) or { panic(err.msg()) }
	vm.eval('(define p (make-parameter 0)) (define target #f)
  (set! target (make-bytevector 8 9))
  (define-record-type packet (fields text)
   (protocol (lambda (seed) (lambda (bytes codec) (seed (host-decode bytes codec))))))') or { panic(err.msg()) }
	result := vm.eval('(parameterize ((p 42))
  (packet-text (make-packet #u8(65 206 187)
   (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise)))))') or { panic(err.msg()) }
	assert result.as_string() or { panic(err.msg()) } == 'Aλ'
	assert vm.active.len == 0
	assert vm.eval('(p)') or { panic(err.msg()) }.whole() == 0
	assert vm.lookup('target') or { panic(err.msg()) }.bytevector_items() or { panic(err.msg()) } == [
		u8(9),
		9,
		9,
		9,
		9,
		9,
		9,
		9,
	]
	assert vm.eval('(+ 20 22)') or { panic(err.msg()) }.whole() == 42
}

fn test_continuation_replay_commits_new_decoded_record_fields_without_replaying_protocol_setup() {
	mut vm := new()
	vm.eval('(define saved #f) (define protocol-runs 0)
  (define-record-type packet (fields text)
   (protocol (lambda (seed)
    (set! protocol-runs (+ protocol-runs 1))
    (lambda (bytes)
     (seed (bytevector->string
      (call/cc (lambda (k) (set! saved k) bytes))
      (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))))))
  (define latest (make-packet #u8(65)))') or { panic(err.msg()) }
	first := vm.lookup('latest') or { panic(err.msg()) }
	for index, bytes in [[u8(206), 187], [u8(240), 159, 152, 128], [u8(66)]] {
		vm.call(vm.lookup('saved') or { panic(err.msg()) }, [bytevector(bytes)]) or { panic(err.msg()) }
		latest := vm.lookup('latest') or { panic(err.msg()) }
		assert !eqv(latest, first)
		assert eqv(latest.record_type() or { panic(err.msg()) }, first.record_type() or { panic(err.msg()) })
		fields := latest.record_fields() or { panic(err.msg()) }
		assert fields[0].as_string() or { panic(err.msg()) } == ['λ', '😀', 'B'][index]
		assert vm.lookup('protocol-runs') or { panic(err.msg()) }.whole() == 1
	}
	previous := vm.lookup('latest') or { panic(err.msg()) }
	if _ := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [bytevector([u8(255)])]) {
		assert false
	} else {
		assert err is EvalError, err.msg()
	}
	assert eqv(vm.lookup('latest') or { panic(err.msg()) }, previous)
	assert vm.active.len == 0
	vm.call(vm.lookup('saved') or { panic(err.msg()) }, [bytevector([u8(67)])]) or { panic(err.msg()) }
	assert vm.eval('(packet-text latest)') or { panic(err.msg()) }.as_string() or { panic(err.msg()) } == 'C'
	first_fields := first.record_fields() or { panic(err.msg()) }
	assert first_fields[0].as_string() or { panic(err.msg()) } == 'A'
	assert vm.lookup('protocol-runs') or { panic(err.msg()) }.whole() == 1
}

fn test_bytevector_copy_into_overlapping_distinct_headers_matches_a_source_snapshot() {
	// These private headers borrow portions of one live scanned allocation.
	// Public bytevector constructors continue to copy their host input buffers.
	for source_base in [0, 1, 2] {
		for target_base in [0, 1, 2] {
			for start in 0 .. 6 {
				for at in 0 .. 6 {
					count := int_min(5 - start, 5 - at)
					mut backing := [u8(10), 11, 12, 13, 14, 15, 16, 17]
					before := backing.clone()
					mut expected := before.clone()
					for i in 0 .. count {
						expected[target_base + at + i] = before[source_base + start + i]
					}
					source := payload_value(.bytevector, &Bytevector{ bytes: unsafe { backing[source_base..source_base + 5] } })
					target := payload_value(.bytevector, &Bytevector{ bytes: unsafe { backing[target_base..target_base + 5] } })
					bytevector_call(.bytevector_copy_into, [target, integer(at), source,
						integer(start), integer(start + count)], 'bytevector-copy!') or { panic(err.msg()) }
					assert backing == expected
					unchanged := backing.clone()
					if _ := bytevector_call(.bytevector_copy_into, [target, integer(5), source,
						integer(0), integer(1)], 'bytevector-copy!') {
						assert false
					}
					assert backing == unchanged
				}
			}
		}
	}
}

fn test_nul_leading_record_shorthand_names_are_accessible_through_public_host_lookup() {
	mut vm := new()
	vm.eval(r'(define-record-type |\x0;p| (fields (mutable x)))
  (define value (make-\x0;p 42))') or { panic(err.msg()) }
	value := vm.lookup('value') or { panic(err.msg()) }
	predicate := vm.lookup(r'|\x0;p?|') or { panic(err.msg()) }
	getter := vm.lookup(r'|\x0;p-x|') or { panic(err.msg()) }
	setter := vm.lookup(r'|\x0;p-x-set!|') or { panic(err.msg()) }
	assert vm.call(predicate, [value]) or { panic(err.msg()) }.is_true()
	assert vm.call(getter, [value]) or { panic(err.msg()) }.whole() == 42
	vm.call(setter, [value, integer(43)]) or { panic(err.msg()) }
	assert vm.eval(r'(|\x0;p-x| value)') or { panic(err.msg()) }.whole() == 43
}

fn test_nul_record_shorthand_names_keep_use_site_and_private_macro_contexts() {
	for source in [
		r'(define-syntax declare (syntax-rules () ((_ name)
   (define-record-type name (fields (mutable x))))))
   (declare |\x0;p|) (define v (make-\x0;p 20))
   (|\x0;p-x-set!| v 42) (list (|\x0;p?| v) (|\x0;p-x| v))',
		r'(define-syntax declare (syntax-rules () ((_ name)
   (define-record-type name (fields (mutable x))))))
   (let () (declare |\x0;p|) (define v (make-\x0;p 20))
    (|\x0;p-x-set!| v 42) (list (|\x0;p?| v) (|\x0;p-x| v)))',
		r'(define-syntax private (syntax-rules () ((_ out)
   (begin (define-record-type |\x0;hidden| (fields x))
    (define (out x) (list (|\x0;hidden?| (make-\x0;hidden x))
     (|\x0;hidden-x| (make-\x0;hidden x))))))))
   (private one) (private two) (list (car (one 20)) (+ (cadr (one 20)) (cadr (two 22))))',
		r'(define-record-type |\x0;source/p| (fields x))
   (define v (make-\x0;source/p 42))
   (list (|\x0;source/p?| v) (|\x0;source/p-x| v))',
	] {
		mut vm := new()
		value := vm.eval(source) or { panic(err.msg()) }
		assert write(value) or { panic(err.msg()) } == '(#t 42)'
	}
	mut alternate := new()
	value := alternate.eval_alt(r'define-record-type(|\x0;p|,fields(mutable(x)))
  v:=make-\x0;p(20)
  |\x0;p-x-set!|(v,42)
  list(|\x0;p?|(v),|\x0;p-x|(v))') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t 42)'
}
