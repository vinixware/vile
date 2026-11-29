module scheme

// Export names from corrected R7RS, Appendix A:
// https://standards.scheme.org/corrected-r7rs/r7rs-Z-H-10.html
// Only bindings implemented by this combined dialect are installed.
fn standard_library_export_names(name string) ?string {
	return match name {
		'base' {
			'* + - ... / < <= = => > >= _ abs and append apply assoc assq assv begin binary-port? boolean=? boolean? bytevector bytevector-append bytevector-copy bytevector-copy! bytevector-length bytevector-u8-ref bytevector-u8-set! bytevector? caar cadr call-with-current-continuation call-with-port call-with-values call/cc car case cdar cddr cdr ceiling char->integer char-ready? char<=? char<? char=? char>=? char>? char? close-input-port close-output-port close-port complex? cond cond-expand cons current-error-port current-input-port current-output-port define define-record-type define-syntax define-values denominator do dynamic-wind else eof-object eof-object? eq? equal? eqv? error error-object-irritants error-object-message error-object? even? exact exact-integer-sqrt exact-integer? exact? expt features file-error? floor floor-quotient floor-remainder floor/ flush-output-port for-each gcd get-output-bytevector get-output-string guard if include include-ci inexact inexact? input-port-open? input-port? integer->char integer? lambda lcm length let let* let*-values let-syntax let-values letrec letrec* letrec-syntax list list->string list->vector list-copy list-ref list-set! list-tail list? make-bytevector make-list make-parameter make-string make-vector map max member memq memv min modulo negative? newline not null? number->string number? numerator odd? open-input-bytevector open-input-string open-output-bytevector open-output-string or output-port-open? output-port? pair? parameterize peek-char peek-u8 port? positive? procedure? quasiquote quote quotient raise raise-continuable rational? rationalize read-bytevector read-bytevector! read-char read-error? read-line read-string read-u8 real? remainder reverse round set! set-car! set-cdr! square string string->list string->number string->symbol string->utf8 string->vector string-append string-copy string-copy! string-fill! string-for-each string-length string-map string-ref string-set! string<=? string<? string=? string>=? string>? string? substring symbol->string symbol=? symbol? syntax-error syntax-rules textual-port? truncate truncate-quotient truncate-remainder truncate/ u8-ready? unless unquote unquote-splicing utf8->string values vector vector->list vector->string vector-append vector-copy vector-copy! vector-fill! vector-for-each vector-length vector-map vector-ref vector-set! vector? when with-exception-handler write-bytevector write-char write-string write-u8 zero?'
		}
		'case-lambda' { 'case-lambda' }
		'char' {
			'char-alphabetic? char-ci<=? char-ci<? char-ci=? char-ci>=? char-ci>? char-downcase char-foldcase char-lower-case? char-numeric? char-upcase char-upper-case? char-whitespace? digit-value string-ci<=? string-ci<? string-ci=? string-ci>=? string-ci>? string-downcase string-foldcase string-upcase'
		}
		'complex' { 'angle imag-part magnitude make-polar make-rectangular real-part' }
		'cxr' {
			'caaaar caaadr caaar caadar caaddr caadr cadaar cadadr cadar caddar cadddr caddr cdaaar cdaadr cdaar cdadar cdaddr cdadr cddaar cddadr cddar cdddar cddddr cdddr'
		}
		'eval' { 'environment eval' }
		'file' {
			'call-with-input-file call-with-output-file delete-file file-exists? open-binary-input-file open-binary-output-file open-input-file open-output-file with-input-from-file with-output-to-file'
		}
		'inexact' { 'acos asin atan cos exp finite? infinite? log nan? sin sqrt tan' }
		'lazy' { 'delay delay-force force make-promise promise?' }
		'load' { 'load' }
		'process-context' {
			'command-line emergency-exit exit get-environment-variable get-environment-variables'
		}
		'read' { 'read' }
		'repl' { 'interaction-environment' }
		'time' { 'current-jiffy current-second jiffies-per-second' }
		'write' { 'display write write-shared write-simple' }
		'r5rs' {
			'* + - ... / < <= = => > >= _ abs acos and angle append apply asin assoc assq assv atan begin boolean? caaaar caaadr caaar caadar caaddr caadr caar cadaar cadadr cadar caddar cadddr caddr cadr call-with-current-continuation call-with-input-file call-with-output-file call-with-values car case cdaaar cdaadr cdaar cdadar cdaddr cdadr cdar cddaar cddadr cddar cdddar cddddr cdddr cddr cdr ceiling char->integer char-alphabetic? char-ci<=? char-ci<? char-ci=? char-ci>=? char-ci>? char-downcase char-lower-case? char-numeric? char-ready? char-upcase char-upper-case? char-whitespace? char<=? char<? char=? char>=? char>? char? close-input-port close-output-port complex? cond cons cos current-input-port current-output-port define define-syntax delay denominator display do dynamic-wind else eof-object? eq? equal? eqv? eval even? exact->inexact exact? exp expt floor for-each force gcd if imag-part inexact->exact inexact? input-port? integer->char integer? interaction-environment lambda lcm length let let* let-syntax letrec letrec-syntax list list->string list->vector list-ref list-tail list? load log magnitude make-polar make-rectangular make-string make-vector map max member memq memv min modulo negative? newline not null-environment null? number->string number? numerator odd? open-input-file open-output-file or output-port? pair? peek-char positive? procedure? quasiquote quote quotient rational? rationalize read read-char real-part real? remainder reverse round scheme-report-environment set! set-car! set-cdr! sin sqrt string string->list string->number string->symbol string-append string-ci<=? string-ci<? string-ci=? string-ci>=? string-ci>? string-copy string-fill! string-length string-ref string-set! string<=? string<? string=? string>=? string>? string? substring symbol->string symbol? syntax-rules tan truncate values vector vector->list vector-fill! vector-length vector-ref vector-set! vector? with-input-from-file with-output-to-file write write-char zero?'
		}
		else { return none }
	}
}

// These selected binding collections share the same dialect and pristine slots.
// Their declarations/imports use R7RS-small; R6RS library/version/phase forms are excluded.
fn selected_library_export_names(name string) ?string {
	return match name {
		'syntax-case' {
			'syntax-case syntax with-syntax quasisyntax unsyntax unsyntax-splicing identifier? bound-identifier=? free-identifier=? syntax->datum datum->syntax generate-temporaries'
		}
		'eval' { 'environment eval' }
		'keywords' { 'keyword? symbol->keyword keyword->symbol' }
		'setters' { 'make-procedure-with-setter setter' }
		'optargs' { 'lambda* define*' }
		'goops' {
			'<top> <object> <class> <number> <complex> <real> <integer> <fraction> <list> <pair> <null> <boolean> <char> <string> <symbol> <keyword> <vector> <bytevector> <applicable> <applicable-struct> <procedure> <slot> <generic> <generic-with-setter> <accessor> <applicable-struct-with-setter> <method> <port> <input-port> <output-port> <input-output-port> <file-port> <file-input-port> <file-output-port> <file-input-output-port> <syntax> min-fixnum max-fixnum <promise> <hashtable> <unknown> class-of is-a? instance? class-name class-direct-supers class-precedence-list class-direct-slots class-slots class-slot-definition slot-definition-name slot-definition-options slot-definition-allocation slot-definition-getter slot-definition-setter slot-definition-accessor slot-definition-init-value slot-definition-init-form slot-definition-init-thunk slot-definition-init-keyword slot-init-function make-class make class-slot-ref class-slot-set! slot-ref slot-set! slot-bound? slot-exists? define-class standard-define-class class define-accessor define-extended-generic define-extended-generics define-generic define-method define-method* method method* make-generic make-accessor add-method! generic-function-name generic-function-methods method-specializers method-procedure method-generic-function no-applicable-method no-next-method no-method slot-missing slot-unbound <procedure-class> <applicable-struct-class> <applicable-struct-with-setter-class> <redefinable-class> <accessor-method> <foreign-slot> <protected-slot> <hidden-slot> <opaque-slot> <read-only-slot> <protected-opaque-slot> <protected-hidden-slot> <protected-read-only-slot> <scm-slot> <extended-generic> <extended-generic-with-setter> <extended-accessor> <primitive-generic> primitive-generic-generic enable-primitive-generic! ensure-metaclass ensure-metaclass-with-supers generic? ensure-generic ensure-accessor find-method make-extended-generic get-keyword goops-error allocate-instance initialize make-instance compute-cpl compute-std-cpl compute-slots compute-get-n-set compute-getter-method compute-setter-method direct-slot-definition-class compute-direct-slot-definition effective-slot-definition-class compute-effective-slot-definition apply-generic %compute-applicable-methods compute-applicable-methods compute-effective-method compute-specialized-effective-method sort-applicable-methods method-more-specific? apply-method apply-methods class-direct-subclasses class-direct-methods class-subclasses class-methods method-formals method-source accessor-method-slot-definition shallow-clone deep-clone change-class update-instance-for-different-class class-redefinition'
		}
		'bytevectors' {
			'endianness native-endianness bytevector? bytevector-length bytevector=? bytevector-fill! bytevector-copy bytevector-u8-ref bytevector-s8-ref bytevector-u8-set! bytevector-s8-set! bytevector->u8-list u8-list->bytevector bytevector-uint-ref bytevector-sint-ref bytevector-uint-set! bytevector-sint-set! bytevector->uint-list bytevector->sint-list uint-list->bytevector sint-list->bytevector bytevector-u16-ref bytevector-s16-ref bytevector-u16-native-ref bytevector-s16-native-ref bytevector-u16-set! bytevector-s16-set! bytevector-u16-native-set! bytevector-s16-native-set! bytevector-u32-ref bytevector-s32-ref bytevector-u32-native-ref bytevector-s32-native-ref bytevector-u32-set! bytevector-s32-set! bytevector-u32-native-set! bytevector-s32-native-set! bytevector-u64-ref bytevector-s64-ref bytevector-u64-native-ref bytevector-s64-native-ref bytevector-u64-set! bytevector-s64-set! bytevector-u64-native-set! bytevector-s64-native-set! bytevector-ieee-single-native-ref bytevector-ieee-single-ref bytevector-ieee-double-native-ref bytevector-ieee-double-ref bytevector-ieee-single-native-set! bytevector-ieee-single-set! bytevector-ieee-double-native-set! bytevector-ieee-double-set! string->utf8 string->utf16 string->utf32 utf16->string utf32->string'
		}
		'fixnums' {
			'fixnum? fixnum-width least-fixnum greatest-fixnum fx=? fx>? fx<? fx>=? fx<=? fxzero? fxpositive? fxnegative? fxodd? fxeven? fxmax fxmin fx+ fx* fx- fxdiv-and-mod fxdiv fxmod fxdiv0-and-mod0 fxdiv0 fxmod0 fx+/carry fx-/carry fx*/carry fxnot fxand fxior fxxor fxif fxbit-count fxlength fxfirst-bit-set fxbit-set? fxcopy-bit fxbit-field fxcopy-bit-field fxarithmetic-shift fxarithmetic-shift-left fxarithmetic-shift-right fxrotate-bit-field fxreverse-bit-field'
		}
		'flonums' {
			'flonum? real->flonum fl=? fl<? fl<=? fl>? fl>=? flinteger? flzero? flpositive? flnegative? flodd? fleven? flfinite? flinfinite? flnan? flmax flmin fl+ fl* fl- fl/ flabs fldiv-and-mod fldiv flmod fldiv0-and-mod0 fldiv0 flmod0 flnumerator fldenominator flfloor flceiling fltruncate flround flexp fllog flsin flcos fltan flasin flacos flatan flsqrt flexpt fixnum->flonum'
		}
		'bitwise' {
			'bitwise-not bitwise-and bitwise-ior bitwise-xor bitwise-if bitwise-bit-count bitwise-length bitwise-first-bit-set bitwise-bit-set? bitwise-copy-bit bitwise-bit-field bitwise-copy-bit-field bitwise-arithmetic-shift bitwise-arithmetic-shift-left bitwise-arithmetic-shift-right bitwise-rotate-bit-field bitwise-reverse-bit-field'
		}
		'lists' {
			'find for-all exists filter partition fold-left fold-right remp remove remv remq memp member memv memq assp assoc assv assq cons*'
		}
		'enums' {
			'define-enumeration make-enumeration enum-set-universe enum-set-indexer enum-set-constructor enum-set->list enum-set-member? enum-set-subset? enum-set=? enum-set-union enum-set-intersection enum-set-difference enum-set-complement enum-set-projection'
		}
		'hashtables' {
			'make-eq-hashtable make-eqv-hashtable make-hashtable hashtable? hashtable-size hashtable-ref hashtable-set! hashtable-delete! hashtable-contains? hashtable-update! hashtable-copy hashtable-clear! hashtable-keys hashtable-entries hashtable-equivalence-function hashtable-hash-function hashtable-mutable? equal-hash string-hash string-ci-hash symbol-hash'
		}
		'unicode' {
			'char-upcase char-downcase char-titlecase char-foldcase char-ci=? char-ci<? char-ci>? char-ci<=? char-ci>=? char-alphabetic? char-numeric? char-whitespace? char-upper-case? char-lower-case? char-title-case? char-general-category string-upcase string-downcase string-titlecase string-foldcase string-ci=? string-ci<? string-ci>? string-ci<=? string-ci>=? string-normalize-nfd string-normalize-nfkd string-normalize-nfc string-normalize-nfkc'
		}
		'sorting' { 'list-sort vector-sort vector-sort!' }
		else { return none }
	}
}

fn record_library_exports(part string) string {
	return match part {
		'procedural' {
			'make-record-type-descriptor record-type-descriptor? make-record-constructor-descriptor record-constructor record-predicate record-accessor record-mutator'
		}
		'inspection' {
			'record? record-rtd record-type-name record-type-parent record-type-uid record-type-generative? record-type-sealed? record-type-opaque? record-type-field-names record-field-mutable?'
		}
		else {
			'define-record-type record-type-descriptor record-constructor-descriptor fields mutable immutable parent protocol sealed opaque nongenerative parent-rtd'
		}
	}
}
