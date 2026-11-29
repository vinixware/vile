module scheme

// Ordinary winders handle continuation exits and reentry. This private chain
// additionally cleans up host-error exits, which do not run Scheme callbacks.
@[heap]
struct LibraryContext {
	parent  &LibraryContext = unsafe { nil }
	library &Library
}

fn (mut m Machine) enter_library_context(library &Library) {
	mut instance := unsafe { &Library(library) }
	context := &LibraryContext{ parent: m.library_context, library: instance }
	if instance.status != .ready { instance.status = .initializing }
	instance.active++
	m.library_context = context
}

fn (mut m Machine) leave_library_context(library &Library) {
	mut instance := unsafe { &Library(library) }
	instance.active--
	if instance.status == .initializing { instance.status = .suspended }
	m.library_context = m.library_context.parent
}

fn (mut m Machine) cleanup_library_context() {
	for !isnil(m.library_context) {
		mut instance := m.library_context.library
		instance.active--
		if instance.status == .initializing { instance.status = .failed }
		m.library_context = m.library_context.parent
	}
}
