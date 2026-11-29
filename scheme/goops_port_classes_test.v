module scheme

import os
import rand

fn test_goops_file_port_class_identity_persists_across_transcoding_and_close() {
	dir := os.join_path(os.vtmp_dir(), 'vile-class-of-' + rand.ulid())
	os.mkdir_all(dir) or { panic(err) }
	defer { os.rmdir_all(dir) or {} }
	mut vm := new()
	vm.define('path', string_value(os.join_path(dir, 'stream'))) or { panic(err) }
	result := vm.eval("(define binary (open-file-input/output-port path))
 (define text (transcoded-port binary (make-transcoder (utf-8-codec))))
 (define memory (open-output-string))
 (define (observations)
   (list (class-name (class-of binary)) (class-name (class-of text))
         (is-a? text <file-port>) (is-a? text <input-port>) (is-a? text <output-port>)
         (class-name (class-of memory)) (instance? text)))
 (define before (observations)) (close-port text) (close-port memory)
 (define f (open-input-file path)) (close-port f)
 (list before (equal? before (observations))
       (map (lambda (p) (class-name (class-of p)))
            (list (current-input-port) (current-output-port) (standard-input-port)
                  (standard-output-port) f))
       (map class-name (class-direct-supers <file-input-output-port>)))") or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '((<file-input-output-port> <file-input-output-port> #t #t #t <output-port> #f) #t (<file-input-port> <file-output-port> <file-input-port> <file-output-port> <file-input-port>) (<file-port> <input-output-port>))' {
		panic(actual)
	}
}

fn test_goops_syntax_class_bounds_and_intrinsic_applicability_exports() {
	mut vm := new()
	result := vm.eval("(define-library (public classes)
  (export check)
  (import (scheme base) (vile goops) (vile syntax-case) (vile fixnums))
  (begin (define (check)
    (define g (make-generic))
    (define meth (method ((x <syntax>)) 17))
    (add-method! g meth)
    (define obj (syntax hello))
    (list (class-name (class-of obj)) (instance? obj) (instance? <syntax>)
          (is-a? <syntax> <class>) (is-a? <file-input-output-port> <class>)
          (eq? (car (%compute-applicable-methods g (list obj))) meth)
          (g obj) (= min-fixnum (least-fixnum)) (= max-fixnum (greatest-fixnum))))))
 (import (public classes)) (check)") or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '(<syntax> #f #t #t #t #t 17 #t #t)' { panic(actual) }
}
