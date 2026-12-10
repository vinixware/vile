module scheme

import strings

// Generated identifiers occupy NUL-prefixed private keys. External identifiers
// may now be empty or contain any escaped scalar, including NUL. Encode these
// cold cases so source data cannot impersonate a hygienic alias; ordinary names are shared.
const external_identifier_prefix = '\x00source/'

fn external_identifier_key(name string) string {
	if name.len == 0 { return external_identifier_prefix }
	if name[0] != 0 { return name }
	return external_identifier_prefix + name
}

// Only compiler source keys pass here, never arbitrary runtime symbol data.
// This view keeps the owning key live and does not copy the recovered spelling.
fn external_identifier_spelling(key string) string {
	if key.starts_with(external_identifier_prefix) {
		return key.substr_unsafe(external_identifier_prefix.len, key.len)
	}
	return key
}

// Diagnostics receive binding keys, not arbitrary symbol values. Recover one
// external encoding layer and quote unusual names without leaking private keys
// or putting raw control characters into an error message.
fn binding_diagnostic_name(key string) string {
	name := external_identifier_spelling(key)
	bare, _ := symbol_print_flags(name)
	if bare { return name }
	mut out := strings.new_builder(32)
	defer { unsafe { out.free() } }
	print_quoted_text(mut out, name, true)
	return out.str()
}
