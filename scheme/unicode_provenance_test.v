module scheme

import crypto.sha256
import json2
import os

struct UnicodeVendorFile {
	upstream      string
	relative_path string
	bytes         int
	sha256        string
}

struct UnicodeVendorManifest {
	unicode_version    string
	files              []UnicodeVendorFile
	runtime_file_count int
}

struct UnicodeDataFile {
	url    string
	bytes  int
	sha256 string
}

struct UnicodeDataManifest {
	unicode_version string
	files           map[string]UnicodeDataFile
}

fn test_unicode_pinned_runtime_and_official_fixture_sources_have_exact_provenance() {
	manifest := json2.decode[UnicodeVendorManifest](os.read_file(@VMODROOT + '/tools/unicode/vendor-manifest.json') or { panic(err) }) or { panic(err) }
	assert manifest.unicode_version == '17.0.0' && manifest.files.len == 15 && manifest.runtime_file_count == 15
	for entry in manifest.files {
		name := entry.upstream.all_before('-')
		file := os.read_file(@VMODROOT + '/thirdparty/' + name + '/' + entry.relative_path) or { panic(err) }
		assert file.len == entry.bytes && sha256.hexhash(file) == entry.sha256, entry.relative_path
	}
	data := json2.decode[UnicodeDataManifest](os.read_file(@VMODROOT + '/tools/unicode/data-manifest.json') or { panic(err) }) or { panic(err) }
	assert data.unicode_version == '17.0.0' && data.files.len == 9
	for name, metadata in data.files {
		assert metadata.url.starts_with('https://www.unicode.org/Public/17.0.0/ucd/')
		file := os.read_file(@VMODROOT + '/tools/unicode/data/' + name) or { panic(err) }
		assert file.len == metadata.bytes && sha256.hexhash(file) == metadata.sha256, name
	}
}
