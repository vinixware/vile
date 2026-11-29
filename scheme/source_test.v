module scheme

import os
import reader
import time

fn source_fixture_dir() string {
	dir := os.join_path(os.temp_dir(), 'vile-source-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(dir) or { panic(err) }
	return dir
}

fn source_literal(path string) string {
	return write(string_value(path)) or { panic(err) }
}

fn test_source_files_resolve_nested_loads_and_closure_loads_from_their_origin() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	os.mkdir_all(os.join_path(dir, 'sub')) or { panic(err) }
	entry := os.join_path(dir, 'entry.scm')
	os.write_file(entry, '(load "settings.vile") (load "sub/helper.scm") (+ x y z)') or { panic(err) }
	os.write_file(os.join_path(dir, 'settings.vile'), 'x:=20\ny:=21') or { panic(err) }
	os.write_file(os.join_path(dir, 'sub/helper.scm'), '(load "../more.scm") (define (load-again) (load "../later.vile"))') or { panic(err) }
	os.write_file(os.join_path(dir, 'more.scm'), '(define z 1)') or { panic(err) }
	os.write_file(os.join_path(dir, 'later.vile'), 'later:=99') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(entry) or { panic(err) }.as_integer() or { panic(err) } == 42
	gc_collect()
	vm.call(vm.lookup('load-again') or { panic(err) }, []) or { panic(err) }
	assert vm.lookup('later') or { panic(err) }.as_integer() or { panic(err) } == 99
	// Scheme eval inherits its source file for relative loads too.
	os.write_file(entry, '(eval (quote (load "later.vile")) (interaction-environment)) later') or { panic(err) }
	assert vm.eval_file(entry) or { panic(err) }.as_integer() or { panic(err) } == 99
}

fn test_source_frontend_detection_overrides_and_names_with_quotes() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	mut vm := new()
	for name in ['program.scm', 'program.txt', "code ' quoted.scm"] {
		path := os.join_path(dir, name)
		os.write_file(path, '(+ 20 22)') or { panic(err) }
		assert vm.eval_file(path) or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	wrong_scheme := os.join_path(dir, 'forced.scm')
	os.write_file(wrong_scheme, 'x:=20\nx+22') or { panic(err) }
	assert vm.eval_file_as(wrong_scheme, .vile) or { panic(err) }.as_integer() or { panic(err) } == 42
	wrong_vile := os.join_path(dir, 'forced.vile')
	os.write_file(wrong_vile, '(+ 20 22)') or { panic(err) }
	assert vm.eval_file_as(wrong_vile, .scheme) or { panic(err) }.as_integer() or { panic(err) } == 42
	path := os.join_path(dir, "settings ' quoted.vile")
	os.write_file(path, 'answer:=42') or { panic(err) }
	vm.eval_alt('load(${source_literal(path)})') or { panic(err) }
	assert vm.lookup('answer') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_source_errors_include_the_original_file_and_parse_before_side_effects() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'bad.scm')
	mut vm := new()
	for source in ['(define untouched 1)\n(', '(define untouched 1)\n"unterminated'] {
		os.write_file(path, source) or { panic(err) }
		if _ := vm.eval('(load ${source_literal(path)})') {
			assert false
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.source_path == path && err.line == 2
			}
		}
		if _ := vm.lookup('untouched') {
			assert false
		}
	}
	os.write_file(path, '(define kept 42)\n  (+ kept #f)') or { panic(err) }
	if _ := vm.eval_file(path) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == path && err.line == 2 && err.column == 3
		}
	}
	assert vm.lookup('kept') or { panic(err) }.as_integer() or { panic(err) } == 42
	for name in ['', 'bad\x00name', os.join_path(dir, 'missing.scm')] {
		if _ := vm.eval_file(name) {
			assert false
		}
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_saved_file_closures_keep_their_source_filename_in_later_calls() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'saved.scm')
	os.write_file(path, '(define (saved)\n  (+ 1 #f))') or { panic(err) }
	mut vm := new()
	filename := path.clone()
	vm.eval_file(filename) or { panic(err) }
	unsafe { filename.free() }
	os.rm(path) or { panic(err) }
	gc_collect()
	if _ := vm.eval('(saved)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == path && err.line == 2 && err.column == 3
		}
	}
}

fn test_source_continuation_reentry_resumes_remaining_forms_without_rereading() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'resume.scm')
	os.write_file(path, '(define visits 0) (define saved #f)
		(define n (call/cc (lambda (k) (set! saved k) 1)))
		(set! visits (+ visits 1)) (+ n 40)') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(path) or { panic(err) }.as_integer() or { panic(err) } == 41
	saved := vm.lookup('saved') or { panic(err) }
	os.rm(path) or { panic(err) }
	for n in [2, 3] {
		gc_collect()
		assert vm.call(saved, [integer(n)]) or { panic(err) }.as_integer() or { panic(err) } == n + 40
		assert vm.lookup('visits') or { panic(err) }.as_integer() or { panic(err) } == n
	}
}

fn test_load_respects_dynamic_wind_and_can_escape_a_reentrant_host_entry() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'escape.scm')
	os.write_file(path, '(escape 42) (set! after-escape #t)') or { panic(err) }
	mut vm := new()
	vm.register('host-load', fn [path] (mut vm VM, _args []Value) !Value {
		return vm.eval_file(path)
	}) or { panic(err) }
	result := vm.eval('(define escape #f) (define after-escape #f) (define trace (list))
		(call/cc (lambda (k) (set! escape k)
		  (dynamic-wind (lambda () (set! trace (cons 1 trace))) host-load
		    (lambda () (set! trace (cons 2 trace))))))') or { panic(err) }
	assert result.as_integer() or { panic(err) } == 42
	assert write(vm.lookup('trace') or { panic(err) }) or { panic(err) } == '(2 1)'
	assert !vm.lookup('after-escape') or { panic(err) }.as_boolean() or { panic(err) }
	assert vm.active.len == 0
}

fn test_load_optional_environment_owner_checks_and_argument_validation() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'data.scm')
	os.write_file(path, '(define answer 42)') or { panic(err) }
	mut vm := new()
	assert vm.eval('(load ${source_literal(path)} (interaction-environment))') or { panic(err) }.kind() == .unspecified
	assert vm.lookup('answer') or { panic(err) }.as_integer() or { panic(err) } == 42
	mut other := new()
	vm.define('foreign', other.report_environment(5) or { panic(err) }) or { panic(err) }
	for source in ['(load)', '(load 42)', '(load ${source_literal(path)} #f)',
		'(load ${source_literal(path)} foreign)', '(load ${source_literal(path)} #f #f)',
		'(load ${source_literal(path)} (scheme-report-environment 5))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_staged_macro_expansion_budget_is_shared_across_forms_and_begins() {
	mut vm := new_with_options(Options{ max_steps: 0, max_expansions: 5 }) or { panic(err) }
	vm.eval('(define-syntax m (syntax-rules () ((_) 42)))') or { panic(err) }
	for source in ['(m) '.repeat(6), '(begin ' + '(m) '.repeat(6) + ')'] {
		if _ := vm.eval(source) {
			assert false
		} else {
			assert err.msg().contains('macro expansion limit exceeded')
		}
	}
	assert vm.eval('(m)') or { panic(err) }.as_integer() or { panic(err) } == 42
	mut bounded := new_with_options(Options{ max_steps: 100, max_expansions: 0 }) or { panic(err) }
	bounded.eval('(define-syntax forever (syntax-rules () ((_) (begin (forever)))))') or { panic(err) }
	if _ := bounded.eval('(forever)') {
		assert false
	} else {
		assert err.msg().contains('step limit exceeded')
	}
}

fn test_source_import_is_compact_preserves_sharing_and_does_not_change_its_parent() {
	mut parent := &Code{}
	shared := parent.syntax_list([parent.syntax_atom(integer(42), reader.no_node) or { panic(err) }], reader.no_node) or { panic(err) }
	root := parent.syntax_list([shared, shared], reader.no_node) or { panic(err) }
	for _ in 0 .. 10000 { parent.syntax_atom(integer(0), reader.no_node) or { panic(err) } }
	before := parent.generated.nodes.len
	mut code := &Code{}
	mut importer := SourceImporter{ parent: parent, code: code }
	result := importer.import_form(root) or { panic(err) }
	assert parent.generated.nodes.len == before
	assert code.generated.nodes.len < 20
	parts := code.nodes(result) or { panic(err) }
	assert parts[0] == parts[1]
	assert write(code.datum(result) or { panic(err) }) or { panic(err) } == '((42) (42))'
}

@[heap]
struct SourceCaptureWriter {
mut:
	bytes []u8
}

fn (mut sink SourceCaptureWriter) write(bytes []u8) !int {
	sink.bytes << bytes
	return bytes.len
}

fn test_load_preserves_current_ports_and_uses_the_host_writer() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'output.scm')
	os.write_file(path, '(display "loaded")') or { panic(err) }
	mut vm := new()
	mut sink := &SourceCaptureWriter{}
	out := vm.output_port(sink) or { panic(err) }
	vm.set_output_port(out) or { panic(err) }
	input := vm.current_input_port() or { panic(err) }
	vm.eval('(load ${source_literal(path)})') or { panic(err) }
	assert sink.bytes.bytestr() == 'loaded'
	assert eqv(vm.current_input_port() or { panic(err) }, input)
	assert eqv(vm.current_output_port() or { panic(err) }, out)
}

fn test_cyclic_loads_obey_vm_limits_without_recursing_on_the_native_stack() {
	dir := source_fixture_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'cycle.scm')
	os.write_file(path, '(load "cycle.scm")') or { panic(err) }
	mut vm := new_with_options(Options{ max_steps: 100, max_frames: 20 }) or { panic(err) }
	if _ := vm.eval_file(path) {
		assert false
	} else {
		assert err.msg().contains('limit exceeded')
	}
	assert vm.active.len == 0
	assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
}
