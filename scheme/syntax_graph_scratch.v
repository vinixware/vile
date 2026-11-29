module scheme

import reader

// These maps and jobs contain only private indices and cloned lookup keys.
// The frozen tree owns its buffers and retains copied payload handles.
fn (mut freezer SyntaxFreezer) release_scratch() {
	unsafe {
		freezer.indices.free()
		freezer.names.free()
		freezer.pending.free()
	}
	if !isnil(freezer.scope_contexts) {
		unsafe {
			freezer.scope_contexts.introductions.free()
			freezer.scope_contexts.scopes.free()
			free(freezer.scope_contexts)
		}
		freezer.scope_contexts = unsafe { nil }
	}
}

// Keep this state until every related form is imported. Its context values
// belong to the destination Code, not to this source-pointer lookup map.
fn (mut importer SourceImporter) release_scratch() {
	unsafe {
		importer.indices.free()
		importer.pending.free()
	}
	importer.indices = map[reader.NodeId]reader.NodeId{}
	importer.pending = []SourceImportJob{}
	if !isnil(importer.use_contexts) {
		unsafe {
			importer.use_contexts.contexts.free()
			free(importer.use_contexts)
		}
		importer.use_contexts = unsafe { nil }
	}
}

fn import_source_form(parent &Code, code &Code, source reader.NodeId, share_use_contexts bool) !reader.NodeId {
	mut importer := &SourceImporter{ parent: parent, code: code, share_use_contexts: share_use_contexts }
	defer {
		importer.release_scratch()
		unsafe { free(importer) }
	}
	return importer.import_form(source)
}
