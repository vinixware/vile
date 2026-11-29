module scheme

import arena

fn ctc_parent_error(mut _vm VM, _args []Value) !Value { return failure('ctc writer failed') }

fn ctc_parent_close_error(mut _vm VM, _args []Value) !Value { return failure('ctc closer failed') }

fn ctc_parent_depth(mut vm VM, _args []Value) !Value { return integer(vm.active.len) }

fn ctc_parent_eval(mut vm VM, code string) Value {
	return vm.eval(code) or { panic('${code}: ${err.msg()}') }
}

fn ctc_parent_setup(mut vm VM, bytes []u8, codec CodecKind) (Value, Value) {
	vm.register('ct-writer-error', ctc_parent_error) or { panic(err.msg()) }
	vm.register('ct-closer-error', ctc_parent_close_error) or { panic(err.msg()) }
	vm.register('ct-depth', ctc_parent_depth) or { panic(err.msg()) }
	vm.define('ct-source', bytevector(bytes)) or { panic(err.msg()) }
	vm.define('ct-transcoder', transcoder_value(codec, .none, .raise)) or { panic(err.msg()) }
	ctc_parent_eval(mut vm, '(define ct-rx 0) (define ct-tx (make-bytevector 64 0)) (define ct-used 0)
	 (define ct-writes 0) (define ct-fail #f) (define ct-close-fail #f)
	 (define ct-closes 0) (define ct-seen #f) (define ct-depths (quote ()))
	 (define ct-binary (make-custom-binary-input/output-port "ctc"
	  (lambda (b s n) (let ((count (min n 1 (- (bytevector-length ct-source) ct-rx))))
	   (bytevector-copy! b s ct-source ct-rx (+ ct-rx count)) (set! ct-rx (+ ct-rx count)) count))
	  (lambda (b s n) (set! ct-depths (cons (ct-depth) ct-depths))
	   (set! ct-writes (+ ct-writes 1))
	   (if (and ct-fail (> ct-writes 1)) (ct-writer-error)
	    (let ((count (min n 1))) (bytevector-copy! ct-tx ct-used b s (+ s count))
	     (set! ct-used (+ ct-used count)) count))) #f #f
	  (lambda () (set! ct-closes (+ ct-closes 1))
	   (set! ct-seen (list (input-port-open? ct-port) (output-port-open? ct-port)))
	   (set! ct-depths (cons (ct-depth) ct-depths))
	   (if ct-close-fail (ct-closer-error) #t))))
	 (define ct-port (transcoded-port ct-binary ct-transcoder))')
	return vm.lookup('ct-binary') or { panic(err.msg()) }, vm.lookup('ct-port') or { panic(err.msg()) }
}

fn ctc_parent_bytes(vm &VM) []u8 {
	length := vm.lookup('ct-used') or { panic(err.msg()) }.whole()
	return vm.lookup('ct-tx') or { panic(err.msg()) }.bytevector_pointer().bytes[..int(length)].clone()
}

fn test_custom_combined_transcoder_both_frontends_transfer_alias_and_keep_independent_text_io() {
	for alt in [false, true] {
		mut vm := new()
		binary, p := ctc_parent_setup(mut vm, 'λRX'.bytes(), .utf8)
		assert binary.input_pointer().closed && binary.output_pointer().closed
		assert !p.input_pointer().closed && !p.output_pointer().closed
		assert vm.lookup('ct-rx') or { panic(err.msg()) }.whole() == 0
		if _ := vm.read_u8(binary) {
			assert false
		}
		assert vm.peek_char(p) or { panic(err.msg()) }.whole() == `λ`
		if alt {
			vm.eval_alt('put-string(ct-port, "😀")\nclose-output-port(ct-port)') or { panic(err.msg()) }
		} else {
			ctc_parent_eval(mut vm, '(put-string ct-port "😀") (close-output-port ct-port)')
		}
		assert vm.read_char(p) or { panic(err.msg()) }.whole() == `λ`
		assert vm.read_string(p, 2) or { panic(err.msg()) }.text() == 'RX'
		assert ctc_parent_bytes(vm) == '😀'.bytes()
		assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 0
		vm.close_port(p) or { panic(err.msg()) }
		assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
		assert write(vm.lookup('ct-seen') or { panic(err.msg()) }) or { panic(err.msg()) } == '(#f #f)'
		vm.close_port(binary) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
	}
}

fn test_custom_combined_transcoder_last_input_close_drains_failed_tx_on_same_machine() {
	for host_close in [false, true] {
		mut vm := new()
		_, p := ctc_parent_setup(mut vm, [u8(0xff), 0xfe, 65, 0, 66, 0], .utf16)
		ctc_parent_eval(mut vm, '(set! ct-fail #t)')
		if _ := vm.eval('(put-string ct-port "Ω")') {
			assert false
		}
		assert ctc_parent_bytes(vm) == [u8(3)]
		if _ := vm.eval('(close-output-port ct-port)') {
			assert false
		}
		assert p.output_pointer().closed && !p.input_pointer().closed
		assert vm.lookup('ct-writes') or { panic(err.msg()) }.whole() == 3
		assert vm.read_char(p) or { panic(err.msg()) }.whole() == `A`
		assert vm.lookup('ct-writes') or { panic(err.msg()) }.whole() == 3
		ctc_parent_eval(mut vm, '(set! ct-fail #f)')
		if host_close {
			vm.close_input_port(p) or { panic(err.msg()) }
		} else {
			ctc_parent_eval(mut vm, '(close-input-port ct-port)')
		}
		assert ctc_parent_bytes(vm) == [u8(3), 0xa9]
		assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
		assert write(vm.lookup('ct-seen') or { panic(err.msg()) }) or { panic(err.msg()) } == '(#f #f)'
		assert ctc_parent_eval(mut vm, '(let loop ((xs ct-depths)) (or (null? xs) (and (= (car xs) 1) (loop (cdr xs)))))').is_true()
		assert vm.active.len == 0
	}
}

fn test_custom_combined_transcoder_full_close_preserves_flush_error_and_claims_closer_once() {
	mut vm := new()
	_, p := ctc_parent_setup(mut vm, 'R'.bytes(), .utf8)
	ctc_parent_eval(mut vm, '(set! ct-fail #t)')
	if _ := vm.eval('(put-string ct-port "AB")') {
		assert false
	}
	ctc_parent_eval(mut vm, '(set! ct-close-fail #t)')
	if _ := vm.eval('(close-port ct-port)') {
		assert false
	} else {
		assert err.msg().contains('ctc writer failed'), err.msg()
	}
	assert p.input_pointer().closed && p.output_pointer().closed
	assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
	ctc_parent_eval(mut vm, '(close-port ct-port) (close-input-port ct-port) (close-output-port ct-port)')
	assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
	assert vm.active.len == 0
}

fn test_custom_combined_transcoder_input_halfclose_releases_rx_storage_and_keeps_output() {
	mut vm := new()
	_, p := ctc_parent_setup(mut vm, 'λR'.bytes(), .utf8)
	resource := custom_port_resource(p)
	assert vm.peek_char(p) or { panic(err.msg()) }.whole() == `λ`
	assert resource.input_adapter.decoded.len > 0
	vm.close_input_port(p) or { panic(err.msg()) }
	assert resource.input_adapter.decoded.len == 0 && resource.input_adapter.raw.buffer.len == 0
	ctc_parent_eval(mut vm, '(put-string ct-port "λ")')
	assert ctc_parent_bytes(vm) == 'λ'.bytes()
	assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 0
	vm.close_output_port(p) or { panic(err.msg()) }
	assert vm.lookup('ct-closes') or { panic(err.msg()) }.whole() == 1
}

fn test_custom_combined_transcoder_invalid_foreign_busy_options_do_not_transfer_resources() {
	mut vm := new()
	_, p := ctc_parent_setup(mut vm, 'R'.bytes(), .utf8)
	resource := custom_port_resource(p)
	ctc_parent_eval(mut vm, '(define ct-second (make-custom-binary-input/output-port "second" (lambda (b s n) 0) (lambda (b s n) n) #f #f #f))')
	binary := vm.lookup('ct-second') or { panic(err.msg()) }
	mut foreign := new()
	options := transcoder_value(.utf8, .none, .raise)
	for invalid in [boolean(false), integer(0)] {
		if _ := vm.transcoded_port(binary, invalid) {
			assert false
		}
	}
	if _ := foreign.transcoded_port(binary, options) {
		assert false
	}
	binary.output_pointer().busy = true
	if _ := vm.transcoded_port(binary, options) {
		assert false
	}
	binary.output_pointer().busy = false
	assert !binary.input_pointer().closed && !binary.output_pointer().closed
	assert !resource.closed
	vm.close_port(p) or { panic(err.msg()) }
	vm.close_port(binary) or { panic(err.msg()) }
}

fn test_custom_combined_transcoder_cold_caller_arena_closes_before_reset() {
	for input_first in [false, true] {
		mut region := arena.new()
		region.push()
		mut vm := new()
		_, p := ctc_parent_setup(mut vm, 'λR'.bytes(), .utf8)
		assert vm.peek_char(p) or { panic(err.msg()) }.whole() == `λ`
		gc_collect()
		if input_first {
			vm.close_input_port(p) or { panic(err.msg()) }
			ctc_parent_eval(mut vm, '(put-string ct-port "X")')
		} else {
			ctc_parent_eval(mut vm, '(put-string ct-port "X")')
			vm.close_output_port(p) or { panic(err.msg()) }
			assert vm.read_char(p) or { panic(err.msg()) }.whole() == `λ`
		}
		vm.close_port(p) or { panic(err.msg()) }
		// Remove every global that can retain this region's callbacks/data.
		for name in ['ct-source', 'ct-tx', 'ct-port', 'ct-binary', 'ct-depths', 'ct-seen',
			'ct-writer-error', 'ct-closer-error', 'ct-depth'] {
			vm.define(name, boolean(false)) or { panic(err.msg()) }
		}
		assert vm.active.len == 0
		region.pop()
		region.free()
	}
	mut healthy := new()
	assert ctc_parent_eval(mut healthy, '(+ 20 22)').whole() == 42
}

fn test_custom_combined_transcoder_datum_graph_owns_mutable_values_after_rx_close() {
	mut vm := new()
	_, p := ctc_parent_setup(mut vm, '(#1="λ" #1# #2=(x . #2#) #u8(7 8))'.bytes(), .utf8)
	ctc_parent_eval(mut vm, '(define ct-datum (get-datum ct-port)) (close-input-port ct-port)')
	gc_collect()
	assert ctc_parent_eval(mut vm, '(and (eq? (car ct-datum) (cadr ct-datum))
	 (eq? (caddr ct-datum) (cdr (caddr ct-datum))))').is_true()
	ctc_parent_eval(mut vm, '(string-set! (car ct-datum) 0 #\\Z)
	 (put-string ct-port (cadr ct-datum)) (close-output-port ct-port)')
	assert ctc_parent_bytes(vm) == [u8(90)]
	assert write(ctc_parent_eval(mut vm, '(list (cadr ct-datum) (list-ref ct-datum 3) ct-closes)')) or { panic(err.msg()) } == '("Z" #u8(7 8) 1)'
	assert p.input_pointer().closed && p.output_pointer().closed && vm.active.len == 0
}
