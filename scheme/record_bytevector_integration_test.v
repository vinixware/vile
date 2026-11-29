module scheme

import arena

fn integrated_encoded_record(mut vm VM) !Value {
	return vm.call(vm.lookup('make-packet')!, [vm.lookup('payload')!])
}

fn test_record_bytevector_protocols_share_arena_controls_and_restore_execution() {
	for numeric in [false, true] {
		mut region := arena.new()
		region.push()
		mut vm := new()
		source := if numeric {
			'(define payload (make-bytevector 8192 255))
    (define-record-type packet(fields number)
     (protocol(lambda(p)(lambda(bytes)(p(bytevector-uint-ref bytes 0(endianness big)(bytevector-length bytes)))))))'
		} else {
			'(define payload(make-string 32768 (integer->char 65)))
    (define-record-type packet(fields bytes)
     (protocol(lambda(p)(lambda(text)(p(string->utf32 text(endianness little)))))))'
		}
		vm.eval(source) or { panic(err.msg()) }
		before := i64(region.used())
		limit := before + 4096
		if _ := vm.with_arena_usage_limit(&region, limit, integrated_encoded_record) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest, err.msg()
			if err is ArenaUsageLimitRequest {
				assert err.limit == limit
				assert err.used - before >= if numeric { 8192 } else { 131072 }
			}
		}
		assert vm.active.len == 0 && isnil(vm.system.evaluation)
		result := integrated_encoded_record(mut vm) or { panic(err.msg()) }
		assert result.tag == .record
		fields := result.record_fields() or { panic(err.msg()) }
		if numeric {
			assert fields[0].tag == .big_integer
			assert vm.eval('(bytevector-u8-ref payload 0)') or { panic(err.msg()) }.whole() == 255
		} else {
			assert fields[0].bytevector_items() or { panic(err.msg()) }.len == 131072
			decoded := vm.call(vm.lookup('utf32->string') or { panic(err.msg()) }, [
				fields[0],
				text_value(.symbol, 'little'),
			]) or { panic(err.msg()) }
			assert decoded.as_string() or { panic(err.msg()) } == 'A'.repeat(32768)
		}
		assert vm.eval('(+ 20 22)') or { panic(err.msg()) }.whole() == 42
		region.pop()
		region.free()
	}
}

fn test_record_and_endianness_syntax_keep_definition_context_and_both_frontends() {
	mut vm := new()
	result := vm.eval('(define-syntax packet-builder(syntax-rules() ((_ getter)
  (begin (define-record-type hidden(fields bytes))
   (define(getter value)
    (let((bytes(make-bytevector 8)))
     (bytevector-u64-set! bytes 0 value(endianness big))
     (let((p(make-hidden bytes)))
      (bytevector-u64-ref(hidden-bytes p)0(endianness big)))))))))
  (define(run value)(let((endianness +)(fields 1)(big 2))
   (let()(packet-builder get)(get value))))
  (run 18446744073709551615)') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '18446744073709551615'
	alternate := vm.eval_alt('define-record-type(packet,fields(bytes))
p:=make-packet(string->utf16("Aλ😀",endianness(little)))
utf16->string(packet-bytes(p),endianness(little))') or { panic(err.msg()) }
	assert alternate.as_string() or { panic(err.msg()) } == 'Aλ😀'
}

fn test_record_and_bytevector_libraries_keep_pristine_imports_and_renamed_syntax() {
	mut vm := new()
	record_factory := vm.lookup('record-constructor') or { panic(err.msg()) }
	reader := vm.lookup('bytevector-u64-ref') or { panic(err.msg()) }
	vm.define('record-constructor', integer(0)) or { panic(err.msg()) }
	vm.define('bytevector-u64-ref', integer(0)) or { panic(err.msg()) }
	result := vm.eval('(import(prefix(rnrs records syntactic)r:)
  (prefix(rnrs records procedural)p:)(prefix(rnrs bytevectors)b:)
  (rename(only(vile bytevectors)endianness)(endianness order)))
  (r:define-record-type packet(r:fields bytes))
  (define bytes(make-bytevector 8))
  (b:bytevector-u64-set! bytes 0 18446744073709551615(order big))
  (define p((p:record-constructor(r:record-constructor-descriptor packet))bytes))
  (b:bytevector-u64-ref(packet-bytes p)0(order big))') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '18446744073709551615'
	assert eqv(vm.lookup('p:record-constructor') or { panic(err.msg()) }, record_factory)
	assert eqv(vm.lookup('b:bytevector-u64-ref') or { panic(err.msg()) }, reader)
}

fn test_record_held_encoded_fields_and_host_snapshots_survive_their_owning_region() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	record := vm.eval('(define-record-type packet(fields bytes))
  (make-packet(string->utf32 "Aλ😀"(endianness little)))') or { panic(err.msg()) }
	fields := record.record_fields() or { panic(err.msg()) }
	decoded := vm.call(vm.lookup('utf32->string') or { panic(err.msg()) }, [fields[0],
		text_value(.symbol, 'little')]) or { panic(err.msg()) }
	rtd := record.record_type() or { panic(err.msg()) }
	assert region.owns(record.pointer()) && region.owns(fields[0].pointer())
	region.pop()
	bytes := fields[0].bytevector_items() or { panic(err.msg()) }
	text := decoded.as_string() or { panic(err.msg()) }
	names := rtd.record_field_names() or { panic(err.msg()) }
	region.free()
	assert text == 'Aλ😀' && bytes == [u8(65), 0, 0, 0, 0xbb, 3, 0, 0, 0, 0xf6, 1, 0]
	assert names == ['bytes']
	unsafe {
		bytes.free()
		text.free()
		names.free()
	}
}
