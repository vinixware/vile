module main

import arena
import math
import os
import scheme
import strconv

// This is a standalone program: keep checks active under -prod, independently
// of V's hosted test runner and its assert-unwind implementation.
fn require(ok bool, message string) {
	if !ok {
		eprintln(message)
		exit(94)
	}
}

fn host_reentry(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('host-reentry', args.len, 1, 1)!
	increment := vm.eval_alt('20+1')!
	plus := vm.lookup('+')!
	return vm.call(plus, [args[0], increment])
}

fn check_text(mut vm scheme.VM, source string, expected string) {
	value := vm.eval(source) or { panic(err) }
	actual := scheme.write(value) or { panic(err) }
	require(actual == expected, '${source}: ${actual} != ${expected}')
}

fn check_reentry_and_continuations() {
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, tai_utc_offset: 0 }) or { panic(err) }
	vm.register('host-reentry', host_reentry) or { panic(err) }
	check_text(mut vm, '(host-reentry 21)', '42')
	check_text(mut vm, '(define saved #f) (+ 100 (call/cc (lambda (k) (set! saved k) 1)))', '101')
	check_text(mut vm, '(saved 7)', '107')
	check_text(mut vm, '(saved 9)', '109')
	check_text(mut vm, '(define (sum n acc) (if (= n 0) acc (sum (- n 1) (+ acc n)))) (sum 100000 0)', '5000050000')
	check_text(mut vm, '(import (vile goops)) (define-method (g (x <number>)) (+ x 1)) (define-method (g (x <integer>)) (+ 10 (next-method))) (g 31)', '42')
	check_text(mut vm, '(define ring (read (open-input-string "#1=(λ . #1#)"))) (list (car ring) (eq? ring (cdr ring)))', '(|λ| #t)')
	second := vm.eval('(current-second)') or { panic(err) }
	now := second.as_real() or { panic(err) }
	require(now > 1_700_000_000 && now < 5_000_000_000, 'current-second must read a current realtime clock')
}

fn check_file_ports() {
	path := os.join_path(os.temp_dir(), 'vile-freestanding-${os.getpid()}.bin')
	// Serialize the path through the public writer, preserving spaces/escapes.
	literal := scheme.write(scheme.string_value(path)) or { panic(err) }
	mut vm := scheme.new()
	vm.eval('(call-with-port (open-binary-output-file ${literal}) (lambda (p) (write-bytevector #u8(0 255 206 187) p)))') or { panic(err) }
	check_text(mut vm, '(call-with-port (open-binary-input-file ${literal}) (lambda (p) (list (read-u8 p) (read-u8 p) (read-u8 p) (read-u8 p) (eof-object? (read-u8 p)))))', '(0 255 206 187 #t)')
	vm.eval('(delete-file ${literal})') or { panic(err) }
}

fn check_frontends(root string) {
	for name in ['values', 'records', 'libraries', 'macros', 'control', 'selected', 'loops'] {
		expected := os.read_file(os.join_path(root, 'scheme', 'testdata', 'frontends', '${name}.out')) or { panic(err) }
		for extension in ['scm', 'vile'] {
			mut region := arena.new()
			region.push()
			mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { panic(err) }
			value := vm.eval_file(os.join_path(root, 'scheme', 'testdata', 'frontends', '${name}.${extension}')) or { panic(err) }
			actual := scheme.write(value) or { panic(err) }
			require(actual == expected.trim_space(), '${name}.${extension}: ${actual} != ${expected}')
			region.pop()
			region.free()
		}
	}
}

fn check_big_numbers(root string) {
	mut region := arena.new()
	region.push()
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { panic(err) }
	data := os.read_file(os.join_path(root, 'scheme', 'testdata', 'bignum_cases.tsv')) or { panic(err) }
	mut count := 0
	for row in data.split_into_lines() {
		if row == '' || row[0] == `#` { continue }
		fields := row.split('\t')
		require(fields.len == 7, row)
		value := vm.eval(fields[2]) or {
			require(fields[3] == 'error', '${fields[0]}: ${err}')
			count++
			continue
		}
		require(fields[3] != 'error', '${fields[0]} unexpectedly succeeded')
		require(value.kind().str() == fields[5], '${fields[0]}: kind mismatch')
		if fields[3] == 'f64_bits' {
			bits := strconv.parse_uint(fields[6], 16, 64) or { panic(err) }
			actual := value.as_real() or { panic(err) }
			require(math.f64_bits(actual) == bits, '${fields[0]}: floating conversion mismatch')
		} else {
			actual := scheme.write(value) or { panic(err) }
			require(actual == fields[4], '${fields[0]}: ${actual} != ${fields[4]}')
		}
		count++
	}
	require(count == 1241, 'all stored independent big-number cases must run')
	region.pop()
	region.free()
}

// Match the independent Fraction/cmath fixture's existing tolerance, including
// its subnormal floor; zero cannot hide a lost finite component.
fn near_complex_component(actual f64, expected f64) bool {
	if actual == expected { return true }
	if math.is_nan(actual) || math.is_inf(actual, 0) { return false }
	return math.abs(actual - expected) <= math.max(math.abs(expected) * 4e-13, math.f64_from_bits(8))
}

fn check_complex_oracles(root string) {
	mut region := arena.new()
	region.push()
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { panic(err) }
	data := os.read_file(os.join_path(root, 'scheme', 'testdata', 'complex_cases.tsv')) or { panic(err) }
	mut count := 0
	for row in data.split_into_lines() {
		if row == '' || row[0] == `#` { continue }
		f := row.split('\t')
		require(f.len == 6, row)
		value := vm.eval(f[2]) or { panic('${f[0]}: ${err}') }
		if f[3] == 'exact' {
			actual := scheme.write(value) or { panic(err) }
			require(actual == f[4], '${f[0]}: ${actual} != ${f[4]}')
			require(value.kind().str() == f[5], '${f[0]}: wrong exact number kind')
		} else {
			re, im := value.as_complex_parts() or { panic(err) }
			real := re.as_real() or { panic(err) }
			imag := im.as_real() or { panic(err) }
			expected_re := strconv.atof64(f[4]) or { panic(err) }
			expected_im := strconv.atof64(f[5]) or { panic(err) }
			require(near_complex_component(real, expected_re), '${f[0]}: real ${real} != ${expected_re}')
			require(near_complex_component(imag, expected_im), '${f[0]}: imaginary ${imag} != ${expected_im}')
		}
		count++
	}
	require(count == 1566, 'all stored independent complex cases must run')
	region.pop()
	region.free()
}

fn check_arena_reuse() {
	mut region := arena.new()
	for _ in 0 .. 8 {
		region.push()
		check_reentry_and_continuations()
		check_file_ports()
		region.pop()
		region.reset()
		require(region.used() == 0, 'arena reset must release live allocation usage')
	}
	region.free()
}

@[manualfree]
fn check_live_environment() {
	require(os.unsetenv('FENV_VM') == 0, 'environment setup failed')
	mut region := arena.new()
	region.push()
	mut vm := scheme.new()
	check_text(mut vm, '(get-environment-variable "FENV_VM")', '#f')
	pid := os.getpid()
	before := 'before-${pid}-λ'
	after := 'after-${pid}-🙂'
	require(os.setenv('FENV_VM', before, true) == 0, 'host set failed')
	check_text(mut vm, '(define held (get-environment-variable "FENV_VM")) held', '"before-${pid}-λ"')
	require(os.setenv('FENV_VM', after, true) == 0, 'host overwrite failed')
	check_text(mut vm, '(list held (get-environment-variable "FENV_VM"))', '("before-${pid}-λ" "after-${pid}-🙂")')
	require(os.unsetenv('FENV_VM') == 0, 'host unset failed')
	check_text(mut vm, '(list held (get-environment-variable "FENV_VM"))', '("before-${pid}-λ" #f)')
	require(os.setenv('FENV_PERSIST', before, true) == 0, 'persistent host set failed')
	region.pop()
	region.free()
	mut later := scheme.new()
	check_text(mut later, '(get-environment-variable "FENV_PERSIST")', '"before-${pid}-λ"')
	require(os.unsetenv('FENV_PERSIST') == 0, 'persistent host unset failed')
}

fn check_bounded_recovery() {
	mut vm := scheme.new_bounded(scheme.Options{}, arena.ChunkLimits{
		max_live_bytes: 16 * 1024 * 1024
	}) or { panic(err) }
	defer { vm.close() or { panic(err) } }
	closure := vm.eval('(lambda () 42)') or { panic(err) }
	if _ := vm.eval('(make-bytevector 33554432)') {
		panic('oversized bytevector exceeded the arena limit')
	} else {
		if err is scheme.ResourceLimitRequest {
			require(err.kind == .vm_chunk_bytes, 'wrong arena limit failure')
		} else {
			panic(err)
		}
	}
	result := vm.call(closure, []) or { panic(err) }
	require((result.as_integer() or { panic(err) }) == 42, 'saved closure failed after allocation denial')
}

fn main() {
	require(os.args.len == 2, 'pass the Vile source directory')
	check_live_environment()
	check_arena_reuse()
	check_bounded_recovery()
	check_frontends(os.args[1])
	check_big_numbers(os.args[1])
	check_complex_oracles(os.args[1])
	println('freestanding embedding passed')
}
