#!/usr/bin/env -S v run

// Build both implementations into one executable with identical compiler flags.
// Blip is read from a local checkout; this script never writes into that tree.
import os
import strconv
import time

fn positive_argument(text string, name string) !int {
	value := strconv.parse_int(text, 10, 32)!
	if value < 1 {
		return error('${name} must be positive')
	}
	return int(value)
}

fn main() {
	usage := 'Usage: v run bench/compare_blip.vsh [bytes=65536] [samples=7] [blip_path=~/git/blip] [--dev]'
	mut positional := []string{}
	mut production := true
	for arg in os.args[1..] {
		if arg in ['--help', '-h'] {
			println(usage)
			return
		}
		if arg == '--dev' {
			production = false
		} else {
			positional << arg
		}
	}
	if positional.len > 3 {
		eprintln(usage)
		exit(1)
	}
	size := positive_argument(if positional.len > 0 { positional[0] } else { '65536' }, 'bytes') or {
		eprintln('invalid bytes: ${err}')
		exit(1)
	}
	samples := positive_argument(if positional.len > 1 { positional[1] } else { '7' }, 'samples') or {
		eprintln('invalid samples: ${err}')
		exit(1)
	}
	if samples > 101 {
		eprintln('samples must be between 1 and 101')
		exit(1)
	}
	blip_path := os.real_path(if positional.len > 2 {
		os.expand_tilde_to_home(positional[2])
	} else {
		os.join_path(os.home_dir(), 'git', 'blip')
	})
	if !os.is_file(os.join_path(blip_path, 'vlib', 'blip', 'reader', 'mod.v')) {
		eprintln('Blip reader not found in ${blip_path}; pass the checkout as the third argument')
		exit(1)
	}
	compare(blip_path, size, samples, production) or {
		eprintln(err)
		exit(1)
	}
}

fn compare(blip_path string, size int, samples int, production bool) ! {
	root := @VMODROOT
	benchmark_dir := os.join_path(os.temp_dir(), 'vile-vs-blip-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir(benchmark_dir)!
	defer {
		os.rmdir_all(benchmark_dir) or { eprintln('could not remove ${benchmark_dir}: ${err}') }
	}
	binary := os.join_path(benchmark_dir, 'compare_blip' + $if windows { '.exe' } $else { '' })
	module_path := '${root}|${blip_path}|@vlib|@vmodules'
	mode := if production { '-prod' } else { '' }
	version := os.exec([@VEXE, 'version'])
	if version.exit_code != 0 {
		return error(version.output)
	}
	println('Compiler: ${version.output.trim_space()}')
	println('Flags: -cc gcc ${mode}')
	println('Blip source: ${blip_path}')
	revision := os.exec(['git', '-C', blip_path, 'rev-parse', '--short', 'HEAD'])
	if revision.exit_code == 0 {
		println('Blip HEAD: ${revision.output.trim_space()} (uses working-tree source)')
	}
	println('Building comparison...')
	// Blip requires V3 module resolution; refuse a fallback to another backend.
	os.setenv('V_MACOS_V3_NO_FALLBACK', '1', true)
	mut command := [@VEXE, '-cc', 'gcc']
	if production {
		command << '-prod'
	}
	command << ['-path', module_path, '-o', binary, os.join_path(root, 'bench', 'compare')]
	built := os.exec(command)
	if built.exit_code != 0 {
		return error(built.output)
	}
	result := os.exec([binary, size.str(), samples.str()])
	print(result.output)
	if result.exit_code != 0 {
		return error('comparison exited with status ${result.exit_code}')
	}
}
