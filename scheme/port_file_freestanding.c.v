module scheme

$if freestanding {
	fn file_open_output_descriptor(path string, options u8) !int {
		return file_open_descriptor(path, options, false)
	}

	fn file_open_descriptor(path string, options u8, read_write bool) !int {
		// bf_openat accepts a common flag encoding, translated by V's target
		// OS layer. Keep the atomic create/exclusive/truncate combinations.
		mut flags := if read_write { u64(2) } else { u64(1) }
		if options & 1 == 0 { flags |= 0o100 }
		if options & 3 == 0 { flags |= 0o200 }
		if options & 4 == 0 { flags |= 0o1000 }
		flags |= 0o2000000 // O_CLOEXEC in the bf flag encoding.
		for {
			fd, code := bf_openat(path.str, flags, 0o666)
			if code == 4 { continue } // EINTR
			if code != 0 { return error_with_code('file open failed (errno ${code})', code) }
			return fd
		}
	}

	fn file_close_descriptor(fd int) ! {
		// As in the hosted path, do not retry a close interrupted by a signal.
		code := bf_close(fd)
		if code != 0 { return error_with_code('file close failed (errno ${code})', code) }
	}

	fn flush_standard_output(_fd int) ! {
		// V's freestanding standard streams write directly to their descriptors.
		// There is no C stdio buffer to flush; the Scheme port flushes its own.
	}

	fn file_read_bytes(fd int, mut bytes []u8) !int {
		count, code := bf_read(fd, bytes.data, int_min(bytes.len, max_i32))
		if code != 0 { return error_with_code('file read failed (errno ${code})', code) }
		return count
	}

	fn file_write_bytes(fd int, bytes []u8) !int {
		count, code := bf_write(fd, bytes.data, int_min(bytes.len, max_i32))
		if code != 0 { return error_with_code('file write failed (errno ${code})', code) }
		if count == 0 && bytes.len > 0 { return failure('file write made no progress') }
		return count
	}

	fn (mut stream PortFileStream) read_ready(mut bytes []u8) !int {
		count, code := bf_read_ready(stream.file.fd, bytes.data, int_min(bytes.len, max_i32))
		// V normalizes EAGAIN and EWOULDBLOCK to the same errno on every target.
		if code == 11 { return -1 }
		if code != 0 {
			return error_with_code('nonblocking file read failed (errno ${code})', code)
		}
		return count
	}

	fn file_port_position(fd int, offset i64, current bool) !i64 {
		for {
			position, code := bf_lseek(fd, offset, if current { i64(1) } else { i64(0) })
			if code == 4 { continue } // EINTR
			if code != 0 {
				return error_with_code('file position failed (errno ${code})', code)
			}
			return position
		}
	}

	fn file_has_position(fd int) bool {
		for {
			_, code := bf_lseek(fd, 0, 1)
			if code == 4 { continue } // EINTR
			return code == 0
		}
	}
}
