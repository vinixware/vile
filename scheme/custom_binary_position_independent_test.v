module scheme

// Authored against immutable110, without compilation or execution. Callbacks
// implement Vile's explicit common binary cursor protocol. Every read is at
// most2bytes so cached and physical positions can be distinguished externally.
const cbpr_review_fixture = '
(define cbpr-data (bytevector 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80))
(define cbpr-cursor 0) (define cbpr-reads 0) (define cbpr-writes 0)
(define cbpr-gets 0) (define cbpr-sets 0) (define cbpr-closes 0)
(define cbpr-save #f) (define cbpr-leave #f) (define cbpr-retained #f)
(define cbpr-capture-read #f) (define cbpr-capture-write #f)
(define cbpr-capture-get #f) (define cbpr-escape-write #f)
(define cbpr-probe #f) (define cbpr-nested #f)
(define (cbpr-rx b s n)
 (set! cbpr-reads (+ cbpr-reads 1))
 (let ((count (min n 2 (- (bytevector-length cbpr-data) cbpr-cursor))))
  (do ((i 0 (+ i 1))) ((= i count))
   (bytevector-u8-set! b (+ s i) (bytevector-u8-ref cbpr-data (+ cbpr-cursor i))))
  (set! cbpr-cursor (+ cbpr-cursor count))
  (if cbpr-capture-read
   (begin (set! cbpr-capture-read #f) (set! cbpr-retained b)
    (call/cc (lambda (k) (set! cbpr-save k) count))) count)))
(define (cbpr-tx b s n)
 (set! cbpr-writes (+ cbpr-writes 1))
 (let ((count (if (or cbpr-capture-write cbpr-escape-write) 1 n)))
  (do ((i 0 (+ i 1))) ((= i count))
   (bytevector-u8-set! cbpr-data (+ cbpr-cursor i) (bytevector-u8-ref b (+ s i))))
  (set! cbpr-cursor (+ cbpr-cursor count))
  (cond (cbpr-capture-write
   (set! cbpr-capture-write #f)
   (call/cc (lambda (k) (set! cbpr-save k) count)))
   (cbpr-escape-write (set! cbpr-escape-write #f)
    (call/cc (lambda (k) (set! cbpr-save k) (cbpr-leave 77))))
   (else count))))
(define (cbpr-get)
 (set! cbpr-gets (+ cbpr-gets 1))
 (if cbpr-probe (cbpr-probe))
 (if cbpr-nested (put-u8 cbpr-nested 77))
 (let ((raw cbpr-cursor))
  (if cbpr-capture-get
   (begin (set! cbpr-capture-get #f)
    (call/cc (lambda (k) (set! cbpr-save k) raw))) raw)))
(define (cbpr-set pos)
 (set! cbpr-sets (+ cbpr-sets 1))
 (if cbpr-probe (cbpr-probe))
 (set! cbpr-cursor pos) (values 1 2))
(define (cbpr-close) (set! cbpr-closes (+ cbpr-closes 1)))
(define (cbpr-make getter setter)
 (make-custom-binary-input/output-port "cbpr-review" cbpr-rx cbpr-tx
  (if getter cbpr-get #f) (if setter cbpr-set #f) cbpr-close))'

fn cbpr_review_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cbpr_review_setup(mut vm VM, getter bool, setter bool) Value {
	vm.eval(cbpr_review_fixture) or { panic(err.msg()) }
	return vm.eval('(define cbpr-p (cbpr-make ${if getter { '#t' } else { '#f' }} ${if setter {
		'#t'
	} else {
		'#f'
	}})) cbpr-p') or { panic(err.msg()) }
}

fn test_cbpr_review_setter_only_writer_multishot_keeps_current_physical_anchor() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, false, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	vm.eval('(set! cbpr-capture-write #t) (put-bytevector cbpr-p #u8(88 89 90))') or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor cbpr-writes)') == '(3 2)'
	for expected in [5, 7] {
		// Same acknowledgment as the first callback originally returned. Its
		// remaining writes replay, as existing Vile continuations specify.
		vm.eval('(cbpr-save 1)') or { panic(err.msg()) }
		assert (vm.lookup('cbpr-cursor') or { panic(err.msg()) }).whole() == expected
	}
	gc_collect()
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 72
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 7) (bytevector-u8-ref cbpr-data 3) cbpr-gets)') == '(8 33 89 0)'
	assert vm.active.len == 0
}

fn test_cbpr_review_both_callbacks_recover_current_position_after_writer_multishot() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, true, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	vm.eval('(set! cbpr-capture-write #t) (put-bytevector cbpr-p #u8(88 89 90))') or { panic(err.msg()) }
	vm.eval('(cbpr-save 1)') or { panic(err.msg()) }
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 70
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 5) (bytevector-u8-ref cbpr-data 3))') == '(6 33 89)'
	assert vm.port_position(p) or { panic(err.msg()) }.whole() == 6
	assert vm.active.len == 0
}

fn test_cbpr_review_setter_only_reader_multishot_preserves_private_prefix_and_physical_anchor() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, false, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(set! cbpr-capture-read #t) (get-bytevector-n cbpr-p 4)') == '#u8(65 66 67 68)'
	// Callback storage is shared mutable physical state. Publish the same AB
	// explicitly before replay rather than assume old buffer bytes froze.
	for expected in ['#u8(65 66 69 70)', '#u8(65 66 71 72)'] {
		vm.eval('(bytevector-u8-set! cbpr-retained 0 65) (bytevector-u8-set! cbpr-retained 1 66)') or { panic(err.msg()) }
		assert cbpr_review_eval(mut vm, '(cbpr-save 2)') == expected
	}
	assert cbpr_review_eval(mut vm, 'cbpr-cursor') == '8'
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 73
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 8) (bytevector-u8-ref cbpr-data 4) cbpr-gets)') == '(9 33 69 0)'
	assert vm.active.len == 0
}

fn test_cbpr_review_replayed_alignment_getter_retains_its_original_logical_target() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, true, true)
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 65
	vm.eval('(set! cbpr-capture-get #t) (put-u8 cbpr-p 90)') or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor cbpr-sets cbpr-writes)') == '(1 1 1)'
	// raw2 originally had2 unread bytes: the captured alignment target is0.
	// The original setter cleared that cache; it must not become raw2-0.
	vm.eval('(cbpr-save 2)') or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 0) (bytevector-u8-ref cbpr-data 2) cbpr-sets cbpr-writes)') == '(1 90 67 2 2)'
	assert vm.active.len == 0
}

fn test_cbpr_review_unacknowledged_writer_escape_invalidates_setter_only_anchor() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, false, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(set! cbpr-escape-write #t)
 (call/cc (lambda (k) (set! cbpr-leave k) (put-u8 cbpr-p 88)))') == '77'
	assert cbpr_review_eval(mut vm, 'cbpr-cursor') == '1'
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 66
	if _ := vm.eval('(put-u8 cbpr-p 33)') {
		assert false
	}
	assert cbpr_review_eval(mut vm, '(list cbpr-writes cbpr-cursor (read-u8 cbpr-p) (bytevector-u8-ref cbpr-data 1))') == '(1 3 66 66)'
	vm.set_port_position(p, integer(1)) or { panic(err.msg()) }
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 1))') == '(2 33)'
	assert vm.active.len == 0
}

fn test_cbpr_review_unacknowledged_writer_escape_can_recover_through_real_getter() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, true, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(set! cbpr-escape-write #t)
 (call/cc (lambda (k) (set! cbpr-leave k) (put-u8 cbpr-p 88)))') == '77'
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 66
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 0) (bytevector-u8-ref cbpr-data 1))') == '(2 88 33)'
	assert vm.active.len == 0
}

fn test_cbpr_review_direct_into_offsets_then_halfclose_reconciles_setter_only_cursor() {
	mut vm := new()
	p := cbpr_review_setup(mut vm, false, true)
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(define cbpr-target (make-bytevector 8 99))
 (get-bytevector-n! cbpr-p cbpr-target 2 4) cbpr-target') == '#u8(99 99 65 66 67 68 99 99)'
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 69
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (bytevector-u8-ref cbpr-data 4) cbpr-closes (input-port-open? cbpr-p) (output-port-open? cbpr-p))') == '(5 33 0 #f #t)'
	vm.close_output_port(p) or { panic(err.msg()) }
	vm.close_output_port(p) or { panic(err.msg()) }
	assert cbpr_review_eval(mut vm, 'cbpr-closes') == '1'
	assert vm.active.len == 0
}

fn cbpr_review_native_probe(mut vm VM, _args []Value) !Value {
	p := vm.lookup('cbpr-p')!
	if _ := vm.port_position(p) {
		return failure('cbpr getter unexpectedly reentered')
	} else {
		if is_control_transfer(err) { return err }
		if !err.msg().contains('active') { return err }
	}
	if _ := vm.read_u8(p) {
		return failure('cbpr reader unexpectedly reentered')
	} else {
		if is_control_transfer(err) { return err }
		if !err.msg().contains('active') { return err }
	}
	return boolean(true)
}

fn test_cbpr_review_getter_and_setter_reject_same_resource_host_reentry_but_allow_nested_port() {
	mut vm := new()
	vm.register('cbpr-native-probe', cbpr_review_native_probe) or { panic(err.msg()) }
	p := cbpr_review_setup(mut vm, true, true)
	vm.eval('(define cbpr-sink (open-output-bytevector))
 (set! cbpr-nested (make-custom-binary-output-port "nested"
  (lambda (b s n) (put-bytevector cbpr-sink b s n) n) #f #f #f))
 (set! cbpr-probe cbpr-native-probe)') or { panic(err.msg()) }
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 65
	vm.write_u8(p, 33) or { panic(err.msg()) }
	assert vm.port_position(p) or { panic(err.msg()) }.whole() == 1
	assert cbpr_review_eval(mut vm, '(list cbpr-cursor (get-output-bytevector cbpr-sink))') == '(1 #u8(77 77))'
	assert vm.active.len == 0
}

fn test_cbpr_review_foreign_host_positions_fail_before_callbacks_and_leave_source_usable() {
	mut owner := new()
	p := cbpr_review_setup(mut owner, true, true)
	mut foreign := new()
	if _ := foreign.port_position(p) {
		assert false
	}
	if _ := foreign.port_has_position(p) {
		assert false
	}
	if _ := foreign.port_has_set_position(p) {
		assert false
	}
	if _ := foreign.set_port_position(p, integer(2)) {
		assert false
	}
	assert cbpr_review_eval(mut owner, '(list cbpr-gets cbpr-sets cbpr-cursor)') == '(0 0 0)'
	owner.set_port_position(p, integer(1)) or { panic(err.msg()) }
	assert owner.read_u8(p) or { panic(err.msg()) }.whole() == 66
	assert owner.port_position(p) or { panic(err.msg()) }.whole() == 2
	assert owner.active.len == 0
	assert foreign.active.len == 0
}
