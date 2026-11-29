module scheme

// These descriptors contain only immutable process-lifetime names and codes.
// Installers still allocate a distinct Procedure and binding for each VM.
struct PrimitiveDescriptor {
	name      string
	primitive Primitive
}

struct NativeDescriptor {
	name     string
	callback NativeFn @[required]
}
