module scheme

fn print_graph(source string) Value {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_shared_printer_handles_pair_vector_and_mixed_cycles() {
	for source, expected in {
		'(define x (list 1)) (set-cdr! x x) x':                         '#0=(1 . #0#)'
		'(define x (cons 1 2)) (set-car! x x) x':                       '#0=(#0# . 2)'
		'(define x (vector 1)) (vector-set! x 0 x) x':                  '#0=#(#0#)'
		'(define x (list 1 2 3)) (set-cdr! (cddr x) x) x':              '#0=(1 2 3 . #0#)'
		'(define x (cons 1 2)) (define y (vector x)) (set-cdr! x y) x': '#0=(1 . #(#0#))'
	} {
		value := print_graph(source)
		for _ in 0 .. 3 {
			gc_collect()
			assert write(value) or { panic(err) } == expected, source
			assert write_shared(value) or { panic(err) } == expected, source
			assert display(value) or { panic(err) } == expected, source
			if _ := write_simple(value) {
				assert false, source
			} else {
				assert err is EvalError
			}
		}
	}
}

fn test_normal_write_avoids_labels_for_acyclic_shared_structure() {
	for source, expected in {
		'(define x (list 1 2)) (list x x)':                     '(#0=(1 2) #0#)'
		'(define x (vector 1 2)) (list x x)':                   '(#0=#(1 2) #0#)'
		'(define tail (list 2 3)) (list (cons 1 tail) tail)':   '((1 . #0=(2 3)) #0#)'
		'(define x (list 2 3)) (vector x (cons 1 x) x)':        '#(#0=(2 3) (1 . #0#) #0#)'
		'(define x (list 2)) (define y (cons x x)) (list y y)': '(#0=(#1=(2) . #1#) #0#)'
	} {
		value := print_graph(source)
		ordinary := write(value) or { panic(err) }
		assert !ordinary.contains('#0='), ordinary
		assert write_simple(value) or { panic(err) } == ordinary
		assert write_shared(value) or { panic(err) } == expected, source
	}
}

fn test_labels_are_local_to_each_call_and_can_coexist_in_separate_cycles() {
	value := print_graph('(define x (list 1)) (set-cdr! x x)
		(define y (vector 2)) (vector-set! y 0 y) (list x y x y)')
	for _ in 0 .. 3 {
		assert write(value) or { panic(err) } == '(#0=(1 . #0#) #1=#(#1#) #0# #1#)'
		assert write_shared(value) or { panic(err) } == '(#0=(1 . #0#) #1=#(#1#) #0# #1#)'
		gc_collect()
	}
}

fn test_flat_list_printing_keeps_the_existing_iterative_behavior() {
	value := print_graph('(make-list 100000 1)')
	expected := '(' + '1 '.repeat(99999) + '1)'
	assert write(value) or { panic(err) } == expected
	assert write_simple(value) or { panic(err) } == expected
	assert write_shared(value) or { panic(err) } == expected
}

fn test_shared_display_keeps_string_and_character_rules_and_opaque_records() {
	value := print_graph('(define x (list "hello" #\\a)) (set-cdr! (cdr x) x) x')
	assert write(value) or { panic(err) } == '#0=("hello" #\\a . #0#)'
	assert display(value) or { panic(err) } == '#0=(hello a . #0#)'
	for source in ['\'("a" . #\\b)', "'#(1 2)", '(bytevector 0 255)', '(string-copy "a")',
		'(define-record-type <r> (make-r next) r? (next next set-next!)) (define r (make-r #f)) (set-next! r r) r'] {
		v := print_graph(source)
		assert write_shared(v) or { panic(err) } == write(v) or { panic(err) }
	}
}

fn test_shared_port_writers_and_both_frontends_use_current_ports_and_validate_modes() {
	mut vm := new()
	assert write(vm.eval('(import (scheme write))
		(define p (open-output-string)) (define x (list 1)) (set-cdr! x x)
		(write-shared x p) (get-output-string p)') or { panic(err) }) or { panic(err) } == '"#0=(1 . #0#)"'
	assert vm.eval_alt('p:=open-output-string()\nx:=[1,2]\nwrite-shared([x,x],p)\nget-output-string(p)') or { panic(err) }.as_string() or { panic(err) } == '#(#0=#(1 2) #0#)'
	assert vm.eval('(define p (open-output-string)) (parameterize ((current-output-port p)) (write-simple (list 1 2))) (get-output-string p)') or { panic(err) }.as_string() or { panic(err) } == '(1 2)'
	vm.eval('(define cycle (list 1)) (set-cdr! cycle cycle)') or { panic(err) }
	for source in ['(write-simple cycle (open-output-string))', '(write-shared)', '(write-simple 1 2 3)',
		'(write-shared 1 (open-output-bytevector))', '(write-simple 1 (open-input-string ""))',
		'(define p (open-output-string)) (close-port p) (write-shared x p)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
}

fn test_shared_output_handles_empty_vectors_literal_sharing_and_noncyclic_prefixes() {
	for source, expected in {
		'(define x (vector)) (vector x x)':                      '#(#0=#() #0#)'
		"(define x '(1 2)) (vector x x)":                        '#(#0=(1 2) #0#)'
		"(define x '#(1 2)) (list x x)":                         '(#0=#(1 2) #0#)'
		'(define x (list 2 3)) (set-cdr! (cdr x) x) (cons 1 x)': '(1 . #0=(2 3 . #0#))'
	} {
		v := print_graph(source)
		assert write_shared(v) or { panic(err) } == expected, source
	}
	v := print_graph("(define x '(1 2)) (vector x x)")
	assert write(v) or { panic(err) } == '#((1 2) (1 2))'
}

fn test_simple_writer_errors_preserve_port_contents_and_source_positions() {
	mut vm := new()
	vm.eval('(define p (open-output-string)) (display "prefix" p)
		(define x (list 1)) (set-cdr! x x)') or { panic(err) }
	if _ := vm.eval('\n(write-simple x p)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 1
			assert err.message == 'cannot print circular data'
		}
	}
	assert vm.eval('(get-output-string p)') or { panic(err) }.as_string() or { panic(err) } == 'prefix'
	vm.eval('(write-shared x p)') or { panic(err) }
	assert vm.eval('(get-output-string p)') or { panic(err) }.as_string() or { panic(err) } == 'prefix#0=(1 . #0#)'
	assert vm.active.len == 0
}

@[heap]
struct SharedControlWriter {
	vm &VM
mut:
	bytes []u8
}

fn (mut writer SharedControlWriter) write(bytes []u8) !int {
	writer.bytes << bytes
	writer.vm.eval('(escape 42)')!
	return bytes.len
}

fn test_new_writer_procedures_preserve_native_continuation_transfers_and_port_guards() {
	for name in ['write-shared', 'write-simple'] {
		mut vm := new()
		mut sink := &SharedControlWriter{ vm: vm }
		port := vm.output_port(sink) or { panic(err) }
		vm.set_output_port(port) or { panic(err) }
		assert vm.eval('(define escape #f)
			(call/cc (lambda (k) (set! escape k) (${name} (list 1 2)) 0))') or { panic(err) }.as_integer() or { panic(err) } == 42
		assert sink.bytes.bytestr() == '(1 2)'
		assert !port.output_pointer().busy && !port.output_pointer().closed
		assert vm.active.len == 0
	}
}

fn test_host_formatted_strings_own_their_bytes_after_values_mutate_or_are_collected() {
	mut vm := new()
	value := vm.eval('(define text (string-copy "original")) (define x (list text)) (list x x)') or { panic(err) }
	formatted := write_shared(value) or { panic(err) }
	vm.eval('(string-fill! text #\\x) (set-car! x 42)') or { panic(err) }
	gc_collect()
	assert formatted == '(#0=("original") #0#)'
	assert write_shared(value) or { panic(err) } == '(#0=(42) #0#)'
}
