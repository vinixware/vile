module scheme

import os
import reader

pub enum PortBufferMode as u8 {
	block
	none
	line
}

// These options belong to the selected open-file-*-port constructors. The
// existing R5RS open-output-file keeps its truncate-or-create behavior.
@[params]
pub struct FilePortOptions {
pub:
	no_create   bool
	no_fail     bool
	no_truncate bool
	buffer_mode PortBufferMode = .block
	transcoder  Value          = Value{ tag: .boolean }
}

// Created once at process startup, never in a caller's borrowed arena. All
// literals share one immutable enumeration identity and its eight small sets.
const file_option_sets = make_file_option_sets()
const file_buffer_mode_symbols = [text_value(.symbol, 'block'), text_value(.symbol, 'none'),
	text_value(.symbol, 'line')]

fn make_file_option_sets() []Value {
	universe := &EnumerationUniverse{
		symbols: [text_value(.symbol, 'no-create'), text_value(.symbol, 'no-fail'),
			text_value(.symbol, 'no-truncate')]
		indices: {
			'no-create':   0
			'no-fail':     1
			'no-truncate': 2
		}
	}
	full := new_enumeration(universe)
	enumeration := full.enumeration_pointer().enumeration
	mut result := value_storage(8)
	for mask in 0 .. 8 {
		container_store_validated(mut result, mask, if mask == 7 {
			full
		} else {
			payload_value(.enumeration, &EnumerationSet{ enumeration: enumeration, low: u64(mask) })
		})
	}
	return result
}

fn file_option_bit(name string) !u8 {
	return match name {
		'no-create' { u8(1) }
		'no-fail' { u8(2) }
		'no-truncate' { u8(4) }
		else { return failure('unknown file option: ${name}') }
	}
}

fn file_option_mask(value Value) !u8 {
	set := checked_enumeration(value)!
	if voidptr(set.enumeration) == voidptr(file_option_sets[7].enumeration_pointer().enumeration) {
		return u8(set.low)
	}
	// Other enum-set constructors may supply a compatible subset universe.
	// Reject unknown universe members even when they are absent from the set.
	mut mask := u8(0)
	for index, name in set.enumeration.universe.symbols {
		bit := file_option_bit(name.text())!
		if enumeration_contains(set, index) { mask |= bit }
	}
	return mask
}

fn parse_buffer_mode(value Value) !PortBufferMode {
	if value.tag != .symbol { return failure('buffer mode must be a symbol') }
	return parse_buffer_mode_name(value.text())
}

fn parse_buffer_mode_name(name string) !PortBufferMode {
	return match name {
		'block' { PortBufferMode.block }
		'none' { PortBufferMode.none }
		'line' { PortBufferMode.line }
		else { return failure('unknown buffer mode: ${name}') }
	}
}

fn buffer_mode_name(mode PortBufferMode) string {
	return match mode {
		.block { 'block' }
		.none { 'none' }
		.line { 'line' }
	}
}

fn (mut b Builder) file_options_syntax(nodes []reader.NodeId, origin reader.NodeId) ! {
	mut mask := u8(0)
	for node in nodes[1..] {
		if b.code.node(node)!.kind != .symbol {
			return failure('file-options requires literal symbol names')
		}
		mask |= file_option_bit(b.code.datum_name(node)!)!
	}
	b.constant(file_option_sets[mask], origin)
}

const selected_file_port_names = 'file-options buffer-mode buffer-mode? output-port-buffer-mode open-file-input-port open-file-output-port open-file-input/output-port'

const selected_file_port_descriptors = [
	NativeDescriptor{'buffer-mode?', file_buffer_modep}
	NativeDescriptor{'output-port-buffer-mode', file_output_buffer_mode}
	NativeDescriptor{'open-file-input-port', file_open_selected_input}
	NativeDescriptor{'open-file-output-port', file_open_selected_output}
	NativeDescriptor{'open-file-input/output-port', file_open_selected_combined},
]!

fn (mut vm VM) install_selected_file_ports() {
	for i in 0 .. selected_file_port_descriptors.len {
		entry := &selected_file_port_descriptors[i]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, owner: vm.owner, name: entry.name, native: entry.callback }))
	}
}

fn file_buffer_modep(mut _vm VM, args []Value) !Value {
	check_arity('buffer-mode?', args.len, 1, 1)!
	return boolean(args[0].tag == .symbol && args[0].text() in ['block', 'none', 'line'])
}

fn file_output_buffer_mode(mut vm VM, args []Value) !Value {
	check_arity('output-port-buffer-mode', args.len, 1, 1)!
	return file_buffer_mode_symbols[int(vm.output_owner(args[0])!.buffer_mode)]
}

fn file_port_options(args []Value) !FilePortOptions {
	mask := if args.len > 1 { file_option_mask(args[1])! } else { u8(0) }
	mode := if args.len > 2 { parse_buffer_mode(args[2])! } else { PortBufferMode.block }
	transcoder := if args.len > 3 { args[3] } else { boolean(false) }
	checked_optional_transcoder(transcoder)!
	return FilePortOptions{ no_create: mask & 1 != 0, no_fail: mask & 2 != 0, no_truncate: mask & 4 != 0, buffer_mode: mode, transcoder: transcoder }
}

fn file_open_selected_input(mut vm VM, args []Value) !Value {
	check_arity('open-file-input-port', args.len, 1, 4)!
	path := args[0].as_string()!
	return vm.open_file_input_port(path, file_port_options(args)!)
}

fn file_open_selected_output(mut vm VM, args []Value) !Value {
	check_arity('open-file-output-port', args.len, 1, 4)!
	path := args[0].as_string()!
	return vm.open_file_output_port(path, file_port_options(args)!)
}

fn checked_file_port_options(path string, options FilePortOptions) ! {
	if path.contains('\x00') { return failure('file name contains NUL') }
	if options.buffer_mode !in [.block, .none, .line] { return failure('invalid port buffer mode') }
	checked_optional_transcoder(options.transcoder)!
}

pub fn (mut vm VM) open_file_input_port(path string, options FilePortOptions) !Value {
	vm.ready()!
	checked_file_port_options(path, options)!
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true }
	reservation.attach(mut stream)
	stream.file = os.open_file(path, 'rb')!
	register_port_file(stream)
	value := vm.input_port(stream,
		binary:    true
		read_size: if options.buffer_mode == .none { 1 } else { 4096 }
	)!
	mut port := value.input_pointer()
	port.file = &stream.file
	port.stream = stream
	port.owns_file = true
	result := maybe_transcode(mut vm, value, options.transcoder)!
	reservation.commit()
	return result
}

pub fn (mut vm VM) open_file_output_port(path string, options FilePortOptions) !Value {
	vm.ready()!
	checked_file_port_options(path, options)!
	mask := u8(if options.no_create { 1 } else { 0 }) | u8(if options.no_fail { 2 } else { 0 }) | u8(if options.no_truncate {
		4
	} else {
		0
	})
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true, descriptor_only: true, buffer_mode: options.buffer_mode }
	reservation.attach(mut stream)
	fd := file_open_output_descriptor(path, mask)!
	stream.file = os.File{ fd: fd, is_opened: true }
	register_port_file(stream)
	value := vm.output_port(stream, binary: true)!
	mut port := value.output_pointer()
	port.file = &stream.file
	port.stream = stream
	port.owns_file = true
	port.buffer_mode = options.buffer_mode
	result := maybe_transcode(mut vm, value, options.transcoder)!
	reservation.commit()
	return result
}
