module main

import flag
import lexer
import os
import reader
import scheme
import strings

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}

fn run() ! {
	mut flags := flag.new_flag_parser(os.args)
	flags.application('vile')
	flags.version('0.0.0')
	flags.description('A minimal Scheme interpreter. With no file, start a REPL; EOF exits.')
	flags.usage_example('vile [options] [file.scm|file.vile|-] [arguments ...]')
	flags.skip_executable()
	flags.stop_on_first_non_flag('--eval', '-e', '--max-steps')
	expressions := flags.string_multi('eval', `e`, 'Evaluate an expression and print its result; may be repeated.')
	max_steps := flags.int('max-steps', 0, 0, 'Execution budget per evaluation; 0 disables the limit.')
	tokens := flags.bool('tokens', 0, false, 'Print tokens instead of evaluating a file.')
	read := flags.bool('read', 0, false, 'Print reader output instead of evaluating a file.')
	force_vile := flags.bool('vile', `v`, false, 'Force Vile syntax; .vile files select it automatically.')
	force_scheme := flags.bool('scheme', `s`, false, 'Force Scheme syntax, overriding the file extension.')
	mut native_execution := false
	$if vile_native ? {
		native_execution = flags.bool('native', 0, false, 'Compile eligible calls for repeated execution.')
	}
	files := flags.finalize()!
	if max_steps < 0 { return error('--max-steps must be nonnegative') }
	if force_vile && force_scheme { return error('--vile and --scheme are mutually exclusive') }
	if (tokens && read) || (expressions.len > 0 && (tokens || read)) {
		return error('choose one input mode: --eval, --tokens, --read, or a file')
	}
	if (tokens || read) && files.len != 1 {
		return error('--tokens and --read require exactly one file (or - for stdin)')
	}
	if tokens || read {
		path := files[0]
		file_vile := force_vile || (!force_scheme && os.file_ext(path) == '.vile')
		source := if path == '-' { os.get_raw_lines_joined() } else { os.read_file(path)! }
		inspect_source(source, read, file_vile) or { return error('${path}:${err}') }
		return
	}
	program := CliProgram{ files: files, expressions: expressions, force_vile: force_vile, force_scheme: force_scheme, native_execution: native_execution }
	mut program_args := if expressions.len == 0 && files.len > 0 { files } else { [os.args[0]] }
	if expressions.len > 0 || files.len == 0 { program_args << files }
	mut vm := cli_vm_with_native(max_steps, program_args, program.native_execution)!
	mut status := i64(0)
	$if vile_native ? {
		if program.native_execution {
			result := vm.with_native_execution(fn [program] (mut vm scheme.VM) !scheme.Value {
				return execute_cli(mut vm, program)
			}) or {
				if err is scheme.ExitRequest {
					scheme.terminate_process(mut vm, err)!
					return
				}
				return err
			}
			status = result.as_integer()!
		} else {
			status = execute_cli(mut vm, program)!.as_integer()!
		}
	} $else {
		status = execute_cli(mut vm, program)!.as_integer()!
	}
	if status != 0 { exit(int(status)) }
}

struct CliProgram {
	files            []string
	expressions      []string
	force_vile       bool
	force_scheme     bool
	native_execution bool
}

fn execute_cli(mut vm scheme.VM, program CliProgram) !scheme.Value {
	if program.expressions.len == 0 && program.files.len > 0 {
		path := program.files[0]
		file_vile := program.force_vile || (!program.force_scheme && os.file_ext(path) == '.vile')
		if path == '-' {
			mut read_state := scheme.SourceReadState{}
			evaluate(mut vm, os.get_raw_lines_joined(), file_vile, mut read_state) or {
				if err is scheme.ExitRequest { return err }
				return error('${path}:${err}')
			}
		} else {
			vm.eval_file_as(path, if file_vile { .vile } else { .scheme })!
		}
		return scheme.integer(0)
	}
	writer := vm.lookup('write')!
	output := vm.current_output_port()!
	if program.expressions.len > 0 {
		mut read_state := scheme.SourceReadState{}
		for source in program.expressions {
			value := evaluate(mut vm, source, program.force_vile, mut read_state) or {
				if err is scheme.ExitRequest { return err }
				return error('<eval>:${err}')
			}
			print_result(mut vm, writer, output, value)!
		}
		return scheme.integer(0)
	}
	return scheme.integer(repl(mut vm, program.force_vile, writer, output)!)
}

fn cli_vm(max_steps int, program_args []string) !&scheme.VM {
	return cli_vm_with_native(max_steps, program_args, false)
}

fn cli_vm_with_native(max_steps int, program_args []string, native_execution bool) !&scheme.VM {
	return scheme.new_with_options(scheme.Options{
		max_steps:    max_steps
		max_frames:   0
		arguments:    program_args
		exit_handler: if native_execution { cli_deferred_exit } else { scheme.terminate_process }
	})
}

// The native host scope closes code handles before the process terminates.
fn cli_deferred_exit(mut _vm scheme.VM, _request scheme.ExitRequest) ! {}

fn evaluate(mut vm scheme.VM, source string, alt bool, mut state scheme.SourceReadState) !scheme.Value {
	return vm.eval_with_read_state(source, if alt { .vile } else { .scheme }, mut state)
}

fn incomplete_source(failure IError) bool {
	cause := reader.failure_cause(failure)
	if cause is reader.ReadError { return cause.incomplete }
	if cause is lexer.LexError { return cause.incomplete }
	return false
}

fn print_result(mut vm scheme.VM, writer scheme.Value, output scheme.Value, value scheme.Value) ! {
	if value.kind() != .unspecified {
		vm.call(writer, [value, output])!
		println('')
	}
}

fn repl(mut vm scheme.VM, alt bool, writer scheme.Value, output scheme.Value) !int {
	interactive := os.is_atty(0) == 1
	input := vm.current_input_port() or {
		if err is scheme.ExitRequest { return err }
		eprintln(err)
		return 1
	}
	mut source := strings.new_builder(128)
	defer { unsafe { source.free() } }
	mut status := 0
	mut read_state := scheme.SourceReadState{}
	for {
		if interactive {
			eprint(if source.len == 0 { '> ' } else { '... ' })
			flush_stderr()
		}
		got := vm.append_source_line(input, mut source) or {
			if err is scheme.ExitRequest { return err }
			eprintln(err)
			return 1
		}
		if !got {
			if interactive { eprintln('') }
			break
		}
		// Evaluation stages its own durable source before the builder is reused.
		value := evaluate(mut vm, unsafe { tos(source.data, source.len) }, alt, mut read_state) or {
			if err is scheme.ExitRequest { return err }
			if incomplete_source(err) { continue }
			eprintln('<stdin>:${err}')
			if !interactive { status = 1 }
			source.clear()
			continue
		}
		print_result(mut vm, writer, output, value) or {
			if err is scheme.ExitRequest { return err }
			eprintln(err)
			if !interactive { status = 1 }
		}
		source.clear()
	}
	if source.len != 0 {
		evaluate(mut vm, unsafe { tos(source.data, source.len) }, alt, mut read_state) or {
			if err is scheme.ExitRequest { return err }
			eprintln('<stdin>:${err}')
		}
		return 1
	}
	return status
}

fn inspect_source(source string, read bool, alt bool) ! {
	if read {
		doc := if alt { reader.read_alt(source)! } else { reader.read_all(source)! }
		for form in doc.forms { println(doc.arena.write(form)!) }
		return
	}
	if alt {
		mut scanner := lexer.new_alt_scanner(source)!
		for {
			token := scanner.next()!
			text := token.text(source).replace('\\', '\\\\').replace('\r', '\\r').replace('\n', '\\n').replace('\t', '\\t')
			kind := if token.brace {
				if token.span.kind == .lparen { 'lbrace' } else { 'rbrace' }
			} else if token.bracket {
				if token.span.kind == .lparen { 'lbracket' } else { 'rbracket' }
			} else if token.operator {
				'operator'
			} else {
				token.span.kind.str()
			}
			println('${token.span.line}:${token.span.column}\t${kind}\t${text}')
			if token.span.kind == .eof { break }
		}
		return
	}
	mut scanner := lexer.new_scanner(source)!
	for {
		token := scanner.next()!
		text := token.text(source).replace('\\', '\\\\').replace('\r', '\\r').replace('\n', '\\n').replace('\t', '\\t')
		println('${token.line}:${token.column}\t${token.kind}\t${text}')
		if token.kind == .eof { break }
	}
}
