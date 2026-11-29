(set! wm-loaded-policy
 (let ((bias (+ 17 wm-config-generation)))
  (lambda(s id)(wm-command s id bias))))
