module scheme

fn combined_parent_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_combined_custom_whole_closer_observes_both_sides_closed_and_reentry_recovers() {
	mut vm := new()
	assert combined_parent_eval(mut vm, '(define closes 0) (define seen #f)
 (define p (make-custom-binary-input/output-port "both"
  (lambda (b s n) 0) (lambda (b s n) n) #f #f
  (lambda () (set! closes (+ closes 1))
   (set! seen (list (input-port-open? p) (output-port-open? p))) (values 1 2))))
 (close-port p) (close-port p) (list closes seen (input-port? p) (output-port? p))') == '(1 (#f #f) #t #t)'
	assert vm.active.len == 0
}

fn test_combined_custom_last_input_close_error_still_releases_and_never_repeats_closer() {
	mut vm := new()
	vm.eval('(define closes 0) (define p (make-custom-binary-input/output-port "fail"
 (lambda (b s n) 0) (lambda (b s n) n) #f #f
 (lambda () (set! closes (+ closes 1)) (car 0)))) (close-output-port p)') or { panic(err.msg()) }
	assert combined_parent_eval(mut vm, 'closes') == '0'
	if _ := vm.eval('(close-input-port p)') {
		assert false
	}
	assert vm.active.len == 0
	assert combined_parent_eval(mut vm, '(close-port p) (list closes (input-port-open? p) (output-port-open? p))') == '(1 #f #f)'
	assert combined_parent_eval(mut vm, '(+ 20 22)') == '42'
}

fn test_combined_custom_host_entries_choose_the_correct_facet_and_close_every_side() {
	mut vm := new()
	p := vm.eval('(define sink (open-output-string)) (define closes 0)
 (make-custom-textual-input/output-port "host"
  (lambda (b s n) (string-set! b s #\\λ) 1)
  (lambda (b s n) (put-string sink b s n) n) #f #f
  (lambda () (set! closes (+ closes 1))))') or { panic(err.msg()) }
	assert vm.read_char(p) or { panic(err.msg()) }.whole() == `λ`
	ch := character(`😀`) or { panic(err.msg()) }
	vm.call(vm.lookup('write-char') or { panic(err.msg()) }, [ch, p]) or { panic(err.msg()) }
	vm.close_output_port(p) or { panic(err.msg()) }
	assert combined_parent_eval(mut vm, '(list (get-output-string sink) closes)') == '("😀" 0)'
	assert vm.read_char(p) or { panic(err.msg()) }.whole() == `λ`
	vm.close_port(p) or { panic(err.msg()) }
	assert combined_parent_eval(mut vm, 'closes') == '1'
	assert vm.active.len == 0
}

fn test_combined_custom_callbacks_from_other_vms_are_rejected_before_binding_resource() {
	mut vm := new()
	mut other := new()
	read := vm.eval('(lambda (b s n) 0)') or { panic(err.msg()) }
	write_callback := vm.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	foreign := other.eval('(lambda args 0)') or { panic(err.msg()) }
	for callbacks in [[foreign, write_callback], [read, foreign]] {
		if _ := vm.make_custom_binary_input_output_port('foreign', callbacks[0], callbacks[1], boolean(false), boolean(false), boolean(false)) {
			assert false
		}
		if _ := vm.make_custom_textual_input_output_port('foreign', callbacks[0], callbacks[1], boolean(false), boolean(false), boolean(false)) {
			assert false
		}
	}
	assert vm.active.len == 0
}

fn test_combined_custom_binary_direct_host_write_and_half_closes_use_correct_facet() {
	mut vm := new()
	p := vm.eval('(define closes 0) (define sink (open-output-bytevector))
	 (make-custom-binary-input/output-port "host-byte"
	 (lambda (b s n) (bytevector-u8-set! b s 82) 1)
	 (lambda (b s n) (put-bytevector sink b s n) n) #f #f
	 (lambda () (set! closes (+ closes 1))))') or { panic(err.msg()) }
	vm.write_u8(p, 87) or { panic(err.msg()) }
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == 82
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.write_u8(p, 88) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert combined_parent_eval(mut vm, '(list closes (get-output-bytevector sink))') == '(1 #u8(87 88))'
	assert vm.active.len == 0
}
