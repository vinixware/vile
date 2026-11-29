module scheme

import arena

// Independent tests against frozen io-work27; no compilation/execution here.
fn review_memory_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn review_memory_pair(mut vm VM, constructor string, args []Value) (Value, Value) {
	packet := vm.call(vm.lookup(constructor) or { panic(err.msg()) }, args) or { panic(err.msg()) }
	assert packet.tag == .multiple
	items := packet.as_values()
	assert items.len == 2
	assert items[0].tag == .output_port && items[1].tag == .procedure
	return items[0], items[1]
}

fn review_memory_put(mut vm VM, port Value, text string) {
	vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [port, string_value(text)]) or { panic(err.msg()) }
}

fn review_memory_clean(vm &VM) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
}

fn test_review_memory_binary_extractors_are_independent_and_reset_sparse_position() {
	mut vm := new()
	a, take_a := review_memory_pair(mut vm, 'open-bytevector-output-port', [])
	b, take_b := review_memory_pair(mut vm, 'open-bytevector-output-port', [boolean(false)])
	vm.write_bytevector(a, bytevector([u8(1), 2, 3]), 0, 3) or { panic(err.msg()) }
	vm.write_u8(b, 8) or { panic(err.msg()) }
	vm.set_port_position(a, integer(99)) or { panic(err.msg()) }
	first := vm.call(take_a, []) or { panic(err.msg()) }
	assert first.bytevector_pointer().bytes == [u8(1), 2, 3]
	assert (vm.port_position(a) or { panic(err.msg()) }).whole() == 0
	assert (vm.port_position(b) or { panic(err.msg()) }).whole() == 1
	assert (vm.call(take_b, []) or { panic(err.msg()) }).bytevector_pointer().bytes == [u8(8)]
	first.bytevector_pointer().bytes[0] = 77
	vm.write_u8(a, 4) or { panic(err.msg()) }
	assert (vm.call(take_a, []) or { panic(err.msg()) }).bytevector_pointer().bytes == [u8(4)]
	assert first.bytevector_pointer().bytes == [u8(77), 2, 3]
	vm.close_output_port(a) or { panic(err.msg()) }
	vm.close_output_port(b) or { panic(err.msg()) }
	assert (vm.call(take_a, []) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 0
	review_memory_clean(vm)
}

fn test_review_memory_text_extractor_returns_entire_overwritten_extent_and_resets_character_cursor() {
	mut vm := new()
	port, take := review_memory_pair(mut vm, 'open-string-output-port', [])
	start := vm.port_position(port) or { panic(err.msg()) }
	review_memory_put(mut vm, port, 'a')
	one := vm.port_position(port) or { panic(err.msg()) }
	review_memory_put(mut vm, port, 'λ😀z')
	vm.set_port_position(port, one) or { panic(err.msg()) }
	review_memory_put(mut vm, port, 'Ω')
	first := vm.call(take, []) or { panic(err.msg()) }
	assert first.as_string() or { panic(err.msg()) } == 'aΩ😀z'
	vm.set_port_position(port, start) or { panic(err.msg()) }
	review_memory_put(mut vm, port, '\x00€')
	second := vm.call(take, []) or { panic(err.msg()) }
	assert second.as_string() or { panic(err.msg()) } == '\x00€'
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == ''
	vm.define('first', first) or { panic(err.msg()) }
	vm.eval('(string-set! first 0 #\\Q)') or { panic(err.msg()) }
	assert second.as_string() or { panic(err.msg()) } == '\x00€'
	review_memory_put(mut vm, port, 'after')
	vm.close_output_port(port) or { panic(err.msg()) }
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'after'
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == ''
}

fn test_review_memory_transcoded_extractor_restarts_accumulation_without_restarting_utf16_bom_policy() {
	mut vm := new()
	options := transcoder_value(.utf16, .crnel, .raise)
	port, take := review_memory_pair(mut vm, 'open-bytevector-output-port', [options])
	review_memory_put(mut vm, port, '😀\n')
	first := vm.call(take, []) or { panic(err.msg()) }
	assert first.bytevector_pointer().bytes == [u8(0xd8), 0x3d, 0xde, 0, 0, 13, 0, 0x85]
	assert (vm.call(take, []) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 0
	review_memory_put(mut vm, port, 'A\x00')
	vm.close_output_port(port) or { panic(err.msg()) }
	assert (vm.call(take, []) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(0),
		65,
		0,
		0,
	]
	assert eqv(vm.port_transcoder(port) or { panic(err.msg()) }, options)
	assert first.bytevector_pointer().bytes == [u8(0xd8), 0x3d, 0xde, 0, 0, 13, 0, 0x85]
}

fn test_review_memory_extractor_wrong_arity_foreign_and_busy_failures_do_not_clear_buffer() {
	mut vm := new()
	mut foreign := new()
	port, take := review_memory_pair(mut vm, 'open-string-output-port', [])
	review_memory_put(mut vm, port, 'retained')
	if _ := vm.call(take, [integer(1)]) {
		assert false
	}
	if _ := foreign.call(take, []) {
		assert false
	}
	port.output_pointer().busy = true
	if _ := vm.call(take, []) {
		assert false
	}
	port.output_pointer().busy = false
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'retained'
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == ''
	review_memory_clean(vm)
	review_memory_clean(foreign)
}

fn test_review_memory_constructor_multiple_values_container_is_independent_and_extractors_survive_gc() {
	mut vm := new()
	packet := vm.call(vm.lookup('open-string-output-port') or { panic(err.msg()) }, []) or { panic(err.msg()) }
	mut exposed := packet.as_values()
	port, take := exposed[0], exposed[1]
	exposed[0] = integer(0)
	exposed[1] = boolean(false)
	fresh := packet.as_values()
	assert eqv(fresh[0], port) && eqv(fresh[1], take)
	review_memory_put(mut vm, port, 'λ😀')
	gc_collect()
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'λ😀'
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_review_memory_input_snapshot_aliases_eof_peeks_and_trivia_are_character_based() {
	mut vm := new()
	assert review_memory_text(mut vm, '
 (define data (bytevector 65 0 66))
 (define p (open-bytevector-input-port data #f))
 (bytevector-u8-set! data 0 90)
 (list (port-eof? p) (port-position p) (get-u8 p) (port-eof? p)
       (lookahead-u8 p) (port-position p) (get-u8 p) (get-u8 p)
       (port-eof? p) (port-eof? p))') == '(#f 0 65 #f 0 1 0 66 #t #t)'
	input := vm.call(vm.lookup('open-string-input-port') or { panic(err.msg()) }, [string_value('; trivia only')]) or { panic(err.msg()) }
	eofp := vm.lookup('port-eof?') or { panic(err.msg()) }
	assert !(vm.call(eofp, [input]) or { panic(err.msg()) }).is_true()
	assert (vm.peek_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `;`
	assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	assert (vm.call(eofp, [input]) or { panic(err.msg()) }).is_true()
	vm.close_input_port(input) or { panic(err.msg()) }
	if _ := vm.call(eofp, [input]) {
		assert false
	}
}

fn test_review_memory_collectors_ignore_zero_many_and_native_callback_result_values() {
	mut vm := new()
	assert review_memory_text(mut vm, '
 (list
  (call-with-string-output-port (lambda (p) (put-string p "zero") (values)))
  (call-with-string-output-port (lambda (p) (put-string p "many") (values 1 2 3)))
  (call-with-bytevector-output-port (lambda (p) (put-u8 p 0) (values)) #f)
  (call-with-bytevector-output-port (case-lambda ((p) (put-u8 p 255) (values 7 8)))))') == '("zero" "many" #u8(0) #u8(255))'
	vm.register('memory-native-values', fn (mut inner VM, args []Value) !Value {
		inner.call(inner.lookup('put-string')!, [args[0], string_value('native')])!
		return values([integer(1), integer(2), integer(3)])
	}) or { panic(err.msg()) }
	result := vm.call(vm.lookup('call-with-string-output-port') or { panic(err.msg()) }, [vm.lookup('memory-native-values') or { panic(err.msg()) }]) or { panic(err.msg()) }
	assert result.as_string() or { panic(err.msg()) } == 'native'
	review_memory_clean(vm)
}

fn test_review_memory_collector_manual_close_and_callback_dynamic_wind_after_are_collected() {
	mut vm := new()
	assert review_memory_text(mut vm, '
 (define held #f)
 (define result
  (call-with-string-output-port
   (lambda (p)
    (set! held p)
    (dynamic-wind
     (lambda () (put-string p "A"))
     (lambda () (put-string p "B") (values 1 2))
     (lambda () (put-string p "C")))
    (close-port p)
    (values))))
 (list result (output-port-open? held) (get-output-string held))') == '("ABC" #f "ABC")'
	assert review_memory_text(mut vm, '
 (call-with-bytevector-output-port
  (lambda (p) (put-string p "Ω") (close-port p) (values 1 2))
  (make-transcoder (utf-16-codec) (eol-style none) (error-handling-mode raise)))') == '#u8(3 169)'
}

fn test_review_memory_collector_escape_multishot_zero_many_values_and_snapshot_independence() {
	mut vm := new()
	assert review_memory_text(mut vm, '
 (define saved #f) (define held #f)
 (call/cc
  (lambda (escape)
   (call-with-string-output-port
    (lambda (p)
     (set! held p)
     (put-string p "A")
     (call/cc (lambda (k) (set! saved k) (escape 17)))))))') == '17'
	assert review_memory_text(mut vm, '(output-port-open? held)') == '#t'
	vm.eval('(put-string held "B")') or { panic(err.msg()) }
	first := vm.eval('(saved)') or { panic(err.msg()) }
	assert first.as_string() or { panic(err.msg()) } == 'AB'
	assert review_memory_text(mut vm, '(output-port-open? held)') == '#f'
	vm.define('first', first) or { panic(err.msg()) }
	vm.eval('(string-set! first 0 #\\Q)') or { panic(err.msg()) }
	gc_collect()
	assert review_memory_text(mut vm, '(saved 1 2 3)') == '"AB"'
	assert first.as_string() or { panic(err.msg()) } == 'QB'
	assert review_memory_text(mut vm, '(get-output-string held)') == '"AB"'
	review_memory_clean(vm)
}

fn test_review_memory_collector_continuation_captured_before_write_cannot_reopen_closed_port() {
	mut vm := new()
	assert review_memory_text(mut vm, '
 (define saved #f) (define held #f)
 (call-with-string-output-port
  (lambda (p)
   (set! held p)
   (call/cc (lambda (k) (set! saved k) #f))
   (put-string p "once")))') == '"once"'
	if _ := vm.eval('(saved #f)') {
		assert false
	}
	assert review_memory_text(mut vm, '(list (output-port-open? held) (get-output-string held))') == '(#f "once")'
	review_memory_clean(vm)
	assert review_memory_text(mut vm, '(call-with-string-output-port (lambda (p) (put-string p "ok")))') == '"ok"'
}

fn test_review_memory_collector_caught_reentrant_host_failure_preserves_outer_extent_and_parameter() {
	mut vm := new()
	vm.register('memory-catch-inner', fn (mut inner VM, args []Value) !Value {
		collector := inner.lookup('call-with-string-output-port')!
		if _ := inner.call(collector, [args[0]]) { return failure('inner collector should fail') }
		inner.call(inner.lookup('put-string')!, [args[1], string_value('host')])!
		return integer(11)
	}) or { panic(err.msg()) }
	assert review_memory_text(mut vm, '
 (define original (current-output-port))
 (define inner-held #f) (define outer-held #f)
 (define answer
  (call-with-string-output-port
   (lambda (p)
    (set! outer-held p)
    (parameterize ((current-output-port p))
     (display "A")
     (memory-catch-inner
      (lambda (q) (set! inner-held q) (put-string q "inner") (car 1)) p)
     (display "B")))))
 (list answer (output-port-open? inner-held) (get-output-string inner-held)
       (output-port-open? outer-held) (eq? (current-output-port) original))') == '("AhostB" #f "inner" #f #t)'
	review_memory_clean(vm)
}

fn test_review_memory_collector_native_continuation_transfer_skips_later_body_and_preserves_port() {
	mut vm := new()
	vm.register('memory-host-transfer', fn (mut inner VM, args []Value) !Value {
		return inner.call(args[0], [args[1]])
	}) or { panic(err.msg()) }
	assert review_memory_text(mut vm, "
 (define held #f)
 (call/cc (lambda (escape)
  (call-with-bytevector-output-port
   (lambda (p)
    (set! held p) (put-u8 p 42)
    (memory-host-transfer escape 99)
    (error 'unreachable)))))") == '99'
	assert review_memory_text(mut vm, '(list (output-port-open? held) (get-output-bytevector held))') == '(#t #u8(42))'
	vm.eval('(close-port held)') or { panic(err.msg()) }
	review_memory_clean(vm)
}

fn test_review_memory_collectors_reject_foreign_callbacks_bad_options_and_recover_without_extent_leaks() {
	mut vm := new()
	mut foreign := new()
	foreign_callback := foreign.eval('(lambda (p) (values))') or { panic(err.msg()) }
	collector := vm.lookup('call-with-bytevector-output-port') or { panic(err.msg()) }
	if _ := vm.call(collector, [foreign_callback]) {
		assert false
	}
	for source in ['(call-with-string-output-port)', '(call-with-string-output-port 42)',
		'(call-with-string-output-port (lambda (p) #f) #f)',
		'(call-with-bytevector-output-port (lambda (p) #f) #t)',
		'(call-with-bytevector-output-port (lambda (p) #f) (utf-8-codec))',
		'(call-with-bytevector-output-port (lambda (p) #f) #f #f)',
		'(open-bytevector-input-port #u8() #f #f)', '(open-string-input-port)',
		'(open-bytevector-output-port 0)', '(open-string-output-port #f)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		review_memory_clean(vm)
	}
	assert review_memory_text(mut vm, '(call-with-bytevector-output-port (lambda (p) (put-u8 p 7)))') == '#u8(7)'
}

fn test_review_memory_pristine_unversioned_imports_and_renamed_constructor_extractor() {
	mut vm := new()
	names := ['open-bytevector-input-port', 'open-string-input-port', 'open-bytevector-output-port',
		'open-string-output-port', 'port-eof?', 'call-with-bytevector-output-port',
		'call-with-string-output-port']
	mut original := []Value{}
	for name in names {
		original << vm.lookup(name) or { panic(err.msg()) }
		vm.define(name, integer(0)) or { panic(err.msg()) }
	}
	vm.eval('(import (prefix (vile io ports) v:) (prefix (rnrs io ports) r:))') or { panic(err.msg()) }
	for index, name in names {
		assert eqv(original[index], vm.lookup('v:' + name) or { panic(err.msg()) })
		assert eqv(original[index], vm.lookup('r:' + name) or { panic(err.msg()) })
	}
	assert review_memory_text(mut vm, '
 (import (rename (only (rnrs io ports) open-string-output-port) (open-string-output-port make-output)))
 (call-with-values make-output
  (lambda (p take)
   (put-string p "alias") (close-port p) (list (take) (take))))') == '("alias" "")'
}

fn review_memory_native_text(mut vm VM, args []Value) !Value {
	vm.call(vm.lookup('put-string')!, [args[0], string_value('borrowed')])!
	return values([integer(1), integer(2)])
}

fn test_review_memory_cold_bridges_and_collectors_do_not_retain_freed_borrowed_arena() {
	mut vm := new()
	vm.register('memory-borrowed-body', review_memory_native_text) or { panic(err.msg()) }
	callback := vm.lookup('memory-borrowed-body') or { panic(err.msg()) }
	for name in ['open-string-output-port', 'open-bytevector-output-port'] {
		for _ in 0 .. 2 {
			mut region := arena.new(chunk_size: 1048576)
			region.push()
			port, take := review_memory_pair(mut vm, name, [])
			if name == 'open-string-output-port' {
				review_memory_put(mut vm, port, 'scope')
				assert (vm.call(take, []) or { panic(err.msg()) }).text() == 'scope'
			} else {
				vm.write_u8(port, 42) or { panic(err.msg()) }
				assert (vm.call(take, []) or { panic(err.msg()) }).bytevector_pointer().bytes == [u8(42)]
			}
			vm.close_output_port(port) or { panic(err.msg()) }
			review_memory_clean(vm)
			region.pop()
			region.free()
		}
	}
	for _ in 0 .. 2 {
		mut region := arena.new(chunk_size: 1048576)
		region.push()
		result := vm.call(vm.lookup('call-with-string-output-port') or { panic(err.msg()) }, [callback]) or { panic(err.msg()) }
		assert result.as_string() or { panic(err.msg()) } == 'borrowed'
		review_memory_clean(vm)
		region.pop()
		region.free()
	}
	gc_collect()
	result := vm.call(vm.lookup('call-with-string-output-port') or { panic(err.msg()) }, [callback]) or { panic(err.msg()) }
	assert result.as_string() or { panic(err.msg()) } == 'borrowed'
	review_memory_clean(vm)
}

fn test_review_memory_outer_port_extraction_inside_child_arena_leaves_port_valid_after_child_free() {
	mut vm := new()
	port, take := review_memory_pair(mut vm, 'open-string-output-port', [])
	review_memory_put(mut vm, port, 'persistent capacity')
	mut region := arena.new()
	region.push()
	result := vm.call(take, []) or { panic(err.msg()) }
	assert result.as_string() or { panic(err.msg()) } == 'persistent capacity'
	assert region.owns(result.string_pointer())
	region.pop()
	region.free()
	gc_collect()
	review_memory_put(mut vm, port, 'λ')
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'λ'
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_review_memory_transferred_string_storage_has_nul_terminator_and_character_length_at_growth_edges() {
	mut vm := new()
	for count in [0, 1, 21, 22, 63, 64, 65, 127, 128, 4095, 4096, 4097] {
		port, take := review_memory_pair(mut vm, 'open-string-output-port', [])
		original := '\x00λ'.repeat(count)
		review_memory_put(mut vm, port, original)
		value := vm.call(take, []) or { panic(err.msg()) }
		actual := value.as_string() or { panic(err.msg()) }
		assert actual == original
		assert value.string_pointer().length == count * 2
		// Exported V strings must own the usual accessible trailing NUL byte.
		assert unsafe { actual.str[actual.len] } == 0
		review_memory_put(mut vm, port, 'fresh')
		assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'fresh'
		assert value.as_string() or { panic(err.msg()) } == original
		vm.close_output_port(port) or { panic(err.msg()) }
	}
}

fn test_review_memory_text_positions_past_extracted_content_error_without_extending_or_clearing() {
	mut vm := new()
	port, take := review_memory_pair(mut vm, 'open-string-output-port', [])
	review_memory_put(mut vm, port, 'λ😀')
	end := vm.port_position(port) or { panic(err.msg()) }
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'λ😀'
	mut rejected := false
	vm.set_port_position(port, end) or { rejected = true }
	assert rejected
	review_memory_put(mut vm, port, 'A')
	rejected = false
	vm.set_port_position(port, end) or { rejected = true }
	assert rejected
	assert (vm.call(take, []) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'A'
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_review_memory_port_eof_foreign_busy_and_wrong_direction_failures_preserve_cursor() {
	mut vm := new()
	mut foreign := new()
	input := vm.call(vm.lookup('open-string-input-port') or { panic(err.msg()) }, [string_value('\x00λ')]) or { panic(err.msg()) }
	eofp := vm.lookup('port-eof?') or { panic(err.msg()) }
	if _ := foreign.call(foreign.lookup('port-eof?') or { panic(err.msg()) }, [input]) {
		assert false
	}
	input.input_pointer().busy = true
	if _ := vm.call(eofp, [input]) {
		assert false
	}
	input.input_pointer().busy = false
	assert !(vm.call(eofp, [input]) or { panic(err.msg()) }).is_true()
	assert (vm.peek_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == rune(0)
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == rune(0)
	assert !(vm.call(eofp, [input]) or { panic(err.msg()) }).is_true()
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	assert (vm.call(eofp, [input]) or { panic(err.msg()) }).is_true()
	output := vm.open_output_string() or { panic(err.msg()) }
	if _ := vm.call(eofp, [output]) {
		assert false
	}
	review_memory_put(mut vm, output, 'ok')
	assert (vm.get_output_string(output) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'ok'
	vm.close_input_port(input) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
}
