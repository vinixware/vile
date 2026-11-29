module scheme

import arena

// Frozen io46 custom textual-port review. Authored, not compiled/executed.
fn ctx_review_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn ctx_review_clean(vm &VM, port Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert if port.tag == .input_port {
		!port.input_pointer().busy
	} else {
		!port.output_pointer().busy
	}
	resource := custom_port_resource(port)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn ctx_review_source(mut vm VM) {
	vm.eval('(define calls 0) (define retained #f)
 (define (ctx-source text stride)
  (let ((index 0))
   (make-custom-textual-input-port "independent-text"
    (lambda (b s n) (set! calls (+ calls 1)) (set! retained b)
     (let ((count (min n stride (- (string-length text) index))))
      (string-copy! b s text index (+ index count))
      (set! index (+ index count)) count))
    (lambda () (list index)) (lambda (token) (set! index (car token)) (values 1 2)) #f)))') or { panic(err.msg()) }
}

fn ctx_review_busy_probe(mut vm VM, args []Value) !Value {
	port := args[0]
	for name in ['port-position', 'close-port'] {
		if _ := vm.call(vm.lookup(name)!, [port]) {
			return failure('same textual resource allowed reentry: ${name}')
		} else {
			if is_control_transfer(err) { return err }
		}
	}
	if port.tag == .input_port {
		if _ := vm.call(vm.lookup('get-char')!, [port]) {
			return failure('same textual reader allowed reentry')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !port.input_pointer().busy {
			return failure('nested input failure released parent lease')
		}
	} else {
		if _ := vm.call(vm.lookup('put-string')!, [port, string_value('nested')]) {
			return failure('same textual writer allowed reentry')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !port.output_pointer().busy {
			return failure('nested output failure released parent lease')
		}
	}
	return boolean(true)
}

fn ctx_review_immutable_probe(mut vm VM, args []Value) !Value {
	if _ := vm.call(vm.lookup('string-set!')!, [args[0], integer(0), character(`X`)!]) {
		return failure('internal printer/scalar string exposed as mutable')
	} else {
		if is_control_transfer(err) { return err }
	}
	return boolean(true)
}

fn test_ctx_review_retained_input_buffer_width_change_refreshes_unread_text_consistently() {
	mut vm := new()
	ctx_review_source(mut vm)
	assert ctx_review_text(mut vm, '(define p (ctx-source "λAB" 3))
 (peek-char p) (string-set! retained 0 #\\😀)
 (list (get-string-n p 3) (eof-object? (get-char p)))') == '("😀AB" #t)'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_retained_buffer_mutation_does_not_rewrite_consumed_location_history() {
	mut vm := new()
	ctx_review_source(mut vm)
	vm.eval('(define p (ctx-source "\\r\\nλQ" 4)) (get-char p) (get-char p)') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	point := port.input_pointer().input_location(port.input_pointer().position)
	assert point.offset == 2 && point.line == 2 && point.column == 1
	vm.eval('(string-set! retained 0 #\\😀) (string-set! retained 1 #\\X)') or { panic(err.msg()) }
	assert (vm.peek_char(port) or { panic(err.msg()) }).whole() == `λ`
	after_past_mutation := port.input_pointer().input_location(port.input_pointer().position)
	assert after_past_mutation.offset == 2 && after_past_mutation.line == 2 && after_past_mutation.column == 1
	vm.eval('(string-set! retained 2 #\\😀)') or { panic(err.msg()) }
	assert (vm.read_char(port) or { panic(err.msg()) }).whole() == `😀`
	vm.eval('(string-set! retained 2 #\\newline) (string-set! retained 3 #\\λ)') or { panic(err.msg()) }
	assert (vm.read_char(port) or { panic(err.msg()) }).whole() == `λ`
	after_unread_mutation := port.input_pointer().input_location(port.input_pointer().position)
	assert after_unread_mutation.offset == 8 && after_unread_mutation.line == 2 && after_unread_mutation.column == 7
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_refill_buffer_changes_width_inside_callback_without_changing_character_shape() {
	mut vm := new()
	reader := vm.eval('(lambda (b s n) (string-set! b s #\\😀) (string-set! b (+ s 1) #\\λ) 2)') or { panic(err.msg()) }
	port := vm.make_custom_textual_input_port('width', reader, boolean(false), boolean(false),
		boolean(false),
		read_size: 2
	) or { panic(err.msg()) }
	assert (vm.read_string(port, 4) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == '😀λ😀λ'
	assert custom_input_resource(port).read_buffer.string_pointer().length == 2
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_zero_huge_count_nul_and_eof_boundaries_do_not_preallocate_requested_length() {
	mut vm := new()
	ctx_review_source(mut vm)
	vm.eval('(define p (ctx-source "λ\\x0;😀" 1))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	assert (vm.read_string(port, 0) or { panic(err.msg()) }).text() == ''
	assert (vm.lookup('calls') or { panic(err.msg()) }).whole() == 0
	result := vm.read_string(port, max_int) or { panic(err.msg()) }
	assert result.text() == 'λ\x00😀'
	assert result.string_pointer().length == 3
	assert (vm.lookup('calls') or { panic(err.msg()) }).whole() == 4
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
	assert (vm.read_string(port, 0) or { panic(err.msg()) }).text() == ''
	assert (vm.lookup('calls') or { panic(err.msg()) }).whole() == 4
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_get_line_vs_read_line_split_crlf_crnel_empty_and_final_cr() {
	mut vm := new()
	ctx_review_source(mut vm)
	assert ctx_review_text(mut vm, '(define p (ctx-source "\\r\\nA\\r\\x85;B\\rC\\nD\\x2028;E\\x2029;F\\r" 1))
 (list (read-line p) (read-line p) (read-line p) (read-line p)
       (read-line p) (read-line p) (eof-object? (read-line p)))') == '("" "A" "B" "C" "D" "E\\x2029;F" #t)'
	assert ctx_review_text(mut vm, '(define q (ctx-source "a\\r\\nb\\r\\x85;c\\n\\n" 1))
 (list (get-line q) (get-line q) (get-line q) (eof-object? (get-line q)))') == '("a\\r" "b\\r\\x85;c" "" #t)'
	vm.close_input_port(vm.lookup('p') or { panic(err.msg()) }) or { panic(err.msg()) }
	vm.close_input_port(vm.lookup('q') or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_ctx_review_capture_between_cr_and_lf_retains_line_state_and_frozen_prefix() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define index 0) (define saved #f)
 (define p (make-custom-textual-input-port "line-capture"
  (lambda (b s n) (string-set! b s (if (= index 0) #\\λ (if (= index 1) #\\return #\\newline)))
   (set! index (+ index 1))
   (if (= index 3) (call/cc (lambda (k) (set! saved k) 1)) 1)) #f #f #f))
 (read-line p)') == '"λ"'
	gc_collect()
	assert ctx_review_text(mut vm, '(saved 1)') == '"λ"'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_counted_into_preserves_aliases_unicode_suffix_and_rejects_external_target_mutation() {
	mut vm := new()
	ctx_review_source(mut vm)
	assert ctx_review_text(mut vm, '(define target (string-copy "A😀BλZ")) (define alias target)
 (define p (ctx-source "éΩ" 1))
 (list (get-string-n! p target 1 2) (eq? target alias) target (string-length target))') == '(2 #t "AéΩλZ" 5)'
	vm.eval('(define changed (string-copy "ABCD"))
 (define q (make-custom-textual-input-port "mutation"
  (lambda (b s n) (string-set! changed 0 #\\😀) (string-set! b s #\\λ) 1) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.eval('(get-string-n! q changed 1 1)') {
		assert false
	}
	assert ctx_review_text(mut vm, 'changed') == '"😀BCD"'
	ctx_review_clean(vm, vm.lookup('q') or { panic(err.msg()) })
	vm.close_input_port(vm.lookup('p') or { panic(err.msg()) }) or { panic(err.msg()) }
	vm.close_input_port(vm.lookup('q') or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_ctx_review_into_callback_buffer_alias_uses_distinct_stage_instead_of_mutating_target_while_reading() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define retained #f) (define count 0) (define alias-seen #f)
 (define p (make-custom-textual-input-port "target-alias"
  (lambda (b s n) (set! count (+ count 1))
   (if (= count 1) (begin (set! retained b) (string-set! b s #\\A) 1)
    (begin (set! alias-seen (eq? b retained)) (string-set! b s #\\λ) 1))) #f #f #f))
 (get-char p) (get-string-n! p retained 0 1)
 (list alias-seen (string-ref retained 0) (string-length retained))') == '(#f #\\λ 4096)'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_input_replay_freezes_multibyte_prefix_while_pending_string_is_shared() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define calls 0) (define saved #f) (define retained #f)
 (define p (make-custom-textual-input-port "prefix"
  (lambda (b s n) (set! calls (+ calls 1))
   (string-set! b s (if (= calls 1) #\\λ (if (= calls 2) #\\😀 #\\Z)))
   (if (= calls 2) (begin (set! retained b)
    (call/cc (lambda (k) (set! saved k) 1))) 1)) #f #f #f))
 (get-string-n p 3)') == '"λ😀Z"'
	vm.eval('(string-set! retained 0 #\\é)') or { panic(err.msg()) }
	gc_collect()
	assert ctx_review_text(mut vm, '(saved 1)') == '"λéZ"'
	vm.eval('(string-set! retained 0 #\\😀)') or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(saved 1)') == '"λ😀Z"'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_read_callback_wind_escape_reentry_keeps_multibyte_pending_buffer_and_lease() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define saved #f) (define leave #f) (define first #t)
 (define events (quote ()))
 (define p (make-custom-textual-input-port "wind"
  (lambda (b s n)
   (dynamic-wind
    (lambda () (set! events (cons (quote before) events)))
    (lambda () (string-set! b s #\\😀)
     (if first (begin (set! first #f)
       (call/cc (lambda (k) (set! saved k) (leave 17)))) 1))
    (lambda () (set! events (cons (quote after) events))))) #f #f #f))
 (call/cc (lambda (escape) (set! leave escape) (get-char p)))') == '17'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	assert ctx_review_text(mut vm, '(get-char p)') == '#\\😀'
	assert ctx_review_text(mut vm, '(saved 1)') == '#\\😀'
	assert ctx_review_text(mut vm, '(reverse events)') == '(before after before after before after)'
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_into_capture_replay_does_not_overwrite_a_target_changed_after_first_publication() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define saved #f) (define target (string-copy "ABC"))
 (define p (make-custom-textual-input-port "into-capture"
  (lambda (b s n) (string-set! b s #\\λ)
   (call/cc (lambda (k) (set! saved k) 1))) #f #f #f))
 (get-string-n! p target 1 1) target') == '"AλC"'
	vm.eval('(string-set! target 0 #\\😀)') or { panic(err.msg()) }
	if _ := vm.eval('(saved 1)') {
		assert false
	} else {
		assert err.msg().contains('target changed')
	}
	assert ctx_review_text(mut vm, 'target') == '"😀λC"'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	assert ctx_review_text(mut vm, '(get-char p)') == '#\\λ'
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_partial_output_recomputes_character_ranges_after_source_utf8_width_mutation() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define source (string-copy "aλ😀Z"))
 (define sink (open-output-string)) (define requests (quote ()))
 (define p (make-custom-textual-output-port "width-output"
  (lambda (b s n) (set! requests (cons (list (eq? b source) s n) requests))
   (if (= s 0) (string-set! source 1 #\\😀))
   (put-char sink (string-ref b s)) 1) #f #f #f))
 (put-string p source) (list (get-output-string sink) (reverse requests))') == '("a😀😀Z" ((#t 0 4) (#t 1 3) (#t 2 2) (#t 3 1)))'
	vm.close_output_port(vm.lookup('p') or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_ctx_review_printer_and_scalar_views_are_readonly_owned_values_through_partial_callbacks_and_gc() {
	mut vm := new()
	vm.register('ctx-immutable', ctx_review_immutable_probe) or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(define sink (open-output-string)) (define retained (quote ()))
 (define p (make-custom-textual-output-port "printer"
  (lambda (b s n) (ctx-immutable b) (set! retained (cons b retained))
   (put-char sink (string-ref b s)) 1) #f #f #f))
 (display -17 p) (write-char #\\λ p) (put-char p #\\😀)
 (write (quote (a 1)) p) (write-shared (vector 2) p) (write-simple #t p)
 (put-datum p (quote x)) (newline p) (get-output-string sink)') == '"-17λ😀(a 1)#(2)#tx\\n"'
	gc_collect()
	assert ctx_review_text(mut vm, '(string? (car retained))') == '#t'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_same_resource_reentry_and_nested_other_text_ports_keep_leases() {
	mut vm := new()
	vm.register('ctx-busy', ctx_review_busy_probe) or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(define input #f) (define output #f) (define sink (open-output-string))
 (set! output (make-custom-textual-output-port "nested-output"
  (lambda (b s n) (ctx-busy output) (ctx-busy input) (put-string sink b s n) n) #f #f #f))
 (set! input (make-custom-textual-input-port "outer-input"
  (lambda (b s n) (ctx-busy input) (put-string output "😀") (string-set! b s #\\λ) 1) #f #f #f))
 (list (get-string-n input 2) (get-output-string sink))') == '("λλ" "😀😀")'
	a := vm.lookup('input') or { panic(err.msg()) }
	b := vm.lookup('output') or { panic(err.msg()) }
	ctx_review_clean(vm, a)
	ctx_review_clean(vm, b)
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_output_port(b) or { panic(err.msg()) }
}

fn test_ctx_review_opaque_token_identity_failed_setter_and_foreign_raw_tokens_do_not_replace_unread_snapshot() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define first #t) (define raw (list 7)) (define seen #f) (define fail #t) (define retained #f)
 (define p (make-custom-textual-input-port "opaque"
  (lambda (b s n) (set! retained b) (if first (begin (set! first #f) (string-copy! b 0 "λ😀A") 3) 0))
  (lambda () raw) (lambda (x) (set! seen (eq? x raw)) (if fail (car 0) (values))) #f))
 (get-char p) (define token (port-position p)) (get-char p)') == '#\\😀'
	if _ := vm.eval('(set-port-position! p token)') {
		assert false
	}
	assert ctx_review_text(mut vm, '(list seen (get-char p))') == '(#t #\\A)'
	assert ctx_review_text(mut vm, '(set! fail #f) (set-port-position! p token)
 (get-string-n p 2)') == '"😀A"'
	vm.eval('(string-set! retained 1 #\\X)') or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(set-port-position! p token) (get-string-n p 2)') == '"😀A"'
	for source in ['(set-port-position! p raw)', '(set-port-position! p #f)', '(set-port-position! p 7)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	q := vm.make_custom_textual_input_port('other', vm.eval('(lambda (b s n) 0)') or { panic(err.msg()) }, vm.eval('(lambda () #f)') or { panic(err.msg()) }, vm.eval('(lambda (x) (values))') or { panic(err.msg()) }, boolean(false)) or { panic(err.msg()) }
	mut rejected := false
	vm.set_port_position(q, vm.lookup('token') or { panic(err.msg()) }) or { rejected = true }
	assert rejected
	vm.close_input_port(q) or { panic(err.msg()) }
	vm.close_input_port(vm.lookup('p') or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_ctx_review_checkpoint_restores_crlf_byte_location_no_fold_and_eof() {
	mut vm := new()
	vm.eval('(define index 0) (define source "\\r\\n😀") (define reads 0)') or { panic(err.msg()) }
	reader := vm.eval('(lambda (b s n) (set! reads (+ reads 1))
 (if (= index (string-length source)) 0
  (begin (string-set! b s (string-ref source index)) (set! index (+ index 1)) 1)))') or { panic(err.msg()) }
	getter := vm.eval('(lambda () (list index))') or { panic(err.msg()) }
	setter := vm.eval('(lambda (x) (set! index (car x)) (values 1 2))') or { panic(err.msg()) }
	port := vm.make_custom_textual_input_port('checkpoint', reader, getter, setter, boolean(false),
		read_size: 1
		fold_case: false
	) or { panic(err.msg()) }
	assert (vm.read_char(port) or { panic(err.msg()) }).whole() == `\r`
	after_cr := vm.port_position(port) or { panic(err.msg()) }
	assert (vm.read_string(port, 20) or { panic(err.msg()) }).text() == '\n😀'
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
	eof := vm.port_position(port) or { panic(err.msg()) }
	port.input_pointer().no_fold = false
	vm.set_port_position(port, after_cr) or { panic(err.msg()) }
	assert port.input_pointer().no_fold
	assert (vm.read_char(port) or { panic(err.msg()) }).whole() == `\n`
	point := port.input_pointer().input_location(port.input_pointer().position)
	assert point.offset == 2 && point.line == 2 && point.column == 1
	vm.set_port_position(port, eof) or { panic(err.msg()) }
	reads := (vm.lookup('reads') or { panic(err.msg()) }).whole()
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
	assert (vm.lookup('reads') or { panic(err.msg()) }).whole() == reads
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_getter_callback_mutation_is_reflected_in_snapshot_without_rewriting_past_location() {
	mut vm := new()
	assert ctx_review_text(mut vm, '(define retained #f) (define first #t) (define raw (list 3))
 (define p (make-custom-textual-input-port "getter-mutation"
  (lambda (b s n) (set! retained b)
   (if first (begin (set! first #f) (string-copy! b 0 "λAB") 3) 0))
  (lambda () (string-set! retained 1 #\\😀) raw) (lambda (x) (values)) #f))
 (get-char p) (define token (port-position p)) (get-string-n p 2)') == '"😀B"'
	vm.eval('(string-set! retained 1 #\\X) (set-port-position! p token)') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	point := port.input_pointer().input_location(port.input_pointer().position)
	assert point.offset == 2 && point.line == 1 && point.column == 3
	assert (vm.read_string(port, 2) or { panic(err.msg()) }).text() == '😀B'
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_input_setter_capture_restores_same_opaque_unread_snapshot_on_each_success() {
	mut vm := new()
	ctx_review_source(mut vm)
	assert ctx_review_text(mut vm, '(define set-k #f) (define first #t) (define raw (list 3)) (define seen #f)
 (define p (make-custom-textual-input-port "setter-capture"
  (lambda (b s n) (set! retained b)
   (if first (begin (set! first #f) (string-copy! b 0 "λ😀A") 3) 0))
  (lambda () raw)
  (lambda (x) (call/cc (lambda (k) (set! set-k k) (values))) (set! seen (eq? x raw))) #f))
 (get-char p) (define token (port-position p)) (get-string-n p 2)
 (set-port-position! p token) (list seen (get-string-n p 2))') == '(#t "😀A")'
	vm.eval('(string-set! retained 1 #\\X)') or { panic(err.msg()) }
	gc_collect()
	assert ctx_review_text(mut vm, '(set-k 1 2 3)') == '(#t "😀A")'
	assert ctx_review_text(mut vm, '(set-k)') == '(#t "😀A")'
	port := vm.lookup('p') or { panic(err.msg()) }
	ctx_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_ctx_review_position_get_set_and_close_continuations_preserve_opaque_tokens_and_pending_values() {
	mut vm := new()
	vm.eval('(define get-k #f) (define set-k #f) (define close-k #f) (define raw (list 1)) (define seen #f)
 (define p (make-custom-textual-output-port "control" (lambda (b s n) n)
  (lambda () (call/cc (lambda (k) (set! get-k k) raw)))
  (lambda (x) (set! seen x) (call/cc (lambda (k) (set! set-k k) (values))))
  (lambda () (call/cc (lambda (k) (set! close-k k) (values))))))
 (define token (port-position p))') or { panic(err.msg()) }
	vm.eval('(set-port-position! p token)') or { panic(err.msg()) }
	vm.eval('(set-k 1 2 3)') or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(eq? seen raw)') == '#t'
	vm.eval('(call-with-values (lambda () (call-with-port p (lambda (q) (values 7 8)))) list)') or { panic(err.msg()) }
	assert ctx_review_text(mut vm, '(close-k 1 2 3)') == '(7 8)'
	if _ := vm.eval('(get-k raw)') {
		assert false
	}
	ctx_review_clean(vm, vm.lookup('p') or { panic(err.msg()) })
}

fn test_ctx_review_invalid_text_counts_and_immutable_zero_into_validate_before_side_effects() {
	for result in ['-1', '(+ n 1)', '1.0', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define bad #t) (define calls 0)
 (define p (make-custom-textual-input-port "counts"
  (lambda (b s n) (set! calls (+ calls 1)) (if bad ${result} (begin (string-set! b s #\\λ) 1))) #f #f #f))') or { panic(err.msg()) }
		if _ := vm.eval('(get-char p)') {
			assert false, result
		}
		port := vm.lookup('p') or { panic(err.msg()) }
		ctx_review_clean(vm, port)
		if _ := vm.eval('(get-string-n! p "constant" 0 0)') {
			assert false
		}
		assert ctx_review_text(mut vm, 'calls') == '1'
		assert ctx_review_text(mut vm, '(set! bad #f) (get-string-n p 1)') == '"λ"'
		vm.close_input_port(port) or { panic(err.msg()) }
	}
}

fn test_ctx_review_borrowed_text_buffers_and_internal_output_views_do_not_cache_short_arena_storage() {
	mut vm := new()
	reader := vm.eval('(lambda (b s n) (string-set! b s #\\😀) 1)') or { panic(err.msg()) }
	writer := vm.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		a := vm.make_custom_textual_input_port('borrowed', reader, boolean(false), boolean(false),
			boolean(false),
			read_size: 1
		) or { panic(err.msg()) }
		b := vm.make_custom_textual_output_port('borrowed', writer, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		assert (vm.read_string(a, 3) or { panic(err.msg()) }).text() == '😀😀😀'
		vm.call(vm.lookup('write-char') or { panic(err.msg()) }, [
			character(`λ`) or { panic(err.msg()) },
			b,
		]) or { panic(err.msg()) }
		vm.call(vm.lookup('write') or { panic(err.msg()) }, [integer(42), b]) or { panic(err.msg()) }
		vm.close_input_port(a) or { panic(err.msg()) }
		vm.close_output_port(b) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	gc_collect()
	a := vm.make_custom_textual_input_port('persistent', reader, boolean(false), boolean(false),
		boolean(false),
		read_size: 1
	) or { panic(err.msg()) }
	assert (vm.read_char(a) or { panic(err.msg()) }).whole() == `😀`
	vm.close_input_port(a) or { panic(err.msg()) }
}
