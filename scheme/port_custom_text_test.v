module scheme

import arena

fn ctext_test_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn ctext_test_source(mut vm VM) {
	vm.eval('(define calls 0) (define last-buffer #f)
	 (define (text-source text stride)
	  (let ((index 0))
	   (make-custom-textual-input-port "text"
	    (lambda (b s n) (set! calls (+ calls 1)) (set! last-buffer b)
	     (let ((count (min n stride (- (string-length text) index))))
	      (string-copy! b s text index (+ index count))
	      (set! index (+ index count)) count))
	    (lambda () (list index))
	    (lambda (token) (set! index (car token)) (values 1 2)) #f)))') or { panic(err.msg()) }
}

fn test_custom_text_characters_and_counted_strings_handle_utf8_width_changes() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "λ😀AB" 2))
	 (list (char->integer (peek-char p)) (char->integer (get-char p))
	  (read-string 2 p) (get-string-n p 20) (get-string-n p 0)
	  (eof-object? (get-char p)) calls (string-length last-buffer))') == '(955 955 "😀A" "B" "" #t 3 4096)'
}

fn test_custom_text_get_line_is_lf_only_and_read_line_preserves_existing_unicode_endings() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "a\\r\\nb\\r\\x85;c\\x2028;d\\x85;e" 1))
	 (list (read-line p) (read-line p) (read-line p) (read-line p) (read-line p) (eof-object? (read-line p)))') == '("a" "b" "c" "d" "e" #t)'
	assert ctext_test_eval(mut vm, '(define q (text-source "a\\r\\nb\\x85;c\\n" 1))
	 (list (get-line q) (get-line q) (eof-object? (get-line q)))') == '("a\\r" "b\\x85;c" #t)'
}

fn test_custom_text_empty_lines_crlf_boundary_and_zero_count_do_not_become_eof() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "\\r\\n\\rX\\n\\n" 1))
	 (list (get-string-n p 0) calls (read-line p) (read-line p)
	  (read-line p) (read-line p) (eof-object? (read-line p)))') == '("" 0 "" "" "X" "" #t)'
}

fn test_custom_text_into_replaces_character_ranges_and_preserves_alias_identity() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define target (string-copy "A😀BλZ")) (define alias target)
	 (define p (text-source "éΩ" 1))
	 (list (get-string-n! p target 1 2) (eq? target alias) target (string-length target)
	  (get-string-n! p target 0 0) (eof-object? (get-string-n! p target 0 1)))') == '(2 #t "AéΩλZ" 5 0 #t)'
}

fn test_custom_text_into_detects_callback_mutation_before_publishing_replacement() {
	mut vm := new()
	vm.eval('(define target (string-copy "abc"))
	 (define p (make-custom-textual-input-port "mutation"
	  (lambda (b s n) (string-set! target 0 #\\X) (string-set! b s #\\λ) 1) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.eval('(get-string-n! p target 1 1)') {
		assert false
	} else {
		assert err.msg().contains('target changed')
	}
	assert ctext_test_eval(mut vm, 'target') == '"Xbc"'
	p := vm.lookup('p') or { panic(err.msg()) }
	assert !p.input_pointer().busy && isnil(custom_input_resource(p).active)
}

fn test_custom_text_positions_restore_unread_snapshot_and_arbitrary_source_tokens() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "λ😀ABC" 3))
	 (get-char p) (define saved (port-position p))
	 (get-string-n p 3) (string-set! last-buffer 1 #\\Z)
	 (set-port-position! p saved) (define a (get-string-n p 3))
	 (set-port-position! p saved) (list a (get-string-n p 3) (port-has-port-position? p))') == '("😀AB" "😀AB" #t)'
	assert ctext_test_eval(mut vm, '(define q (text-source "other" 2)) (port-position q)') == '#<port-position>'
	if _ := vm.eval('(set-port-position! q saved)') {
		assert false
	}
	if _ := vm.eval('(set-port-position! p (quote (1)))') {
		assert false
	}
}

fn test_custom_text_position_false_token_is_valid_and_setter_receives_same_object() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define seen #t)
	 (define p (make-custom-textual-input-port "false-token" (lambda (b s n) 0)
	  (lambda () #f) (lambda (x) (set! seen x) (values)) #f))
	 (define token (port-position p)) (set-port-position! p token)
	 (list seen (eq? token token) (port-eof? p))') == '(#f #t #t)'
}

fn test_custom_text_output_counts_characters_and_keeps_mutable_source_identity() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define requests (quote ())) (define source (string-copy "Aλ😀Z"))
	 (define sink (open-output-string))
	 (define p (make-custom-textual-output-port "out"
	  (lambda (b s n) (set! requests (cons (list (eq? b source) s n) requests))
	   (write-char (string-ref b s) sink) 1) #f #f #f))
	 (put-string p source 1 2) (write-string source p 3 4)
	 (list (get-output-string sink) (reverse requests))') == '("λ😀Z" ((#t 1 2) (#t 2 1) (#t 3 1)))'
}

fn test_custom_text_output_all_printers_and_character_newline_operations_share_driver() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define sink (open-output-string))
	 (define p (make-custom-textual-output-port "printer"
	  (lambda (b s n) (put-string sink b s n) n) #f #f #f))
	 (display "λ" p) (write-char #\\space p) (put-char p #\\😀)
	 (write (quote (1 2)) p) (write-shared (vector 3) p) (write-simple #t p)
	 (put-datum p (quote x)) (newline p) (get-output-string sink)') == '"λ 😀(1 2)#(3)#tx\\n"'
}

fn test_custom_text_output_positions_keep_arbitrary_getter_value_identity_and_reject_foreign_tokens() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define raw (list 7)) (define seen #f)
	 (define p (make-custom-textual-output-port "position" (lambda (b s n) n)
	  (lambda () raw) (lambda (x) (set! seen (eq? x raw)) (values 1 2)) #f))
	 (define token (port-position p)) (set-port-position! p token) (list seen (port-transcoder p))') == '(#t #f)'
	if _ := vm.eval('(set-port-position! p 7)') {
		assert false
	}
}

fn test_custom_text_callbacks_use_dynamic_current_ports_after_parameter_name_rebinding() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define input-param current-input-port) (define output-param current-output-port)
	 (define current-input-port 0) (define current-output-port 0)
	 (define sink (open-output-string))
	 (define out (make-custom-textual-output-port "dynamic" (lambda (b s n) (put-string sink b s n) n) #f #f #f))
	 (parameterize ((input-param (text-source "λ😀" 1)) (output-param out))
	  (write-char (read-char)) (display (read-string 1)) (newline))
	 (get-output-string sink)') == '"λ😀\\n"'
}

fn test_custom_text_output_multishot_capture_keeps_private_character_offsets() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define saved #f) (define requests (quote ()))
	 (define p (make-custom-textual-output-port "capture"
	  (lambda (b s n) (set! requests (cons (list s n) requests))
	   (if (= s 0) (call/cc (lambda (k) (set! saved k) 1)) n)) #f #f #f))
	 (put-string p "λ😀Z") (reverse requests)') == '((0 3) (1 2))'
	assert ctext_test_eval(mut vm, '(saved 2)') == '((0 3) (1 2) (2 1))'
}

fn test_custom_text_input_capture_keeps_utf8_prefix_chunks_and_shared_pending_buffer() {
	mut vm := new()
	assert ctext_test_eval(mut vm, '(define index 0) (define saved #f)
	 (define p (make-custom-textual-input-port "capture"
	  (lambda (b s n) (string-set! b s (if (= index 0) #\\λ (if (= index 1) #\\😀 #\\Z)))
	   (set! index (+ index 1))
	   (if (= index 2) (call/cc (lambda (k) (set! saved k) 1)) 1)) #f #f #f))
	 (get-string-n p 3)') == '"λ😀Z"'
	assert ctext_test_eval(mut vm, '(saved 1)') == '"λZZ"'
}

fn test_custom_text_input_positions_restore_byte_locations_after_reused_buffer_mutation() {
	mut vm := new()
	ctext_test_source(mut vm)
	vm.eval('(define p (text-source "λ\\n😀X" 1)) (get-char p) (get-char p)
	 (define saved (port-position p)) (get-string-all p) (set-port-position! p saved)') or { panic(err.msg()) }
	p := vm.lookup('p') or { panic(err.msg()) }
	point := p.input_pointer().input_location(p.input_pointer().position)
	assert point.offset == 3 && point.line == 2 && point.column == 1
	assert ctext_test_eval(mut vm, '(get-string-all p)') == '"😀X"'
}

fn test_custom_text_invalid_callback_counts_release_lease_and_allow_retry() {
	for result in ['-1', '(+ n 1)', '1.0', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define bad #t) (define p (make-custom-textual-input-port "bad"
		 (lambda (b s n) (if bad ${result} (begin (string-set! b s #\\λ) 1))) #f #f #f))') or { panic(err.msg()) }
		if _ := vm.eval('(get-char p)') {
			assert false
		}
		assert ctext_test_eval(mut vm, '(set! bad #f) (char->integer (get-char p))') == '955'
	}
}

fn test_custom_text_zero_count_and_huge_count_do_not_allocate_requested_storage() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "λ😀" 1))
	 (list (get-string-n p 0) calls (get-string-n p 9223372036854775807)
	  (eof-object? (get-string-all p)))') == '("" 0 "λ😀" #t)'
}

fn test_custom_text_native_host_entries_and_borrowed_arena_bridges_do_not_cache_storage() {
	mut vm := new()
	reader := vm.eval('(lambda (b s n) (string-set! b s #\\λ) 1)') or { panic(err.msg()) }
	writer := vm.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	for size in [1, 3, 20] {
		mut region := arena.new()
		region.push()
		p := vm.make_custom_textual_input_port('host', reader, boolean(false), boolean(false),
			boolean(false),
			read_size: size
		) or { panic(err.msg()) }
		q := vm.make_custom_textual_output_port('host', writer, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		assert (vm.read_char(p) or { panic(err.msg()) }).whole() == 955
		assert (vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'λλ'
		target := string_value('abc')
		assert (vm.read_string_into(p, target, 1, 1) or { panic(err.msg()) }).whole() == 1
		assert target.text() == 'aλc'
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_output_port(q) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
}

fn test_custom_text_retained_buffer_replacement_is_live_for_unread_characters() {
	mut vm := new()
	ctext_test_source(mut vm)
	assert ctext_test_eval(mut vm, '(define p (text-source "λAB" 3))
	 (peek-char p) (string-set! last-buffer 0 #\\😀)
	 (get-string-n p 3)') == '"😀AB"'
}

fn test_custom_text_consumed_prefix_mutation_does_not_rewrite_location_history() {
	mut vm := new()
	ctext_test_source(mut vm)
	vm.eval('(define p (text-source "λ\\n😀X" 4))
	 (get-char p) (get-char p)
	 (string-set! last-buffer 0 #\\A) (string-set! last-buffer 1 #\\B)
	 (string-set! last-buffer 2 #\\é)') or { panic(err.msg()) }
	assert ctext_test_eval(mut vm, '(char->integer (get-char p))') == '233'
	p := vm.lookup('p') or { panic(err.msg()) }
	point := p.input_pointer().input_location(p.input_pointer().position)
	assert point.offset == 5 && point.line == 2 && point.column == 3
}

fn ctext_test_native_one(mut _vm VM, args []Value) !Value {
	mut data := args[0].string_pointer()
	overwrite_owned_byte(data, int(args[1].whole()), 65)
	data.revision++
	return integer(1)
}

fn test_custom_text_bulk_callback_storage_is_bounded_by_received_output() {
	mut vm := new()
	vm.register('text-one', ctext_test_native_one) or { panic(err.msg()) }
	callback := vm.lookup('text-one') or { panic(err.msg()) }
	reader := vm.lookup('get-string-n') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_textual_input_port('allocation', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	count := 20000
	before := region.used()
	result := vm.call(reader, [p, integer(count)]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.text() == 'A'.repeat(count)
	assert used < count * 12 + 32768, 'text callbacks allocated ${used} bytes'
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
}

fn test_custom_text_into_callbacks_do_not_allocate_per_character() {
	mut vm := new()
	vm.register('text-one', ctext_test_native_one) or { panic(err.msg()) }
	callback := vm.lookup('text-one') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_textual_input_port('into-allocation', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	count := 20000
	target := string_value('x'.repeat(count))
	before := region.used()
	result := vm.read_string_into(p, target, 0, count) or { panic(err.msg()) }
	used := region.used() - before
	assert result.whole() == count && target.text() == 'A'.repeat(count)
	assert used < count * 12 + 32768, 'text into callbacks allocated ${used} bytes'
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
}
