module scheme

import arena

fn get_put_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_get_put_binary_port_first_arguments_ranges_and_eof() {
	mut vm := new()
	assert get_put_text(mut vm, '(define p (open-input-bytevector #u8(10 20 30 40 50)))
	 (define b (make-bytevector 5 99))
	 (list (lookahead-u8 p) (get-u8 p) (get-bytevector-n p 2)
	       (get-bytevector-n! p b 1 3) b (eof-object? (get-u8 p)))') == '(10 10 #u8(20 30) 2 #u8(99 40 50 99 99) #t)'
	assert get_put_text(mut vm, '(define out (open-output-bytevector))
	 (put-u8 out 255) (put-bytevector out #u8(1 2 3 4) 1 2)
	 (put-bytevector out #u8(5 6 7) 2) (put-bytevector out #u8(8))
	 (get-output-bytevector out)') == '#u8(255 2 3 7 8)'
	assert get_put_text(mut vm, '(let ((p (open-input-bytevector #u8())))
	 (list (get-bytevector-n p 0) (get-bytevector-n! p (make-bytevector 1) 1 0)
	       (eof-object? (get-bytevector-some p)) (eof-object? (get-bytevector-all p))))') == '(#u8() 0 #t #t)'
}

@[heap]
struct GetPutChunkReader {
	bytes []u8
mut:
	position     int
	calls        int
	reject_extra bool
}

fn (mut source GetPutChunkReader) read(mut bytes []u8) !int {
	if source.reject_extra && source.calls > 0 { return failure('unexpected extra read') }
	source.calls++
	count := int_min(int_min(2, bytes.len), source.bytes.len - source.position)
	for i in 0 .. count { bytes[i] = source.bytes[source.position + i] }
	source.position += count
	return count
}

fn test_get_bytevector_some_returns_one_available_chunk_without_refilling() {
	mut vm := new()
	mut reader := &GetPutChunkReader{ bytes: [u8(10), 20, 30, 40], reject_extra: true }
	port := vm.input_port(reader, binary: true, read_size: 32) or { panic(err.msg()) }
	first := vm.read_bytevector_some(port) or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '#u8(10 20)'
	assert reader.calls == 1
	reader.reject_extra = false
	assert (vm.peek_u8(port) or { panic(err.msg()) }).whole() == 30
	second := vm.read_bytevector_some(port) or { panic(err.msg()) }
	assert write(second) or { panic(err.msg()) } == '#u8(30 40)'
	assert reader.calls == 2
	assert (vm.read_bytevector_some(port) or { panic(err.msg()) }).tag == .eof
	assert write(first) or { panic(err.msg()) } == '#u8(10 20)'
}

fn test_get_all_binary_and_text_streams_handle_short_reads_and_partial_utf8() {
	mut vm := new()
	mut reader := &GetPutChunkReader{ bytes: [u8(0), 1, 255, 2, 3] }
	port := vm.input_port(reader, binary: true, read_size: 32) or { panic(err.msg()) }
	vm.define('p', port) or { panic(err.msg()) }
	assert get_put_text(mut vm, '(get-bytevector-all p)') == '#u8(0 1 255 2 3)'
	assert get_put_text(mut vm, '(eof-object? (get-bytevector-all p))') == '#t'
	mut text_reader := &GetPutChunkReader{ bytes: 'λ😀X'.bytes() }
	text := vm.input_port(text_reader, read_size: 3) or { panic(err.msg()) }
	vm.define('text-in', text) or { panic(err.msg()) }
	assert get_put_text(mut vm, '(list (char->integer (lookahead-char text-in))
	 (char->integer (get-char text-in)) (get-string-n text-in 1)
	 (get-string-all text-in) (eof-object? (get-string-all text-in)))') == '(955 955 "😀" "X" #t)'
	assert get_put_text(mut vm, '(get-string-n (open-input-string "") 0)') == '""'
}

fn test_get_line_stops_at_lf_and_preserves_other_scalars_without_a_transcoder() {
	mut vm := new()
	vm.define('lines', string_value('A\rB\u0085C\u2028D\n\nE')) or { panic(err.msg()) }
	assert get_put_text(mut vm, '(define p (open-input-string lines))
	 (list (equal? (get-line p) (substring lines 0 7))
	       (get-line p) (get-line p) (eof-object? (get-line p)))') == '(#t "" "E" #t)'
	// The existing read-line API keeps its established broader line endings.
	assert get_put_text(mut vm, '(read-line (open-input-string lines))') == '"A"'
}

fn test_put_string_counts_characters_and_preserves_embedded_nul() {
	mut vm := new()
	vm.define('text', string_value('Aλ😀\x00Z')) or { panic(err.msg()) }
	assert get_put_text(mut vm, '(define p (open-output-string))
	 (put-string p text 1 3) (put-string p text 5 0)
	 (put-char p (integer->char 33)) (get-output-string p)') == '"λ😀\\x0;!"'
	assert get_put_text(mut vm, '(let ((p (open-output-string)))
	 (put-string p "Aλ😀Z" 2) (get-output-string p))') == '"😀Z"'
}

fn test_get_put_datum_roundtrip_shared_and_cyclic_external_data() {
	mut vm := new()
	assert get_put_text(mut vm, '(define out (open-output-string))
	 (put-datum out (quote #1=(42 . #1#)))
	 (define datum (get-datum (open-input-string (get-output-string out))))
	 (list (car datum) (eq? datum (cdr datum)))') == '(42 #t)'
	assert get_put_text(mut vm, '(eof-object? (get-datum (open-input-string "; comment")))') == '#t'
}

fn test_get_put_bad_arity_types_ranges_and_owners_do_not_consume_or_write() {
	mut vm := new()
	vm.eval('(define p (open-input-bytevector #u8(42))) (define b (make-bytevector 4 99))
	 (define out (open-output-bytevector)) (define text-out (open-output-string))') or { panic(err.msg()) }
	for source in ['(get-u8)', '(lookahead-u8 p 0)', '(get-char p)', '(get-u8 0)',
		'(get-bytevector-n p -1)', '(get-bytevector-n p 1.0)', '(get-bytevector-n! p b 3 2)',
		'(get-bytevector-n! p b -1 0)', '(get-bytevector-n! p b 1 9223372036854775807)',
		'(get-bytevector-n! p #u8(0) 0 1)', '(put-u8 out -1)', '(put-u8 out 256)', '(put-u8 out 1.0)',
		'(put-bytevector out #u8(1) 1 1)', '(put-bytevector out #u8(1) 0 -1)',
		'(put-string text-out "λ😀" 1 2)', '(put-string text-out "λ😀" 0 9223372036854775807)',
		'(put-char out (integer->char 97))', '(get-string-n (open-input-string "x") -1)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	assert get_put_text(mut vm, '(list (get-u8 p) b (get-output-bytevector out) (get-output-string text-out))') == '(42 #u8(99 99 99 99) #u8() "")'
	mut other := new()
	foreign := other.open_input_bytevector(bytevector([u8(43)])) or { panic(err.msg()) }
	if _ := vm.read_bytevector_some(foreign) {
		assert false
	}
	assert (other.read_u8(foreign) or { panic(err.msg()) }).whole() == 43
}

fn test_get_put_unversioned_libraries_preserve_pristine_bindings_and_alt_syntax() {
	mut vm := new()
	get := vm.lookup('get-u8') or { panic(err.msg()) }
	vm.define('get-u8', integer(0)) or { panic(err.msg()) }
	vm.eval('(import (prefix (rnrs io ports) r:) (prefix (vile io ports) v:))') or { panic(err.msg()) }
	assert eqv(get, vm.lookup('r:get-u8') or { panic(err.msg()) })
	assert eqv(get, vm.lookup('v:get-u8') or { panic(err.msg()) })
	for name in get_put_port_names.split(' ') {
		assert eqv(vm.lookup('r:' + name) or { panic(err.msg()) }, vm.lookup('v:' + name) or { panic(err.msg()) })
	}
	assert get_put_text(mut vm, '(r:get-u8 (open-input-bytevector #u8(42)))') == '42'
	mut alt := new()
	assert write(alt.eval_alt('p := open-output-string()\nput-string(p,"Aλ😀Z",1,2)\nget-output-string(p)') or { panic(err.msg()) }) or { panic(err.msg()) } == '"λ😀"'
}

struct GetPutDiscardWriter {}

fn (_ GetPutDiscardWriter) write(bytes []u8) !int { return bytes.len }

fn test_prepared_get_put_scalar_and_range_calls_allocate_no_argument_buffers() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	input := vm.open_input_bytevector(bytevector([]u8{len: 512, init: 42})) or { panic(err.msg()) }
	output := vm.output_port(GetPutDiscardWriter{}, binary: true) or { panic(err.msg()) }
	text := vm.output_port(GetPutDiscardWriter{}) or { panic(err.msg()) }
	input_args := [input]
	u8_args := [output, integer(42)]
	bytes_args := [output, bytevector([u8(0), 42, 255]), integer(1), integer(1)]
	string_args := [text, string_value('Aλ😀Z'), integer(1), integer(2)]
	char_args := [text, character(`λ`) or { panic(err.msg()) }]
	before := region.used()
	for _ in 0 .. 512 {
		assert (port_get_u8(mut vm, input_args) or { panic(err.msg()) }).whole() == 42
		_ := port_put_u8(mut vm, u8_args) or { panic(err.msg()) }
		_ := port_put_bytevector(mut vm, bytes_args) or { panic(err.msg()) }
		_ := port_put_string(mut vm, string_args) or { panic(err.msg()) }
		_ := port_put_char(mut vm, char_args) or { panic(err.msg()) }
	}
	assert region.used() == before
}
