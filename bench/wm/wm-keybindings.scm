;; A deterministic headless WM. Clients are [id workspace x y width height flags].
;; State is [clients focus workspace ticks commands geometry managed config hooks seed].
(define wm-modulus 1000000007)
(define wm-config-generation 0)
(define wm-active-keys '())
(define wm-loaded-policy (lambda (s id) #f))

(define (wm-new seed)
 (let ((clients (make-vector 64 #f)))
  (let loop ((id 0))
   (if (< id 64)
    (begin (vector-set! clients id (vector id (modulo id 4) 0 0 0 0 1))
           (loop (+ id 1)))))
  (vector clients (modulo seed 64) (modulo seed 4) 0 0 0 64 0 0 seed)))

(define (wm-command s id code)
 (vector-set! s 4 (modulo (+ (* (vector-ref s 4) 17) (* id 3) code) wm-modulus))
 (let ((client (vector-ref (vector-ref s 0) id)))
  (if client (vector-set! client 6 (modulo (+ (vector-ref client 6) code) 256))))
 code)

(define (wm-focus s start)
 (let ((clients (vector-ref s 0)) (workspace (vector-ref s 2)))
  (let loop ((left 64) (id (modulo start 64)))
   (if (= left 0) (vector-set! s 1 -1)
    (let ((client (vector-ref clients id)))
     (if (and client (= (vector-ref client 1) workspace)) (vector-set! s 1 id)
      (loop (- left 1) (modulo (+ id 1) 64))))))))

(define (wm-switch s workspace)
 (vector-set! s 2 (modulo workspace 4))
 (wm-focus s (+ (vector-ref s 1) 1)))

(define (wm-move s id workspace)
 (let ((client (vector-ref (vector-ref s 0) id)))
  (if client
   (begin (vector-set! client 1 (modulo workspace 4))
    (if (and (= id (vector-ref s 1)) (not (= (vector-ref client 1) (vector-ref s 2))))
     (wm-focus s (+ id 1))))))
 (wm-command s id 3))

(define (wm-map s id workspace)
 (let ((clients (vector-ref s 0)))
  (if (not (vector-ref clients id)) (vector-set! s 6 (+ 1 (vector-ref s 6))))
  (vector-set! clients id (vector id (modulo workspace 4) 0 0 0 0 1))))

(define (wm-unmap s id)
 (let ((clients (vector-ref s 0)))
  (if (vector-ref clients id)
   (begin (vector-set! clients id #f) (vector-set! s 6 (- (vector-ref s 6) 1)))))
 (if (= id (vector-ref s 1)) (wm-focus s (+ id 1))))

(define (wm-layout s frame)
 (let* ((clients (vector-ref s 0)) (workspace (vector-ref s 2))
        (width (+ 1280 (* 8 (vector-ref s 9)))) (gap (+ 4 (modulo (vector-ref s 7) 5)))
        (master (quotient (* width 3) 5))
        (count (let scan ((id 0) (n 0))
                (if (= id 64) n
                 (let ((c (vector-ref clients id)))
                  (scan (+ id 1) (if (and c (= (vector-ref c 1) workspace)) (+ n 1) n)))))))
  (let place ((id 0) (rank 0))
   (if (< id 64)
    (let ((c (vector-ref clients id)))
     (if (and c (= (vector-ref c 1) workspace))
      (begin
       (if (or (= count 1) (= (modulo frame 2) 1))
        (begin (vector-set! c 2 gap) (vector-set! c 3 gap)
               (vector-set! c 4 (- width (* 2 gap))) (vector-set! c 5 (- 720 (* 2 gap))))
        (if (= rank 0)
         (begin (vector-set! c 2 gap) (vector-set! c 3 gap)
                (vector-set! c 4 (- master (* 2 gap))) (vector-set! c 5 (- 720 (* 2 gap))))
         (let ((height (quotient 720 (- count 1))))
          (vector-set! c 2 (+ master gap)) (vector-set! c 3 (+ gap (* (- rank 1) height)))
          (vector-set! c 4 (- width master (* 2 gap))) (vector-set! c 5 (- height (* 2 gap))))))
       (place (+ id 1) (+ rank 1)))
      (place (+ id 1) rank)))))
  (vector-set! s 5 (modulo (+ (vector-ref s 5) (* count 97) frame) wm-modulus))))

(define wm-dispatch
 (vector (lambda(s id p)(wm-focus s id)) (lambda(s id p)(wm-switch s p))
         (lambda(s id p)(wm-move s id p)) (lambda(s id p)(wm-command s id p))
         (lambda(s id p)(wm-layout s p)) (lambda(s id p)(wm-map s id p))
         (lambda(s id p)(wm-unmap s id))
         (lambda(s id p)(vector-set! s 8 (+ (vector-ref s 8) p)))))

(define (wm-event s kind id payload)
 (vector-set! s 3 (+ (vector-ref s 3) 1))
 ((vector-ref wm-dispatch kind) s id payload))

(define (wm-leaf s id code) (wm-command s id code) (+ code 1))
(define (wm-one s id code) (wm-leaf s id (+ code 1)))
(define (wm-two s id code) (wm-one s id (+ code 1)))
(define (wm-three s id code) (wm-two s id (+ code 1)))
(define (wm-four s id code) (wm-three s id (+ code 1)))
(define (wm-callback bias) (lambda(s id code)(wm-four s id (+ code bias))))
(define (wm-invoke callback s id code) (callback s id code))

(define-syntax wm-binding
 (syntax-rules () ((_ key modifiers action) (cons (cons key modifiers) action))))
(define-syntax wm-keyset
 (syntax-rules () ((_ (key modifiers code) ...)
  (list (wm-binding key modifiers (wm-action code)) ...))))
(define (wm-action code) (lambda(s id)(wm-command s id code)))
(define (wm-keymap bias)
 (let loop ((id 31) (keys '()))
  (if (< id 0) keys
   (loop (- id 1) (cons (wm-binding (modulo id 8) (quotient id 8)
                                  (wm-action (+ (* (+ id 1) 3) bias))) keys)))))
(define (wm-key s keys key modifiers id)
 (let ((binding (assoc (cons key modifiers) keys)))
  (if binding ((cdr binding) s id))))

(define (wm-hook tag)
 (let ((count 0))
  (lambda(s id code)
   (set! count (+ count 1))
   (wm-command s id (+ tag code count))
   (vector-set! s 8 (+ (vector-ref s 8) count))
   (= (modulo code (+ tag 2)) 0))))
(define (wm-deliver hooks s id code)
 (if (pair? hooks)
  (if (not ((car hooks) s id code)) (wm-deliver (cdr hooks) s id code))))

(define (wm-macro-form bias)
 (cons 'wm-keyset
  (let loop ((id 31) (forms '()))
   (if (< id 0) forms
    (loop (- id 1) (cons (list (modulo id 8) (quotient id 8) (+ (* (+ id 1) 3) bias)) forms))))))
(define (wm-load-config)
 (load (string-append wm-fixture-root "/root.scm")))
(define (wm-apply-config s id)
 (vector-set! s 7 wm-config-generation)
 (wm-loaded-policy s id)
 (wm-key s wm-active-keys (modulo id 8) (modulo (quotient id 8) 4) id))

(define (wm-score s)
 (let ((initial (let state ((i 1) (hash 19))
                 (if (= i 10) hash (state (+ i 1) (modulo (+ (* hash 33) (vector-ref s i)) wm-modulus))))))
  (let clients ((id 0) (hash initial))
   (if (= id 64) hash
    (let ((c (vector-ref (vector-ref s 0) id)))
     (clients (+ id 1)
      (if c
       (let fields ((i 0) (h hash))
        (if (= i 7) h (fields (+ i 1) (modulo (+ (* h 33) (vector-ref c i)) wm-modulus))))
       (modulo (+ (* hash 33) 257) wm-modulus))))))))

(define (benchmark seed)
 (let ((s (wm-new seed)) (keys (wm-keymap seed)))
  
  (let loop ((i 0))
   (if (< i (+ 512 (* 8 seed))) (begin (wm-key s keys (modulo (+ (* i 7) seed) 8) (modulo (+ (quotient i 8) seed) 4) (modulo (+ (* i 13) seed) 64)) (loop (+ i 1)))))
  (wm-score s)))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 494793665
        (if (= (benchmark seed) (if (= seed 0) 494793665 (if (= seed 1) 420630214 (if (= seed 2) 517122330 377293159))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
