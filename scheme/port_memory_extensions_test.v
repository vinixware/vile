module scheme

import arena

fn memory_extension_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_memory_input_aliases_snapshot_seek_and_eof_do_not_consume_lookahead() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define bytes (bytevector 65 66))
	 (define p (open-bytevector-input-port bytes)) (bytevector-u8-set! bytes 0 90)
	 (list (binary-port? p) (port-eof? p) (port-position p) (get-u8 p)
	       (port-eof? p) (lookahead-u8 p) (get-u8 p) (port-eof? p))') == '(#t #f 0 65 #f 66 66 #t)'
	assert memory_extension_text(mut vm, '(set-port-position! p 0) (get-u8 p)') == '65'
	assert memory_extension_text(mut vm, '(define s (string #\\A #\\λ))
	 (define text (open-string-input-port s)) (string-set! s 0 #\\Z)
	 (list (textual-port? text) (port-transcoder text) (port-eof? text)
	       (get-char text) (get-char text) (port-eof? text))') == '(#t #f #f #\\A #\\λ #t)'
}

fn test_memory_input_alias_applies_optional_transcoder_and_eof_propagates_errors() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define t (make-transcoder (utf-16-codec) (eol-style lf) (error-handling-mode raise)))
	 (define p (open-bytevector-input-port #u8(255 254 65 0 13 0 10 0 61 216 0 222) t))
	 (list (eqv? (port-transcoder p) t) (get-string-all p) (port-eof? p))') == '(#t "A\\n😀" #t)'
	vm.eval('(define broken (open-bytevector-input-port #u8(255 65)
	 (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	if _ := vm.eval('(port-eof? broken)') {
		assert false
	}
	assert memory_extension_text(mut vm, '(get-char broken)') == '#\\A'
}

fn test_memory_bytevector_extractor_resets_position_and_returns_independent_snapshots() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define-values (p take) (open-bytevector-output-port))
	 (put-bytevector p #u8(1 2 3)) (set-port-position! p 1) (put-u8 p 9)
	 (define first (take)) (bytevector-u8-set! first 0 7)
	 (define empty (take)) (put-bytevector p #u8(4 5))
	 (list first empty (port-position p) (take) (port-position p))') == '(#u8(7 9 3) #u8() 2 #u8(4 5) 0)'
	assert memory_extension_text(mut vm, '(put-u8 p 8) (close-port p) (list (take) (take))') == '(#u8(8) #u8())'
}

fn test_memory_string_extractor_uses_character_positions_and_survives_close() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define-values (p take) (open-string-output-port))
	 (put-string p "Aλ😀Z") (define start (port-position p))
	 (define first (take)) (put-string p "€") (define zero (port-position p))
	 (set-port-position! p zero) (put-string p "B")
	 (list first (take) (take))') == '("Aλ😀Z" "€B" "")'
	assert memory_extension_text(mut vm, '(put-string p "λ") (close-port p) (take)') == '"λ"'
}

fn test_memory_encoded_output_extractor_resets_bytes_and_retains_codec_metadata() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define t (make-transcoder (utf-16-codec) (eol-style crlf)))
	 (define-values (p take) (open-bytevector-output-port t))
	 (put-string p "Aλ\n") (define first (take)) (put-string p "😀")
	 (close-port p) (list first (take) (take) (eqv? (port-transcoder p) t))') == '(#u8(0 65 3 187 0 13 0 10) #u8(216 61 222 0) #u8() #t)'
}

fn test_memory_collectors_discard_callback_values_close_ports_and_keep_snapshots() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define held #f)
	 (define answer (call-with-string-output-port (lambda (p) (set! held p)
	   (put-string p "Aλ😀") (values 1 2 3))))
	 (list answer (output-port-open? held) (get-output-string held)
	   (call-with-string-output-port (lambda (p) (values)))
	   (call-with-bytevector-output-port (lambda (p) (put-u8 p 7) (values 1 2)) #f))') == '("Aλ😀" #f "Aλ😀" "" #u8(7))'
	assert memory_extension_text(mut vm, '(call-with-bytevector-output-port
	 (lambda (p) (put-string p "λ\n")) (make-transcoder (utf-16-codec) (eol-style crlf)))') == '#u8(3 187 0 13 0 10)'
}

fn test_memory_collector_error_closes_only_its_own_extent_and_vm_recovers() {
	mut vm := new()
	vm.eval('(define outer #f) (define inner #f)') or { panic(err.msg()) }
	if _ := vm.eval('(call-with-string-output-port (lambda (p) (set! outer p)
	 (call-with-bytevector-output-port (lambda (q) (set! inner q) (car 1)))))') {
		assert false
	}
	assert memory_extension_text(mut vm, '(list (output-port-open? outer) (output-port-open? inner)
	 (call-with-string-output-port (lambda (p) (put-string p "ok"))))') == '(#f #f "ok")'
}

fn test_memory_collector_escape_and_multishot_continuation_returns_same_accumulated_output() {
	mut vm := new()
	assert memory_extension_text(mut vm, '(define saved #f) (define held #f)
	 (call/cc (lambda (escape)
	   (call-with-string-output-port (lambda (p) (set! held p) (put-string p "kept")
	     (call/cc (lambda (k) (set! saved k) (escape 17)))))))') == '17'
	assert memory_extension_text(mut vm, '(output-port-open? held)') == '#t'
	assert memory_extension_text(mut vm, '(saved (values))') == '"kept"'
	assert memory_extension_text(mut vm, '(output-port-open? held)') == '#f'
	assert memory_extension_text(mut vm, '(saved 2)') == '"kept"'
	assert memory_extension_text(mut vm, '(get-output-string held)') == '"kept"'
}

fn memory_extension_reenter(mut vm VM, _args []Value) !Value {
	return vm.eval('(call-with-string-output-port (lambda (p) (put-string p "inner")))')
}

fn test_memory_collectors_support_reentrant_host_calls_and_pristine_imports() {
	mut vm := new()
	vm.register('reenter-memory', memory_extension_reenter) or { panic(err.msg()) }
	assert memory_extension_text(mut vm, '(call-with-string-output-port
	 (lambda (p) (put-string p (reenter-memory)) (put-string p " outer")))') == '"inner outer"'
	vm.eval('(define call-with-string-output-port 0)
	 (import (prefix (only (rnrs io ports) call-with-string-output-port) r:))') or { panic(err.msg()) }
	assert memory_extension_text(mut vm, '(r:call-with-string-output-port (lambda (p) (put-string p "alias")))') == '"alias"'
}

fn test_memory_extensions_reject_invalid_arguments_and_foreign_extractors() {
	mut vm := new()
	for source in ['(open-bytevector-input-port)', '(open-bytevector-input-port "x")',
		'(open-bytevector-input-port #u8() #t)', '(open-bytevector-input-port #u8() 0)',
		'(open-string-input-port #u8())', '(open-string-input-port "x" #f)',
		'(open-bytevector-output-port #t)', '(open-bytevector-output-port #f #f)',
		'(open-string-output-port #f)', '(port-eof?)', '(port-eof? 0)',
		'(port-eof? (open-output-string))', '(call-with-string-output-port 0)',
		'(call-with-string-output-port (lambda (p) 1) #f)',
		'(call-with-bytevector-output-port (lambda (p) 1) #t)',
		'(call-with-bytevector-output-port (lambda (p) 1) #f #f)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	vm.eval('(define-values (p take) (open-string-output-port))') or { panic(err.msg()) }
	if _ := vm.eval('(take 1)') {
		assert false
	}
	mut foreign := new()
	if _ := foreign.call(vm.lookup('take') or { panic(err.msg()) }, []) {
		assert false
	}
	assert memory_extension_text(mut vm, '(take)') == '""'
}

fn test_memory_extensions_have_the_same_shared_behavior_in_vile_syntax() {
	mut vm := new()
	source := 'call-with-bytevector-output-port(fn(p) {
	  put-string(p, "Aλ\\n")
	  values(1,2)
	}, make-transcoder(utf-16-codec(), eol-style(crlf)))'
	assert write(vm.eval_alt(source) or { panic(err.msg()) }) or { panic(err.msg()) } == '#u8(0 65 3 187 0 13 0 10)'
	assert write(vm.eval_alt('call-with-string-output-port(fn(p) { put-string(p,"ok") })') or { panic(err.msg()) }) or { panic(err.msg()) } == '"ok"'
}

fn test_memory_extractor_bridge_does_not_cache_first_callers_arena() {
	mut vm := new()
	for _ in 0 .. 3 {
		mut region := arena.new(chunk_size: 1048576)
		region.push()
		pair := vm.call(vm.lookup('open-string-output-port') or { panic(err.msg()) }, []) or { panic(err.msg()) }
		items := pair.as_values()
		port_put_string(mut vm, [items[0], string_value('λ')]) or { panic(err.msg()) }
		assert (vm.call(items[1], []) or { panic(err.msg()) }).text() == 'λ'
		vm.close_output_port(items[0]) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
}
