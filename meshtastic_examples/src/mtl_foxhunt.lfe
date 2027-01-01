;;;
;;; Fox hunt: keep asking a hidden radio for its telemetry and show how
;;; strong each answer is, like foxhunt.py and test-rssi-snr.py. The LFE
;;; twin of mte_foxhunt.erl; needs lora_mesh 0.4.3.
;;;
;;;   mte foxhunt --lfe -d Tracker
;;;   mte foxhunt --lfe -d '!0d0d0d0d' --every 20 --seconds 600
;;;
;;; "direct" means we heard the fox itself. After a hop the strength is
;;; that of the node that repeated the answer.
;;;

(defmodule mtl_foxhunt
  (export (run 1)
          (every 1)
          (line 2)))

(defun run (opts)
  (let* ((every (every opts))
         (c (mtc:connect opts))
         (names (mtc:names (mtc:nodes c opts)))
         (fox (mtc:dest c opts))
         (name (mtc:name names fox))
         (end (case (maps:find 'seconds opts)
                ((tuple 'ok s) (mtc:deadline (* s 1000)))
                ('error 'infinity)))
         ;; stop waiting for one answer before it is time for the next question
         (req-opts (maps:merge opts (map 'to fox
                                         'timeout (- every 1)))))
    (io:format "Hunting ~ts, asking every ~p seconds. Ctrl-C ends.~n" (list name every))
    (hunt c req-opts name every end)
    (mtc:disconnect c)))

(defun hunt (c opts name every end)
  (let* ((next (mtc:deadline (* every 1000)))
         (result (mtc:request c #"request" (map #"what" #"telemetry") opts)))
    (io:format "~ts~n" (list (line result name)))
    (case (mtc:left end)
      (0
       'ok)
      (left
       (rest c (mtc:deadline (min left (mtc:left next))))
       (case (mtc:left end)
         (0 'ok)
         (_ (hunt c opts name every end)))))))

;; wait, and throw away what else arrives (node records)
(defun rest (c deadline)
  (case (mtc:next c (mtc:left deadline))
    ('timeout 'ok)
    (_other (rest c deadline))))

;; 15 seconds, and not less than 11: a radio sends one telemetry request
;; per 10 seconds. lora_mesh waits 300 s at most.
(defun every (opts)
  (case (maps:get 'every opts 15)
    (s (when (< s 11))
     (io:format "--every ~p is too often for a radio: using ~p~n" (list s 11))
     11)
    (s
     (min s 300))))

;; One answer as text
(defun line
  (((tuple 'ok answer) name)
   (list "SNR: "
         (mtc:show (maps:get #"rx_snr" answer))
         "  RSSI: "
         (mtc:show (maps:get #"rx_rssi" answer))
         "  "
         (case (maps:get #"hops" answer 'null)
           ('null "hops not known")
           (0 "direct")
           (1 (list "1 hop: this is the node that repeated it, not " name))
           (n (list (mtc:show n) " hops: this is the node that repeated it, not " name)))))
  (((tuple 'error #"no_reply") name)
   (list name " has the question, but did not answer"))
  (((tuple 'error reason) _name)
   (list "No answer: " reason))
  (('no_answer _name)
   "No answer from lora_mesh: is it running, and 0.4.3 or newer?"))
