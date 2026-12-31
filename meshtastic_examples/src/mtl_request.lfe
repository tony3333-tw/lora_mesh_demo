;;;
;;; Ask a node for something and print its answer, like the
;;; request-*.py examples. The LFE twin of mte_request.erl; needs
;;; lora_mesh 0.4.3.
;;;
;;;   mte request --lfe -d Farm                       telemetry (battery, voltage, ...)
;;;   mte request --lfe -d Farm --what environment
;;;   mte request --lfe -d Farm --what position
;;;   mte request --lfe -d Farm --what nodeinfo
;;;   also --what local_stats | power
;;;

(defmodule mtl_request
  (export (run 1)
          (lines 1)))

(defun run (opts)
  (let* ((c (mtc:connect opts))
         (names (mtc:names (mtc:nodes c opts)))
         (dest (mtc:dest c opts))
         (name (mtc:name names dest))
         (what (unicode:characters_to_binary (maps:get 'what opts "telemetry")))
         (req-opts (maps:merge (map 'timeout 60)
                               (maps:put 'to dest opts))))
    (io:format "Asking ~ts for its ~ts, waiting for the answer...~n" (list name what))
    (case (mtc:request c #"request" (map #"what" what) req-opts)
      ((tuple 'ok answer)
       (io:format "~ts" (list (lines answer))))
      ((tuple 'error #"no_reply")
       (io:format "~ts has the question, but did not answer~n" (list name)))
      ((tuple 'error reason)
       (io:format "No answer: ~ts~n" (list reason)))
      ('no_answer
       (io:format "No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")))
    (mtc:disconnect c)))

;; The answer as text
(defun lines
  (((map #"telemetry" (map #"device_metrics" m)))
   (list "Telemetry received:\n"
         (line "Battery level: ~ts%~n" m #"battery_level")
         (line "Voltage: ~ts V~n" m #"voltage")
         (line "Total channel utilization: ~ts%~n" m #"channel_utilization")
         (line "Transmit air utilization: ~ts%~n" m #"air_util_tx")
         (line "Uptime: ~ts s~n" m #"uptime_seconds")))
  (((map #"telemetry" telemetry))
   (list "Telemetry received:\n"
         (lists:map
          (match-lambda
            (((tuple kind values))
             (list kind
                   ":\n"
                   (lists:map
                    (match-lambda
                      (((tuple k v))
                       (list "  " k ": " (number v) "\n")))
                    (lists:sort (maps:to_list values))))))
          (maps:to_list (maps:remove #"time" telemetry)))))
  (((map #"position" pos))
   (list "Position received: "
         (case pos
           ((map #"latitude" lat #"longitude" lon)
            (list "(" (mtc:show lat) ", " (mtc:show lon) ")"))
           (_
            "(unknown)"))
         (line " ~tsm" pos #"altitude")
         (case (maps:get #"precision_bits" pos 0)
           (32 " full precision")
           (0 " position disabled")
           (bits (io_lib:format " precision:~p" (list bits))))
         "\n"))
  (((map #"user" user))
   (list "Node info received:\n" (mtc:json user) "\n")))

(defun line (format m key)
  (case (maps:find key m)
    ((tuple 'ok v)
     (io_lib:format format (list (number v))))
    ('error
     '())))

;; two decimals are enough for a measured value
(defun number
  ((v) (when (is_float v))
   (float_to_binary v '(#(decimals 2))))
  ((v)
   (mtc:show v)))
