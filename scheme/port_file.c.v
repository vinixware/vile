module scheme

$if !freestanding {
	#include "@VMODROOT/scheme/port_file.h"

	fn C.vile_port_read(int, voidptr, uint) int
	fn C.vile_port_write(int, voidptr, uint) int
	fn C.vile_port_read_ready(int, voidptr, uint, int) int
	fn C.vile_port_flush_standard(int) int
	fn C.vile_port_seek(int, i64, int) i64
	fn C.vile_port_open(voidptr, u32, int) int
	fn C.vile_port_close_descriptor(int) int

	fn file_open_output_descriptor(path string, options u8) !int {
		return file_open_descriptor(path, options, false)
	}

	fn file_open_descriptor(path string, options u8, read_write bool) !int {
		fd := $if windows {
			C.vile_port_open(path.replace('/', '\\').to_wide(), u32(options), int(read_write))
		} $else {
			C.vile_port_open(path.str, u32(options), int(read_write))
		}
		if fd < 0 { return error_with_code('file open failed (errno ${-fd})', -fd) }
		return fd
	}

	fn file_close_descriptor(fd int) ! {
		code := C.vile_port_close_descriptor(fd)
		if code < 0 { return error_with_code('file close failed (errno ${-code})', -code) }
	}

	fn flush_standard_output(fd int) ! {
		code := C.vile_port_flush_standard(fd)
		if code < 0 { return error_with_code('file flush failed (errno ${-code})', -code) }
	}

	fn file_read_bytes(fd int, mut bytes []u8) !int {
		count := C.vile_port_read(fd, bytes.data, uint(int_min(bytes.len, max_i32)))
		if count < 0 { return error_with_code('file read failed (errno ${-count})', int(-count)) }
		return int(count)
	}

	fn file_write_bytes(fd int, bytes []u8) !int {
		count := C.vile_port_write(fd, bytes.data, uint(int_min(bytes.len, max_i32)))
		if count < 0 { return error_with_code('file write failed (errno ${-count})', int(-count)) }
		if count == 0 && bytes.len > 0 { return failure('file write made no progress') }
		return int(count)
	}

	fn (mut stream PortFileStream) read_ready(mut bytes []u8) !int {
		count := C.vile_port_read_ready(stream.file.fd, bytes.data, uint(int_min(bytes.len, max_i32)), int(!stream.raw))
		if count < -1 {
			return error_with_code('nonblocking file read failed (errno ${-count - 1})', -count - 1)
		}
		return count
	}

	fn file_port_position(fd int, offset i64, current bool) !i64 {
		position := C.vile_port_seek(fd, offset, int(current))
		if position < 0 {
			return error_with_code('file position failed (errno ${-position})', int(-position))
		}
		return position
	}

	// A negative capability answer does not need to construct a discarded IError.
	fn file_has_position(fd int) bool {
		return C.vile_port_seek(fd, 0, 1) >= 0
	}
}

$if gcboehm ? {
	fn C.GC_base(voidptr) voidptr
	fn C.GC_register_finalizer_no_order(voidptr, fn (voidptr, voidptr), voidptr, voidptr, voidptr)
}

fn register_port_file(stream &PortFileStream) {
	$if gcboehm ? {
		// Region-owned streams are interior pointers into an arena chunk, not
		// independent GC objects. Boehm finalizers require an object's base;
		// these descriptors must instead be closed before their owner resets.
		if C.GC_base(stream) != voidptr(stream) { return }
		// Only an owned descriptor gets a finalizer. The GC retains the stream
		// and its pending buffer until this callback finishes; explicit close
		// marks the descriptor closed, making later finalization harmless.
		unsafe { C.GC_register_finalizer_no_order(stream, finalize_port_file, nil, nil, nil) }
	}
}

fn finalize_port_file(object voidptr, _data voidptr) {
	mut stream := unsafe { &PortFileStream(object) }
	stream.close() or {}
}
