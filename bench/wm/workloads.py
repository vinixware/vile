"""Workload definitions; setup and timed work are identical in both engines."""

def loop(bound, body, bindings='', prefix=''):
    return f'''(define (benchmark seed)
 (let ((s (wm-new seed)) {bindings})
  {prefix}
  (let loop ((i 0))
   (if (< i {bound}) (begin {body} (loop (+ i 1)))))
  (wm-score s)))'''

WORKLOADS = {
 'callback-chain': ('calls', loop('(+ 4096 (* 8 seed))',
  '(wm-invoke callback s (modulo (+ (* i 13) seed) 64) (modulo i 31))',
  '(callback (wm-callback seed))')),
 'event-dispatch': ('events', loop('(+ 512 (* 8 seed))',
  '(wm-event s (modulo (+ (* i 5) seed) 8) (modulo (+ (* i 13) seed) 64) (modulo (+ (* i 7) seed) 97))')),
 'focus-cycle': ('state', loop('(+ 2048 (* 8 seed))',
  '''(if (= (modulo i 17) 0) (wm-switch s (+ i seed)))
     (wm-focus s (+ (* i 17) seed))
     (wm-command s (if (< (vector-ref s 1) 0) 0 (vector-ref s 1)) 1)''')),
 'tiling-layout': ('layout', loop('(+ 48 seed)', '(wm-switch s (+ i seed)) (wm-layout s i)')),
 'workspace-move': ('state', loop('(+ 1024 (* 8 seed))',
  '''(wm-move s (modulo (+ (* i 11) seed) 64) (+ i seed))
     (if (= (modulo i 31) 0) (wm-switch s (quotient i 31)))''')),
 'keybindings': ('calls', loop('(+ 512 (* 8 seed))',
  '(wm-key s keys (modulo (+ (* i 7) seed) 8) (modulo (+ (quotient i 8) seed) 4) (modulo (+ (* i 13) seed) 64))',
  '(keys (wm-keymap seed))')),
 'hooks': ('calls', loop('(+ 1024 (* 8 seed))',
  '(wm-deliver hooks s (modulo (+ (* i 7) seed) 64) (modulo i 13))',
  '(hooks (list (wm-hook 1) (wm-hook 2) (wm-hook 3) (wm-hook 4)))')),
 'lifecycle': ('allocation', loop('(+ 1024 (* 8 seed))',
  '''(let ((id (modulo (+ (* i 13) seed) 64)))
      (if (= (modulo i 3) 0) (wm-unmap s id) (wm-map s id (+ i seed)))
      (if (= (modulo i 16) 0) (wm-focus s id)))''')),
 'macro-config': ('expansion', loop('(+ 8 seed)',
  '''(let ((keys (eval (wm-macro-form (+ seed i)) wm-config-environment)))
      (set! wm-active-keys keys)
      (let apply ((entries keys) (id 0))
       (if (pair? entries)
        (begin ((cdr (car entries)) s (modulo (+ id seed) 64))
               (apply (cdr entries) (+ id 1)))))
      (vector-set! s 7 (+ (vector-ref s 7) 1)))''')),
 'config-load-tree': ('loading', loop('(+ 4 seed)',
  '''(wm-load-config)
     (let apply ((id 0))
      (if (< id 16) (begin (wm-apply-config s id) (apply (+ id 1)))))''',
  prefix="(set! wm-config-generation 0) (set! wm-active-keys '())")),
}

def live(session):
    extra = '''(if (= (modulo i 5) 0)
                  (wm-key s wm-active-keys (modulo id 8) (modulo (quotient id 8) 4) id))
               (if (= (modulo i 16) 0) (wm-layout s i))
               (if (= (modulo i 7) 0) (wm-deliver hooks s id (modulo payload 13)))''' if session else ''
    return loop(f'(+ {256 if session else 512} (* 8 seed))', f'''
     (let ((id (modulo (+ (* i 13) seed) 64)) (payload (modulo (+ (* i 7) seed) 97)))
      (if (= (modulo i {64 if session else 128}) 0)
       (let ((previous wm-loaded-policy))
        (wm-load-config) (wm-apply-config s id) (previous s id)))
      (wm-event s (modulo (+ (* i 5) seed) 8) id payload)
      {extra})''', '(hooks (list (wm-hook 1) (wm-hook 2) (wm-hook 3) (wm-hook 4)))',
      "(set! wm-config-generation 0) (set! wm-active-keys '()) (set! wm-loaded-policy (lambda(s id)#f))")

WORKLOADS['reload-live'] = ('loading', live(False))
WORKLOADS['session-replay'] = ('integrated', live(True))
