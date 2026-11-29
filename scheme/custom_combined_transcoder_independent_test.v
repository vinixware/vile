module scheme

import arena

// Prospective custom-combined attachment tests; immutable101, no execution.
fn ccx_review_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn ccx_review_original(mut _vm VM, _args []Value) !Value {
	return EvalError{ message: 'ccx-original-writer', source_path: 'ccx-writer.scm', offset: 73, line: 7, column: 11 }
}

fn ccx_review_secondary(mut _vm VM, _args []Value) !Value {
	return EvalError{ message: 'ccx-secondary-closer', source_path: 'ccx-closer.scm', offset: 901, line: 99, column: 6 }
}

struct CcxReviewError {
	message string
	path    string
	offset  int
	line    int
	column  int
}

fn ccx_review_error(err IError) CcxReviewError {
	if err is EvalError {
		return CcxReviewError{err.message, err.source_path, err.offset, err.line, err.column}
	}
	panic(err.msg())
}

fn ccx_review_expected() CcxReviewError {
	return CcxReviewError{'ccx-original-writer', 'ccx-writer.scm', 73, 7, 11}
}

fn ccx_review_packet_probe(mut vm VM, args []Value) !Value {
	packet := args[0]
	p := args[1]
	for _ in 0 .. 2 {
		if _ := vm.call(vm.lookup('bytevector-u8-set!')!, [packet, integer(0), integer(0)]) {
			return failure('encoded callback packet was mutable')
		} else {
			if is_control_transfer(err) { return err }
		}
		for name in ['get-char', 'close-input-port', 'close-output-port', 'close-port'] {
			if _ := vm.call(vm.lookup(name)!, [p]) {
				return failure('same combined resource reentered ${name}')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
	}
	if args[2].tag == .output_port {
		vm.call(vm.lookup('put-string')!, [args[2], string_value('Q')])!
	}
	gc_collect()
	return boolean(true)
}

fn ccx_review_busy_attach(mut vm VM, args []Value) !Value {
	for _ in 0 .. 2 {
		if _ := vm.transcoded_port(args[0], args[1]) {
			return failure('busy binary resource was transferred')
		} else {
			if is_control_transfer(err) { return err }
		}
	}
	if !(vm.call(vm.lookup('input-port-open?')!, [args[0]])!).is_true() || !(vm.call(vm.lookup('output-port-open?')!, [args[0]])!).is_true() {
		return failure('failed attachment changed binary half ownership')
	}
	gc_collect()
	return boolean(true)
}

fn ccx_review_setup(mut vm VM) {
	vm.register('ccx-original', ccx_review_original) or { panic(err.msg()) }
	vm.register('ccx-secondary', ccx_review_secondary) or { panic(err.msg()) }
	vm.register('ccx-probe', ccx_review_packet_probe) or { panic(err.msg()) }
	vm.register('ccx-busy-attach', ccx_review_busy_attach) or { panic(err.msg()) }
	vm.eval('(define ccx-p #f) (define ccx-raw #f) (define ccx-sink #f) (define ccx-other #f)
 (define ccx-reads 0) (define ccx-writes 0) (define ccx-closes 0)
 (define ccx-read-buffer #f) (define ccx-packet #f)
 (define ccx-arm-prefix #f) (define ccx-fail #f)
 (define ccx-read-hook #f) (define ccx-write-hook #f) (define ccx-close-hook #f)
 (define ccx-after-read #f) (define ccx-after-write #f)
 (define ccx-options (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise)))
 (define (ccx-new-raw data stride)
  (set! ccx-sink (open-output-bytevector))
  (set! ccx-raw
   (let ((index 0))
    (make-custom-binary-input/output-port "independent-custom-combined"
     (lambda (b s n) (if (not (bytevector? b)) (car 0))
      (set! ccx-reads (+ ccx-reads 1)) (set! ccx-read-buffer b)
      (if ccx-read-hook (ccx-read-hook b))
      (let ((count (min n stride (- (bytevector-length data) index))))
       (do ((i 0 (+ i 1))) ((= i count))
        (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ index i))))
       (set! index (+ index count))
       (if ccx-after-read (ccx-after-read)) count))
     (lambda (b s n) (if (not (bytevector? b)) (car 0))
      (set! ccx-writes (+ ccx-writes 1)) (set! ccx-packet b)
      (if ccx-write-hook (ccx-write-hook b))
      (cond (ccx-arm-prefix
        (set! ccx-arm-prefix #f) (set! ccx-fail #t)
        (put-bytevector ccx-sink b s 1) (if ccx-after-write (ccx-after-write)) 1)
       (ccx-fail (ccx-original))
       (else (put-bytevector ccx-sink b s n)
        (if ccx-after-write (ccx-after-write)) n))) #f #f
     (lambda () (set! ccx-closes (+ ccx-closes 1))
      (if ccx-close-hook (ccx-close-hook)) (values 1 2))))) ccx-raw)
 (define (ccx-make data stride options)
  (ccx-new-raw data stride) (set! ccx-p (transcoded-port ccx-raw options)) ccx-p)') or { panic(err.msg()) }
}

fn ccx_review_pending_closed_output(mut vm VM) {
	vm.eval('(ccx-make #u8(65 66) 1 ccx-options) (set! ccx-arm-prefix #t)') or { panic(err.msg()) }
	for source in ['(put-string ccx-p "λ")', '(close-output-port ccx-p)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert ccx_review_error(err) == ccx_review_expected()
		}
	}
	assert ccx_review_eval(mut vm, '(list (get-output-bytevector ccx-sink) ccx-closes (input-port-open? ccx-p) (output-port-open? ccx-p))') == '(#u8(206) 0 #t #f)'
	assert vm.active.len == 0
}

fn test_ccx_review_raw_lookahead_transfer_keeps_independent_rx_and_tx_and_one_closer() {
	mut vm := new()
	ccx_review_setup(mut vm)
	assert ccx_review_eval(mut vm, '(ccx-new-raw #u8(255 254 65 0 66 0) 1)
 (define first (lookahead-u8 ccx-raw))
 (set! ccx-p (transcoded-port ccx-raw (make-transcoder (utf-16-codec) (eol-style none))))
 (define attach-reads ccx-reads)
 (close-port ccx-raw) (define a (char->integer (get-char ccx-p)))
 (put-string ccx-p "Ω")
 (list first attach-reads a (get-string-all ccx-p) (get-output-bytevector ccx-sink)
  (input-port? ccx-p) (output-port? ccx-p) (textual-port? ccx-p) ccx-closes)') == '(255 1 65 "B" #u8(3 169) #t #t #t 0)'
	assert ccx_review_eval(mut vm, '(close-input-port ccx-p) (define before ccx-closes)
 (close-output-port ccx-p) (close-port ccx-p) (list before ccx-closes (binary-port? ccx-raw))') == '(0 1 #t)'
	assert vm.active.len == 0
}

fn test_ccx_review_final_input_close_drains_encoded_suffix_after_failed_output_half_close() {
	mut vm := new()
	ccx_review_setup(mut vm)
	ccx_review_pending_closed_output(mut vm)
	assert ccx_review_eval(mut vm, '(char->integer (get-char ccx-p))') == '65'
	vm.eval('(set! ccx-fail #f)
 (set! ccx-write-hook (lambda (b) (ccx-probe b ccx-p #f)))
 (close-input-port ccx-p)') or { panic(err.msg()) }
	assert ccx_review_eval(mut vm, '(close-port ccx-p) (close-port ccx-raw)
 (list (get-output-bytevector ccx-sink) ccx-closes (input-port-open? ccx-p) (output-port-open? ccx-p))') == '(#u8(206 187) 1 #f #f)'
	assert vm.active.len == 0
}

fn test_ccx_review_final_input_flush_and_closer_failure_preserve_original_located_error() {
	mut vm := new()
	ccx_review_setup(mut vm)
	ccx_review_pending_closed_output(mut vm)
	vm.eval('(set! ccx-close-hook ccx-secondary)') or { panic(err.msg()) }
	if _ := vm.eval('(close-input-port ccx-p)') {
		assert false
	} else {
		assert ccx_review_error(err) == ccx_review_expected()
	}
	assert ccx_review_eval(mut vm, '(close-port ccx-p) (close-port ccx-raw)
 (list ccx-closes (input-port-open? ccx-p) (output-port-open? ccx-p))') == '(1 #f #f)'
	assert vm.active.len == 0
	assert ccx_review_eval(mut vm, '(+ 20 22)') == '42'
}

fn test_ccx_review_final_input_closer_only_failure_propagates_once_after_healthy_output_close() {
	mut vm := new()
	ccx_review_setup(mut vm)
	vm.eval('(ccx-make #u8(65) 1 ccx-options) (put-string ccx-p "Ω")
 (close-output-port ccx-p) (set! ccx-close-hook ccx-secondary)') or { panic(err.msg()) }
	assert ccx_review_eval(mut vm, 'ccx-closes') == '0'
	if _ := vm.eval('(close-input-port ccx-p)') {
		assert false
	} else {
		assert ccx_review_error(err) == CcxReviewError{'ccx-secondary-closer', 'ccx-closer.scm', 901, 99, 6}
	}
	assert ccx_review_eval(mut vm, '(close-port ccx-p) (close-port ccx-raw)
 (list ccx-closes (get-output-bytevector ccx-sink) (input-port-open? ccx-p) (output-port-open? ccx-p))') == '(1 #u8(206 169) #f #f)'
	assert vm.active.len == 0
}

fn test_ccx_review_final_closer_escape_multishot_keeps_controller_values_and_physical_close_once() {
	mut vm := new()
	ccx_review_setup(mut vm)
	ccx_review_pending_closed_output(mut vm)
	assert ccx_review_eval(mut vm, '(define ccx-k #f) (define ccx-leave #f) (define ccx-after 0)
 (define ccx-events (quote ())) (set! ccx-fail #f)
 (set! ccx-close-hook (lambda ()
  (dynamic-wind (lambda () (set! ccx-events (cons (quote before) ccx-events)))
   (lambda () (call/cc (lambda (k) (set! ccx-k k) (ccx-leave 99)))
    (set! ccx-after (+ ccx-after 1)) (values 1 2))
   (lambda () (set! ccx-events (cons (quote after) ccx-events))))))
 (call/cc (lambda (leave) (set! ccx-leave leave)
  (call-with-values (lambda () (call-with-port ccx-p (lambda (q) (values 7 8)))) list)))') == '99'
	assert ccx_review_eval(mut vm, '(list ccx-closes ccx-after (get-output-bytevector ccx-sink))') == '(1 0 #u8(206 187))'
	gc_collect()
	assert ccx_review_eval(mut vm, '(ccx-k)') == '(7 8)'
	assert ccx_review_eval(mut vm, '(ccx-k 1 2 3)') == '(7 8)'
	assert ccx_review_eval(mut vm, '(close-port ccx-p) (list ccx-closes ccx-after (reverse ccx-events) (get-output-bytevector ccx-sink))') == '(1 2 (before after before after before after) #u8(206 187))'
	assert vm.active.len == 0
}

fn test_ccx_review_pending_drain_capture_after_physical_write_replays_close_without_duplicate_tx() {
	mut vm := new()
	ccx_review_setup(mut vm)
	ccx_review_pending_closed_output(mut vm)
	assert ccx_review_eval(mut vm, '(define ccx-k #f) (define ccx-leave #f) (define ccx-arm #t)
 (set! ccx-fail #f)
 (set! ccx-after-write (lambda () (if ccx-arm (begin (set! ccx-arm #f)
  (call/cc (lambda (k) (set! ccx-k k) (ccx-leave 77)))))))
 (call/cc (lambda (leave) (set! ccx-leave leave) (close-input-port ccx-p) 17))') == '77'
	assert ccx_review_eval(mut vm, '(close-port ccx-p)
 (list ccx-closes (get-output-bytevector ccx-sink) (input-port-open? ccx-p) (output-port-open? ccx-p))') == '(0 #u8(206 187) #f #f)'
	gc_collect()
	assert ccx_review_eval(mut vm, '(ccx-k 1)') == '17'
	assert ccx_review_eval(mut vm, '(ccx-k 2)') == '17'
	assert ccx_review_eval(mut vm, '(list ccx-closes (get-output-bytevector ccx-sink))') == '(1 #u8(206 187))'
	assert vm.active.len == 0
}

fn test_ccx_review_read_callback_escape_and_multishot_keep_independent_output_and_shared_buffer() {
	mut vm := new()
	ccx_review_setup(mut vm)
	assert ccx_review_eval(mut vm, '(define ccx-k #f) (define ccx-leave #f) (define ccx-arm #t)
 (ccx-make #u8(65 66) 1 ccx-options)
 (set! ccx-after-read (lambda () (if ccx-arm (begin (set! ccx-arm #f)
  (call/cc (lambda (k) (set! ccx-k k) (ccx-leave 23)))))))
 (call/cc (lambda (leave) (set! ccx-leave leave) (char->integer (get-char ccx-p))))') == '23'
	vm.eval('(put-string ccx-p "Ω")') or { panic(err.msg()) }
	gc_collect()
	assert ccx_review_eval(mut vm, '(ccx-k 1)') == '65'
	assert ccx_review_eval(mut vm, '(ccx-k 1)') == '65'
	assert ccx_review_eval(mut vm, '(list (char->integer (get-char ccx-p)) (get-output-bytevector ccx-sink) ccx-closes)') == '(66 #u8(206 169) 0)'
	vm.eval('(close-port ccx-p)') or { panic(err.msg()) }
	assert ccx_review_eval(mut vm, 'ccx-closes') == '1'
}

fn test_ccx_review_busy_attachment_packet_immutability_and_nested_different_custom_resource() {
	mut vm := new()
	ccx_review_setup(mut vm)
	assert ccx_review_eval(mut vm, '(ccx-new-raw #u8(65 66) 1)
 (set! ccx-read-hook (lambda (b) (ccx-busy-attach ccx-raw ccx-options)))
 (get-u8 ccx-raw)') == '65'
	vm.eval('(set! ccx-read-hook #f) (set! ccx-p (transcoded-port ccx-raw ccx-options))
 (define ccx-other-sink (open-output-bytevector)) (define ccx-other-closes 0)
 (set! ccx-other (transcoded-port
  (make-custom-binary-output-port "nested-other"
   (lambda (b s n) (put-bytevector ccx-other-sink b s n) n) #f #f
   (lambda () (set! ccx-other-closes (+ ccx-other-closes 1)))) ccx-options))
 (set! ccx-write-hook (lambda (b) (ccx-probe b ccx-p ccx-other)))
 (put-string ccx-p "λ")') or { panic(err.msg()) }
	assert ccx_review_eval(mut vm, '(list (char->integer (get-char ccx-p)) (get-output-bytevector ccx-sink) (get-output-bytevector ccx-other-sink))') == '(66 #u8(206 187) #u8(81))'
	vm.eval('(close-port ccx-p) (close-port ccx-other)') or { panic(err.msg()) }
	assert ccx_review_eval(mut vm, '(list ccx-closes ccx-other-closes)') == '(1 1)'
	assert vm.active.len == 0
}

fn test_ccx_review_foreign_invalid_and_preclosed_attachment_preserve_ownership_without_extra_callbacks() {
	for closed_side in ['neither', 'input', 'output', 'both'] {
		mut vm := new()
		ccx_review_setup(mut vm)
		raw := vm.eval('(ccx-new-raw #u8(65) 1)') or { panic(err.msg()) }
		options := vm.lookup('ccx-options') or { panic(err.msg()) }
		mut other := new()
		if _ := other.transcoded_port(raw, options) {
			assert false
		}
		if _ := vm.transcoded_port(raw, boolean(true)) {
			assert false
		}
		assert ccx_review_eval(mut vm, '(list ccx-reads ccx-writes ccx-closes (input-port-open? ccx-raw) (output-port-open? ccx-raw))') == '(0 0 0 #t #t)'
		match closed_side {
			'input' { vm.close_input_port(raw) or { panic(err.msg()) } }
			'output' { vm.close_output_port(raw) or { panic(err.msg()) } }
			'both' { vm.close_port(raw) or { panic(err.msg()) } }
			else {}
		}
		if closed_side == 'both' {
			if _ := vm.transcoded_port(raw, options) {
				assert false
			}
			assert ccx_review_eval(mut vm, 'ccx-closes') == '1'
			continue
		}
		p := vm.transcoded_port(raw, options) or { panic(err.msg()) }
		vm.define('ccx-p', p) or { panic(err.msg()) }
		if closed_side == 'input' {
			if _ := vm.read_char(p) {
				assert false
			}
			vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [p, string_value('Z')]) or { panic(err.msg()) }
		} else {
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == 65
			if closed_side == 'output' {
				if _ := vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [p, string_value('Z')]) {
					assert false
				}
			}
		}
		vm.close_port(raw) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert ccx_review_eval(mut vm, 'ccx-closes') == '1'
		assert (vm.port_transcoder(p) or { panic(err.msg()) }).whole() == options.whole()
		assert vm.active.len == 0
	}
}

// Parent-suggested callback replay diagnostic. Vile restores private operation
// progress, so resuming with another count can repeat future I/O after capture.
// These deliberately changed counts illustrate Vile policy, not a normative
// guarantee for callbacks whose count must describe bytes actually written.
fn ccx_review_packet_replay(combined bool) {
	mut vm := new()
	constructor := if combined {
		'make-custom-binary-input/output-port'
	} else {
		'make-custom-binary-output-port'
	}
	input := if combined { '(lambda (b s n) 0)' } else { '' }
	assert ccx_review_eval(mut vm, '(define ccx-sink (open-output-bytevector)) (define ccx-k #f)
 (define ccx-writes 0) (define ccx-closes 0) (define ccx-first #t)
 (define ccx-raw (${constructor} "physical-replay" ${input}
  (lambda (b s n) (set! ccx-writes (+ ccx-writes 1)) (put-bytevector ccx-sink b s n)
   (if ccx-first (begin (set! ccx-first #f) (call/cc (lambda (k) (set! ccx-k k) n))) n)) #f #f
  (lambda () (set! ccx-closes (+ ccx-closes 1)))))
 (define ccx-p (transcoded-port ccx-raw (make-transcoder (utf-8-codec) (eol-style none))))
 (put-string ccx-p "λ") (list ccx-writes (get-output-bytevector ccx-sink))') == '(1 #u8(206 187))'
	gc_collect()
	assert ccx_review_eval(mut vm, '(ccx-k 0)') == '(2 #u8(206 187 206 187))'
	assert ccx_review_eval(mut vm, '(ccx-k 1)') == '(3 #u8(206 187 206 187 187))'
	assert ccx_review_eval(mut vm, '(close-port ccx-p) (list ccx-writes ccx-closes (get-output-bytevector ccx-sink))') == '(3 1 #u8(206 187 206 187 187))'
	assert vm.active.len == 0
}

fn test_ccx_review_parent_suggested_one_way_callback_replay_restores_private_offset() {
	ccx_review_packet_replay(false)
}

fn test_ccx_review_parent_suggested_combined_callback_replay_restores_private_offset() {
	ccx_review_packet_replay(true)
}

fn test_ccx_review_caller_arena_final_input_cleanup_releases_transient_packets_before_free() {
	mut vm := new()
	ccx_review_setup(mut vm)
	factory := vm.eval('(lambda () (ccx-make #u8(65 66) 1 ccx-options))') or { panic(err.msg()) }
	put := vm.lookup('put-string') or { panic(err.msg()) }
	close_output := vm.lookup('close-output-port') or { panic(err.msg()) }
	close_input := vm.lookup('close-input-port') or { panic(err.msg()) }
	text := vm.eval('"λ"') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		p := vm.call(factory, []) or { panic(err.msg()) }
		vm.define('ccx-arm-prefix', boolean(true)) or { panic(err.msg()) }
		if _ := vm.call(put, [p, text]) {
			assert false
		}
		if _ := vm.call(close_output, [p]) {
			assert false
		}
		gc_collect()
		vm.define('ccx-fail', boolean(false)) or { panic(err.msg()) }
		vm.call(close_input, [p]) or { panic(err.msg()) }
		assert (vm.get_output_bytevector(vm.lookup('ccx-sink') or { panic(err.msg()) }) or { panic(err.msg()) }).bytevector_pointer().bytes == [
			u8(206),
			187,
		]
		assert vm.active.len == 0
		for name in ['ccx-p', 'ccx-raw', 'ccx-sink', 'ccx-read-buffer', 'ccx-packet'] {
			vm.define(name, boolean(false)) or { panic(err.msg()) }
		}
		region.pop()
		region.free()
	}
	gc_collect()
	assert ccx_review_eval(mut vm, '(list ccx-closes (+ 20 22))') == '(3 42)'
}
