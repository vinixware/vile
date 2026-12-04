# Unicode data

Vile uses Unicode 17.0.0, with utf8proc 2.11.0 (MIT/Unicode licenses) and the
case/word subset of libgrapheme 3.0.0 (ISC/Unicode licenses). The 15 unmodified
runtime files are hashed in `vendor-manifest.json`. `scheme/unicode_backend.c`
includes the five C sources with private symbol prefixes; normal builds need
no system Unicode library, download, Python, or generation step.

## Regenerate

```sh
python3 tools/unicode/generate.py         # verify offline
python3 tools/unicode/generate.py --write # regenerate
```

This maintainer step needs Python stdlib, a C99 compiler, and POSIX make.
`data-manifest.json` fixes the nine input/conformance files, including
`emoji-data.txt` required by the word generator. Hashes are checked before
regeneration; upstream headers, V tables, and scalar golden checksums are verified.

Simple folding uses CaseFolding C/S entries; full folding uses C/F and ignores
Turkic T mappings. Character upper/titlecase keeps scalar sharp S unchanged;
full string casing expands it. String casing uses libgrapheme's full mappings,
Final_Sigma, and word boundaries. Normalization uses utf8proc's caller-buffer API.
Folding/comparison/hashing does not implicitly normalize.

Update both engines, input data, generated files, and normalization/word/scalar/
fold/hash tests together when changing Unicode versions. Retain their licenses.
