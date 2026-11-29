module scheme

import arena

const binary_duplex_position_fixture = '
(define data (bytevector 65 66 67 68 69 70))
(define cursor 0) (define origin 0)
(define reads 0) (define writes 0) (define gets 0) (define sets 0)
(define closes 0) (define fail-get #f) (define fail-set #f)
(define (rx b s n)
 (set! reads (+ reads 1))
 (let ((count (min n (- (bytevector-length data) cursor))))
  (do ((i 0 (+ i 1))) ((= i count))
   (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ cursor i))))
  (set! cursor (+ cursor count)) count))
(define (tx b s n)
 (set! writes (+ writes 1))
 (do ((i 0 (+ i 1))) ((= i n))
  (bytevector-u8-set! data (+ cursor i) (bytevector-u8-ref b (+ s i))))
 (set! cursor (+ cursor n)) n)
(define (getter) (set! gets (+ gets 1))
 (if fail-get (car 0) (+ origin cursor)))
(define (setter pos) (set! sets (+ sets 1))
 (if fail-set (car 0) (set! cursor (- pos origin))) (values 1 2))
(define (closer) (set! closes (+ closes 1)))
(define (make-p g s)
 (make-custom-binary-input/output-port "positioned" rx tx
  (if g getter #f) (if s setter #f) closer))'

fn binary_position_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn binary_position_setup(mut vm VM) {
	vm.eval(binary_duplex_position_fixture) or { panic(err.msg()) }
}

fn test_binary_duplex_position_capabilities_are_independent_and_observational() {
	for get in [false, true] {
		for set in [false, true] {
			mut vm := new()
			binary_position_setup(mut vm)
			p := vm.eval('(define p (make-p ${if get { '#t' } else { '#f' }} ${if set {
				'#t'
			} else {
				'#f'
			}})) p') or { panic(err.msg()) }
			assert vm.port_has_position(p) or { panic(err.msg()) } == get
			assert vm.port_has_set_position(p) or { panic(err.msg()) } == set
			assert binary_position_eval(mut vm, '(list reads writes gets sets)') == '(0 0 0 0)'
			vm.close_output_port(p) or { panic(err.msg()) }
			assert vm.port_has_position(p) or { panic(err.msg()) } == get
			assert vm.port_has_set_position(p) or { panic(err.msg()) } == set
			vm.close_port(p) or { panic(err.msg()) }
			assert !(vm.port_has_position(p) or { panic(err.msg()) })
			assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
		}
	}
}

fn test_binary_duplex_host_seek_reconciles_peek_and_read_ahead_for_small_and_large_batches() {
	for read_size in [1, 4096] {
		mut vm := new()
		binary_position_setup(mut vm)
		p := vm.make_custom_binary_input_output_port('host-position',
			vm.lookup('rx') or { panic(err.msg()) }, vm.lookup('tx') or { panic(err.msg()) },
			vm.lookup('getter') or { panic(err.msg()) },
			vm.lookup('setter') or { panic(err.msg()) },
			vm.lookup('closer') or { panic(err.msg()) },
			read_size: read_size
		) or { panic(err.msg()) }
		assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 65
		assert vm.port_position(p) or { panic(err.msg()) }.whole() == 0
		vm.write_u8(p, 88) or { panic(err.msg()) }
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == 66
		vm.write_u8(p, 89) or { panic(err.msg()) }
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == 68
		assert binary_position_eval(mut vm, 'data') == '#u8(88 66 89 68 69 70)'
		assert vm.port_position(p) or { panic(err.msg()) }.whole() == 4
		vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == 88
		assert vm.active.len == 0
	}
}

fn test_binary_duplex_scheme_seek_uses_exact_positions_and_preserves_huge_coordinates() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(set! origin (expt 2 100)) (define p (make-p #t #t))
 (peek-u8 p) (define zero (port-position p))
 (read-u8 p) (put-u8 p 88)
 (list (= zero origin) (= (port-position p) (+ origin 2))
  (begin (set-port-position! p origin) (read-u8 p)) data)') == '(#t #t 65 #u8(65 88 67 68 69 70))'
}

fn test_binary_duplex_failed_setter_preserves_unread_input_and_prevents_writer() {
	mut vm := new()
	binary_position_setup(mut vm)
	binary_position_eval(mut vm, '(define p (make-p #t #t)) (peek-u8 p) (set! fail-set #t)')
	if _ := vm.eval('(put-u8 p 88)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list writes (read-u8 p) (input-port-open? p) (output-port-open? p))') == '(0 65 #t #t)'
	if _ := vm.eval('(set-port-position! p 0)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(read-u8 p)') == '66'
	assert binary_position_eval(mut vm, '(set! fail-set #f) (set-port-position! p 0) (read-u8 p)') == '65'
	assert vm.active.len == 0
}

fn test_binary_duplex_getter_only_refuses_an_impossible_rewind_without_discarding_lookahead() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define p (make-p #t #f)) (peek-u8 p) (port-position p)') == '0'
	if _ := vm.eval('(put-u8 p 88)') {
		assert false
	}
	if _ := vm.eval('(close-input-port p)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list writes sets (input-port-open? p) (read-u8 p) (port-position p))') == '(0 0 #t 65 1)'
	assert vm.active.len == 0
}

fn test_binary_duplex_setter_only_requires_an_anchor_and_tracks_accepted_byte_counts() {
	mut vm := new()
	binary_position_setup(mut vm)
	binary_position_eval(mut vm, '(define p (make-p #f #t)) (peek-u8 p)')
	if _ := vm.eval('(put-u8 p 88)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list writes sets (read-u8 p))') == '(0 0 65)'
	assert binary_position_eval(mut vm, '(set-port-position! p 0) (peek-u8 p)
 (put-u8 p 88) (read-u8 p) (put-u8 p 89) (read-u8 p) data') == '#u8(88 66 89 68 69 70)'
	assert binary_position_eval(mut vm, 'gets') == '0'
}

fn test_binary_duplex_half_close_preserves_output_cursor_and_one_physical_closer() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define p (make-p #t #t)) (read-u8 p) (peek-u8 p)
 (close-input-port p) (close-input-port p)
 (define pos (port-position p)) (put-u8 p 88)
 (set-port-position! p 3) (put-u8 p 89)
 (list pos data closes (input-port-open? p) (output-port-open? p))') == '(1 #u8(65 88 67 89 69 70) 0 #f #t)'
	assert binary_position_eval(mut vm, '(close-port p) (close-port p) closes') == '1'
	assert vm.active.len == 0
}

fn test_binary_duplex_failed_half_close_reconciliation_does_not_close_or_destroy_cache() {
	mut vm := new()
	binary_position_setup(mut vm)
	binary_position_eval(mut vm, '(define p (make-p #t #t)) (peek-u8 p) (set! fail-set #t)')
	if _ := vm.eval('(close-input-port p)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list (input-port-open? p) (output-port-open? p) (read-u8 p) closes)') == '(#t #t 65 0)'
	assert binary_position_eval(mut vm, '(set! fail-set #f) (close-input-port p) (put-u8 p 88) data') == '#u8(65 88 67 68 69 70)'
}

fn test_binary_duplex_bad_getter_results_release_busy_and_preserve_lookahead() {
	for result in ['-1', '1.5', '#f', '(values)', '(values 1 2)', '2'] {
		mut vm := new()
		binary_position_setup(mut vm)
		binary_position_eval(mut vm, '(set! getter (lambda () ${result})) (define p (make-p #t #t)) (peek-u8 p)')
		if _ := vm.eval('(port-position p)') {
			assert false, result
		}
		if _ := vm.eval('(put-u8 p 88)') {
			assert false, result
		}
		assert binary_position_eval(mut vm, '(list (read-u8 p) writes)') == '(65 0)'
		assert vm.active.len == 0
	}
}

fn test_binary_duplex_zero_length_write_does_not_seek_or_invalidate_peek() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define p (make-p #t #t)) (peek-u8 p)
 (put-bytevector p #u8()) (write-bytevector #u8() p)
 (list gets sets writes (read-u8 p))') == '(0 0 0 65)'
}

fn test_binary_duplex_eof_is_reset_by_successful_seek_and_write() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define p (make-p #t #t)) (get-bytevector-all p)
 (define ended (port-eof? p)) (set-port-position! p 1) (put-u8 p 88)
 (list ended (read-u8 p) (port-position p))') == '(#t 67 3)'
}

fn test_binary_duplex_stale_getter_continuation_cannot_publish_an_intervening_cursor() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define saved #f) (define leave #f) (define capture #t)
 (set! getter (lambda ()
  (if capture (begin (set! capture #f)
   (call/cc (lambda (k) (set! saved k) (leave 77)))) (+ origin cursor))))
 (define p (make-p #t #t)) (peek-u8 p)
 (call/cc (lambda (k) (set! leave k) (port-position p)))') == '77'
	assert binary_position_eval(mut vm, '(set-port-position! p 3) (peek-u8 p)') == '68'
	if _ := vm.eval('(saved 6)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list (read-u8 p) (port-position p))') == '(68 4)'
	assert vm.active.len == 0
}

fn test_binary_duplex_stale_setter_collection_cannot_drop_a_newer_input_buffer() {
	mut vm := new()
	binary_position_setup(mut vm)
	assert binary_position_eval(mut vm, '(define saved #f) (define leave #f) (define capture #t)
 (set! setter (lambda (pos) (set! cursor pos)
  (if capture (begin (set! capture #f)
   (call/cc (lambda (k) (set! saved k) (leave 77)))) #f)))
 (define p (make-p #t #t))
 (call/cc (lambda (k) (set! leave k) (set-port-position! p 0)))') == '77'
	assert binary_position_eval(mut vm, '(set-port-position! p 3) (peek-u8 p)') == '68'
	if _ := vm.eval('(saved 0)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list (read-u8 p) (port-position p))') == '(68 4)'
	assert vm.active.len == 0
}

fn test_binary_duplex_reentrant_position_callbacks_release_busy_without_touching_other_ports() {
	mut vm := new()
	binary_position_setup(mut vm)
	binary_position_eval(mut vm, '(set! getter (lambda () (port-position p))) (define p (make-p #t #t)) (peek-u8 p)')
	if _ := vm.eval('(put-u8 p 88)') {
		assert false
	}
	assert binary_position_eval(mut vm, '(list writes (read-u8 p))') == '(0 65)'
	binary_position_eval(mut vm, '(define q (open-input-bytevector #u8(10)))
 (set! getter (lambda () (port-position q) (+ origin cursor)))')
	// Existing p retains its checked callback Value; use a fresh port to select
	// a getter that legitimately queries a different resource.
	assert binary_position_eval(mut vm, '(define r (make-p #t #t)) (port-position r)') == '6'
	assert vm.active.len == 0
}

fn test_binary_duplex_position_state_is_owned_by_a_cold_whole_vm_arena() {
	for input_first in [false, true] {
		mut region := arena.new()
		region.push()
		mut vm := new()
		binary_position_setup(mut vm)
		p := vm.eval('(define p (make-p #t #t)) p') or { panic(err.msg()) }
		assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == 65
		gc_collect()
		if input_first {
			vm.close_input_port(p) or { panic(err.msg()) }
			vm.write_u8(p, 88) or { panic(err.msg()) }
		} else {
			vm.write_u8(p, 88) or { panic(err.msg()) }
			vm.close_output_port(p) or { panic(err.msg()) }
			assert vm.read_u8(p) or { panic(err.msg()) }.whole() == 66
		}
		vm.close_port(p) or { panic(err.msg()) }
		assert binary_position_eval(mut vm, '(list data closes)') == '(#u8(88 66 67 68 69 70) 1)'
		assert vm.active.len == 0
		region.pop()
		region.free()
	}
}
