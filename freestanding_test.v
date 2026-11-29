module main

import os
import time
import encoding.binary as endian

struct FreestandingCliCase {
	args   []string
	output string
	status int
}

fn require_standalone_binary(path string) ! {
	$if macos && amd64 {
		bytes := os.read_bytes(path)!
		assert bytes.len >= 32
		assert endian.little_endian_u32_at(bytes, 0) == 0xfeedfacf
		assert endian.little_endian_u32_at(bytes, 12) == 2, 'expected a Mach-O executable'
		assert endian.little_endian_u32_at(bytes, 24) & 4 == 0, 'a standalone executable must not require dyld'
		count := endian.little_endian_u32_at(bytes, 16)
		commands_size := endian.little_endian_u32_at(bytes, 20)
		assert u64(commands_size) <= u64(bytes.len - 32)
		mut offset := 32
		mut entries := 0
		for _ in 0 .. count {
			assert offset + 8 <= 32 + commands_size
			kind := endian.little_endian_u32_at(bytes, offset)
			size := endian.little_endian_u32_at(bytes, offset + 4)
			assert size >= 8 && u64(size) <= u64(32 + commands_size - offset)
			// All dylib loading commands, including weak/reexport/upward variants.
			assert kind !in [u32(0xc), 0xe, 0x80000018, 0x8000001f, 0x20, 0x80000023], 'a freestanding Mach-O must not load libraries or an interpreter'
			if kind == 5 { entries++ } // LC_UNIXTHREAD supplies the raw entry point.
			if kind == 0xb { // LC_DYSYMTAB declares the undefined-symbol range.
				assert size >= 80
				assert endian.little_endian_u32_at(bytes, offset + 28) == 0, 'a freestanding Mach-O must not import runtime symbols'
			}
			offset += int(size)
		}
		assert offset == 32 + commands_size && entries == 1
		return
	}

	$if !linux {
		return
	}
	bytes := os.read_bytes(path)!
	assert bytes.len >= 64 && bytes[..4] == [u8(0x7f), `E`, `L`, `F`]
	assert bytes[4] == 2 && bytes[5] == 1
	start := int(endian.little_endian_u64_at(bytes, 32))
	stride := int(endian.little_endian_u16_at(bytes, 54))
	count := int(endian.little_endian_u16_at(bytes, 56))
	for i in 0 .. count {
		entry := start + stride * i
		assert entry >= 0 && entry + 56 <= bytes.len
		kind := endian.little_endian_u32_at(bytes, entry)
		assert kind != 3, 'a freestanding Linux binary must not need an ELF interpreter'
		if kind == 2 {
			offset := int(endian.little_endian_u64_at(bytes, entry + 8))
			size := int(endian.little_endian_u64_at(bytes, entry + 32))
			assert offset >= 0 && size >= 0 && offset + size <= bytes.len
			for j := 0; j + 16 <= size; j += 16 {
				assert endian.little_endian_u64_at(bytes, offset + j) != 1, 'a freestanding Linux binary must not load shared libraries'
			}
		}
	}
}

// All executed fixtures have bounded output. A runtime regression must fail the
// integration test rather than leave a blocked standalone process behind.
fn run_freestanding_program(command []string) os.Result {
	mut child := os.new_process(command[0])
	child.set_args(command[1..])
	child.set_redirect_stdio_merged()
	child.run()
	defer { child.close() }
	deadline := time.sys_mono_now() + u64(10 * time.second)
	for child.is_alive() && time.sys_mono_now() < deadline {
		time.sleep(5 * time.millisecond)
	}
	timed_out := child.is_alive()
	if timed_out { child.signal_kill() }
	child.wait()
	message := child.stdout_slurp()
	assert !timed_out, 'standalone program timed out: ${command}: ${message}'
	return os.Result{ exit_code: child.code, output: message }
}

fn test_freestanding_cli_and_embedded_runtime() ! {
	$if (!linux && !macos) || (!amd64 && !arm64) {
		return
	}
	root := @VMODROOT
	work := os.join_path(os.vtmp_dir(), 'vile_freestanding_${os.getpid()}')
	os.mkdir_all(work)!
	defer { os.rmdir_all(work) or {} }
	for production in [false, true] {
		mut flags := [@VEXE, '-new-compiler', '-no-retry-compilation', '-cc', 'clang', '-freestanding',
			'-gc', 'none']
		source_path := os.getenv('VILE_TEST_VPATH')
		if source_path != '' { flags << ['-path', source_path] }
		if production { flags << '-prod' }
		binary := os.join_path(work, 'vile-${production}')
		mut cli_command := flags.clone()
		cli_command << ['-o', binary, os.join_path(root, 'main.v')]
		cli := os.exec(cli_command)
		assert cli.exit_code == 0, cli.output
		require_standalone_binary(binary)!
		for case in [
			FreestandingCliCase{ args: ['-s', '-e', '(+ 20 22)'], output: '42' },
			FreestandingCliCase{ args: ['-v', '-e', '"hello " + "λ"'], output: '"hello λ"' },
			FreestandingCliCase{
				args:   ['-s', '-e',
					'(import (scheme base)) (list (bytevector-u8-ref #u8(1 255) 1) (vector-ref #(20 22) 1))']
				output: '(255 22)'
			},
			FreestandingCliCase{ args: ['-s', '-e', '(exit 7)'], status: 7 },
			FreestandingCliCase{ args: ['-s', '-e', '(emergency-exit 9)'], status: 9 },
		] {
			mut run_command := [binary]
			run_command << case.args
			result := run_freestanding_program(run_command)
			assert result.exit_code == case.status, result.output
			assert result.output.trim_space() == case.output, result.output
		}
		program := os.join_path(work, 'with spaces.vile')
		os.write_file(program, 'display(20+22)\nnewline()')!
		file_run := run_freestanding_program([binary, program])
		assert file_run.exit_code == 0 && file_run.output == '42\n', file_run.output
		// Resolve a directory symlink before `..`, then resolve includes from
		// that canonical source directory. The lexical destination is a decoy.
		tree := os.join_path(work, 'paths-${production}')
		os.mkdir_all(os.join_path(tree, 'real', 'inner'))!
		os.symlink('real/inner', os.join_path(tree, 'link'))!
		os.write_file(os.join_path(tree, 'entry.scm'), '(display 17) (newline)')!
		os.write_file(os.join_path(tree, 'real', 'datum.scm'), '(define value 41)')!
		os.write_file(os.join_path(tree, 'real', 'entry.scm'),
			'(include "datum.scm") (display (+ value 1)) (newline)')!
		linked := run_freestanding_program([binary, '-s', os.join_path(tree, 'link') + '/../entry.scm'])
		assert linked.exit_code == 0 && linked.output == '42\n', linked.output
		broken := run_freestanding_program([binary, '-s', '-e', '(car 3)'])
		assert broken.exit_code == 1 && broken.output.contains('pair'), broken.output

		host := os.join_path(work, 'host-${production}')
		mut host_command := flags.clone()
		host_command << ['-o', host, os.join_path(root, 'tests', 'freestanding_host', 'main.v')]
		built := os.exec(host_command)
		assert built.exit_code == 0, built.output
		require_standalone_binary(host)!
		ran := run_freestanding_program([host, root])
		assert ran.exit_code == 0, ran.output
		assert ran.output == 'freestanding embedding passed\n', ran.output

		// The existing context host uses standard V channels/timers and a native
		// cancellation thread outside its VM arena.
		context_host := os.join_path(work, 'context-${production}')
		mut context_command := flags.clone()
		context_command << ['-o', context_host,
			os.join_path(root, 'examples', 'context_host', 'main.v')]
		context_built := os.exec(context_command)
		assert context_built.exit_code == 0, context_built.output
		require_standalone_binary(context_host)!
		canceled := run_freestanding_program([context_host])
		assert canceled.exit_code == 0, canceled.output
		assert canceled.output.contains('deadline exceeded'), canceled.output
	}
}
