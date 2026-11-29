module scheme

import os
import time

fn load_test_dir() string {
	dir := os.join_path(os.temp_dir(), 'vile-load-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(dir) or { panic(err) }
	return dir
}

fn load_literal(path string) string {
	return write(string_value(path)) or { panic(err) }
}

fn test_load_installs_definitions_and_returns_unspecified() {
	dir := load_test_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'config.scm')
	os.write_file(path, '(define answer 42)') or { panic(err) }
	mut vm := new()
	assert vm.eval('(load ${load_literal(path)})') or { panic(err) }.kind() == .unspecified
	assert vm.lookup('answer') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_loaded_macros_are_available_to_later_forms_and_top_level_begins() {
	dir := load_test_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'macros.scm')
	os.write_file(path, '(define-syntax answer (syntax-rules () ((_ x) (+ x 1))))') or { panic(err) }
	for source in ['(load ${load_literal(path)}) (answer 41)',
		'(begin (load ${load_literal(path)}) (answer 41))',
		'(eval (quote (begin (load ${load_literal(path)}) (answer 41))) (interaction-environment))',
		'(define-syntax run (syntax-rules () ((_ path) (begin (load path) (answer 41))))) (run ${load_literal(path)})'] {
		mut vm := new()
		assert vm.eval(source) or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_load_and_include_follow_directory_symlinks_before_parent_components() {
	$if windows {
		return
	} // Creating symlinks may require privileges on Windows.
	dir := load_test_dir()
	defer { os.rmdir_all(dir) or {} }
	os.mkdir_all(os.join_path(dir, 'real', 'inner')) or { panic(err) }
	os.symlink('real/inner', os.join_path(dir, 'link')) or { panic(err) }
	os.write_file(os.join_path(dir, 'real', 'datum.scm'), '(define value 41)') or { panic(err) }
	for extension in ['scm', 'vile'] {
		entry := if extension == 'scm' {
			'(include "datum.scm") (+ value 1)'
		} else {
			'include("datum.scm")\nvalue + 1'
		}
		actual := os.join_path(dir, 'real', 'entry.${extension}')
		os.write_file(actual, entry) or { panic(err) }
		os.write_file(os.join_path(dir, 'entry.${extension}'), '17') or { panic(err) }
		mut direct := new()
		result := direct.eval_file(os.join_path(dir, 'link') + '/../entry.${extension}') or { panic(err) }
		assert result.as_integer() or { panic(err) } == 42
		definition := if extension == 'scm' { '(define result 42)' } else { 'result := 42' }
		decoy := if extension == 'scm' { '(define result 17)' } else { 'result := 17' }
		os.write_file(os.join_path(dir, 'real', 'defs.${extension}'), definition) or { panic(err) }
		os.write_file(os.join_path(dir, 'defs.${extension}'), decoy) or { panic(err) }
		source := if extension == 'scm' {
			'(load "link/../defs.scm") result'
		} else {
			'load("link/../defs.vile")\nresult'
		}
		path := os.join_path(dir, 'start.${extension}')
		os.write_file(path, source) or { panic(err) }
		mut loaded := new()
		answer := loaded.eval_file(path) or { panic(err) }
		assert answer.as_integer() or { panic(err) } == 42
	}
}
