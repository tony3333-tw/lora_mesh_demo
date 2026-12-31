;;;
;;; Trace the route to a node, like send-traceroute-simple.py and
;;; print-traceroute.py. The LFE twin of mte_traceroute.erl; needs
;;; lora_mesh 0.4.3.
;;;
;;;   mte traceroute --lfe -d School
;;;   mte traceroute --lfe -d '!0c0c0c0c' --hop-limit 5 --timeout 120
;;;
;;; A radio sends one traceroute per 30 s.
;;;

(defmodule mtl_traceroute
  (export (run 1)
          (lines 2)))

(defun run (opts)
  (let* ((c (mtc:connect opts))
         (names (mtc:names (mtc:nodes c opts)))
         (dest (mtc:dest c opts))
         (hop-limit (maps:get 'hop_limit opts 3))
         ;; there and back over several nodes takes longer than an ACK
         (req-opts (maps:merge (map 'timeout 60)
                               (maps:put 'to dest opts))))
    (io:format "Sending traceroute request to ~ts (hop limit ~p), this can take a while...~n"
               (list (mtc:name names dest) hop-limit))
    (case (mtc:request c #"traceroute" (map) req-opts)
      ((tuple 'ok answer)
       (io:format "~ts" (list (lines answer names))))
      ((tuple 'error reason)
       (io:format "Traceroute failed: ~ts~n" (list reason)))
      ('no_answer
       (io:format "No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")))
    (mtc:disconnect c)))

;; The answer as text. "back" is empty when the radios did not record it.
(defun lines (answer names)
  (let ((me (maps:get #"my_id" answer))
        (dest (maps:get #"from" answer))
        (towards (maps:get #"towards" answer))
        (back (maps:get #"back" answer)))
    (list "Route traced towards destination:\n"
          (route me towards names)
          (case back
            ('()
             '())
            (_
             (list "Route traced back to us:\n"
                   (route dest back names)))))))

(defun route (first hops names)
  (list (mtc:name names first)
        (lists:map
         (lambda (hop)
           (list " --> "
                 (hop-name (maps:get #"id" hop) names)
                 " ("
                 (snr (maps:get #"snr" hop))
                 "dB)"))
         hops)
        "\n"))

;; null: a node passed it on without saying who it is
(defun hop-name
  (('null _names)
   #"Unknown")
  ((id names)
   (mtc:name names id)))

(defun snr
  (('null)
   #"?")
  ((snr)
   (mtc:show snr)))
