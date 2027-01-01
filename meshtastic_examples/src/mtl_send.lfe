;;;
;;; Send one packet of our radio's data, like the send-*.py examples.
;;; The LFE twin of mte_send.erl; needs lora_mesh 0.4.3.
;;;
;;;   mte send --lfe --what position --lat 24.147 --lon 120.673 --alt 85
;;;   mte send --lfe --what nodeinfo
;;;   mte send --lfe --what telemetry
;;;   mte send --lfe --what device | environment      (sample values)
;;;   mte send --lfe --what waypoint --lat 24.146 --lon 120.679 -m "Meet here"
;;;

(defmodule mtl_send
  (export (run 1)
          (fields 2)))

(defun run (opts)
  (let* ((what (maps:get 'what opts "position"))
         (fields (fields what opts))
         (c (mtc:connect opts))
         ((tuple name opts2) (receiver c opts)))
    (io:format "Sending ~ts to ~ts...~n" (list what name))
    (case (mtc:request c #"send" fields opts2)
      ((tuple 'ok (map #"ack" #"sent"))
       (io:format "Sent: our radio has it (nobody confirms what goes to everyone)~n"))
      ((tuple 'ok (map #"ack" #"received"))
       (io:format "ACK: ~ts has it~n" (list name)))
      ((tuple 'ok (map #"ack" #"relayed"))
       (io:format "Another node passed it on, but no ACK from ~ts: it may have arrived~n"
                  (list name)))
      ((tuple 'error reason)
       (io:format "Not sent, or not confirmed: ~ts~n" (list reason)))
      ('no_answer
       (io:format "No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")))
    (mtc:disconnect c)))

;; everyone, or the node given with -d
(defun receiver (c opts)
  (case (maps:is_key 'dest opts)
    ('true
     (let* ((names (mtc:names (mtc:nodes c opts)))
            (dest (mtc:dest c opts)))
       (tuple (mtc:name names dest) (maps:put 'to dest opts))))
    ('false
     (tuple #"everyone" opts))))

;; What to send, as the JSON fields of the request
(defun fields
  (("position" opts)
   (let ((alt (case (maps:find 'alt opts)
                ((tuple 'ok a) (map #"altitude" a))
                ('error (map)))))
     (map #"what" #"position"
          #"position" (maps:merge (place opts) alt))))
  (("waypoint" opts)
   (let* ((name (unicode:characters_to_binary (maps:get 'message opts "Point 1")))
          (expire (+ (erlang:system_time 'second) (maps:get 'expire opts 3600)))
          (waypoint (map #"name" name
                         #"expire" expire
                         #"icon" #x1F4CD)))     ; the round pushpin emoji
     (map #"what" #"waypoint"
          #"waypoint" (maps:merge (place opts) waypoint))))
  (("device" _opts)
   (let ((metrics (map #"battery_level" 69
                       #"voltage" 4.1
                       #"channel_utilization" 42.0
                       #"air_util_tx" 1.0)))
     (map #"what" #"telemetry"
          #"telemetry" (map #"device_metrics" metrics))))
  (("environment" _opts)
   (let ((metrics (map #"temperature" 25.2
                       #"relative_humidity" 69.0)))
     (map #"what" #"environment"
          #"telemetry" (map #"environment_metrics" metrics))))
  ((what _opts)
   ;; nodeinfo, telemetry: lora_mesh fills in our radio's own
   (map #"what" (unicode:characters_to_binary what))))

(defun place
  (((map 'lat lat 'lon lon))
   (map #"latitude" lat #"longitude" lon))
  ((_opts)
   (error (tuple 'missing_option "--lat and --lon"))))
