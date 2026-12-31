;;;
;;; Send one direct message and wait for its ACK, like
;;; send-direct-message.py. The LFE twin of mte_dm.erl; needs
;;; lora_mesh 0.4.3.
;;;
;;;   mte dm --lfe -d "Hill top" -m "Test Message"
;;;

(defmodule mtl_dm
  (export (run 1)))

(defun run (opts)
  (let* ((c (mtc:connect opts))
         (nodes (mtc:nodes c opts))
         (dest (mtc:dest c opts))
         (name (mtc:name (mtc:names nodes) dest))
         (text (maps:get 'message opts "Test Message"))
         (fields (map #"text" (unicode:characters_to_binary text)))
         (to-dest (maps:put 'to dest opts)))
    ;; listen first, so a fast answer is not missed
    (mtc:subscribe c 'rx)
    (io:format "Sending \"~ts\" to ~ts, waiting for the ACK...~n"
               (list text name))
    (case (mtc:request c #"text" fields to-dest)
      ((tuple 'ok (map #"ack" #"received"))
       (io:format "ACK: ~ts has it~n" (list name)))
      ((tuple 'ok (map #"ack" #"relayed"))
       (io:format "Another node passed it on, but no ACK from ~ts: it may have arrived~n"
                  (list name)))
      ((tuple 'error #"not_supported")
       ;; a MeshCore node (--all): requests are Meshtastic only
       (mtc:send_text c text to-dest)
       (io:format "Sent, without an ACK (lora_mesh has requests for Meshtastic only)~n"))
      ((tuple 'error reason)
       (io:format "No ACK: ~ts~n" (list reason)))
      ('no_answer
       (io:format "No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")))
    (answers c dest name (mtc:deadline (* (maps:get 'wait opts 10) 1000)))
    (mtc:disconnect c)))

(defun answers (c dest name deadline)
  (case (mtc:next c (mtc:left deadline))
    ((tuple 'rx (map #"from" from #"text" text))
     (when (=:= from dest))
     (io:format "~ts: ~ts~n" (list name text))
     (answers c dest name deadline))
    ('timeout
     'ok)
    (_other
     (answers c dest name deadline))))
