;;; File    : lmwl_page.lfe
;;; Purpose : The page as Yaws ehtml terms, in LFE. lmw_page.erl is the
;;;           same page in Erlang.
;;;
;;; The .yaws pages in priv/www/lfe are one call each: index.yaws (page),
;;; live.yaws (live) and version.yaws (update).
;;;
;;; ehtml is tuples and lists. The backquote writes them as they look,
;;; and a comma puts a value in:
;;;
;;;   `#(td () ,(lmw_text:battery b))  is  {td, [], lmw_text:battery(B)}

(defmodule lmwl_page
  "The page, from records to ehtml."
  (export (page 2) (live 1) (version 0) (update 2)))

(include-file "lora_mesh_web.hrl")

(defun page (view version)
  "view version
   The whole page. version is (version) when the page was made."
  `#(html (#(lang "en"))
     (#(head ()
        (#(meta (#(charset "utf-8")))
         #(meta (#(name "viewport")
                 #(content "width=device-width, initial-scale=1")))
         #(title () "lora_mesh")
         #(link (#(rel "stylesheet") #(href "/static/leaflet.css")))
         #(link (#(rel "stylesheet") #(href "/static/lora_mesh_web.css")))
         #(script (#(src "/static/htmx.min.js")) ())
         #(script (#(src "/static/leaflet.js")) ())
         #(script (#(src "/static/map.js") defer) ())))
      #(body ()
        (#(header ()
           #(h1 () "lora_mesh"))
         ,(update-check version)
         #(div (#(id "map")) ())
         #(main (#(id "live")
                 #(hx-get "/lfe/live.yaws")
                 #(hx-trigger "every 2s"))
           ,(live view))
         #(footer ()
           ("This page is written in LFE. "
            #(a (#(href "/")) "The same page in Erlang"))))))))

;; Every 30 s: is this page still the running version?
(defun update-check (version)
  `#(div (#(hx-get ,(++ "/lfe/version.yaws?v=" version))
          #(hx-trigger "every 30s"))
     ()))

(defun live
  "view
   What changes: the lights, the places for the map, and the table."
  ([(match-view now now server server bridges bridges nodes nodes)]
   `(#(section (#(class "status"))
       (,(broker server)
        ,(lora-mesh server)
        ,(lc ((<- b bridges)) (bridge b server))
        #(span (#(class "clock")) ,(lmw_text:clock now))))
     ,(places nodes)
     #(table ()
       (#(thead ()
          #(tr () ,(titles '("Node" "Battery" "Position" "Last heard" "Heard by"))))
        #(tbody () ,(rows nodes now)))))))

(defun titles (ts)
  (lc ((<- t ts)) `#(th () ,t)))

;;; Keeping an open tab current

(defun version ()
  "This module's MD5: it changes when the module is rebuilt with a change."
  (binary_to_list (binary:encode_hex (module_info 'md5) 'lowercase)))

(defun update
  "old new
   The answer to a tab whose page is version old."
  ([v v] #(ehtml ()))
  ([_old _new]
   '(#(header #("HX-Refresh" "true"))
     #(ehtml ()))))

;;; Status

(defun broker
  ([(match-server broker 'up)] (light "up" "MQTT broker"))
  ([(match-server broker 'down)] (light "down" "MQTT broker: no connection")))

(defun lora-mesh
  ([(match-server broker 'down)] (light "unknown" "lora_mesh: not known"))
  ([(match-server lora_mesh 'up)] (light "up" "lora_mesh"))
  ([(match-server lora_mesh 'down)] (light "down" "lora_mesh: stopped"))
  ([(match-server lora_mesh 'unknown)] (light "unknown" "lora_mesh: not known")))

;; A bridge's status stays on the broker when lora_mesh stops, so it only
;; counts while lora_mesh is up.
(defun bridge
  ([(match-bridge id id connected c) (match-server broker 'up lora_mesh 'up)]
   (if c
     (light "up" `("bridge " ,(lmw_text:esc id)))
     (light "down" `("bridge " ,(lmw_text:esc id) ": no radio"))))
  ([(match-bridge id id) _server]
   (light "unknown" `("bridge " ,(lmw_text:esc id)))))

(defun light (class text)
  `#(span (#(class ("light " ,class))) ,text))

;;; The map

;; A hidden list of the nodes that have a position; map.js makes the pins
;; on the map the same as this list.
(defun places (nodes)
  `#(ul (#(id "places") hidden)
     ,(lc ((<- n nodes) (=/= (node-place n) 'undefined)) (place n))))

(defun place
  ([(= (match-node id id place (match-place latitude lat longitude lon)) n)]
   `#(li (#(data-id ,(lmw_text:esc id))
          #(data-lat ,(lmw_text:degrees lat))
          #(data-lon ,(lmw_text:degrees lon)))
      ,(lmw_text:esc (lmw_text:name n)))))

;;; Nodes

(defun rows
  ([() _now] '#(tr () #(td (#(colspan 5)) "No nodes yet.")))
  ([nodes now] (lc ((<- n nodes)) (row n now))))

(defun row
  ([(= (match-node id id battery b place p last_heard last heard_by hs) n) now]
   `#(tr ()
      (#(td ()
         (#(b () ,(lmw_text:esc (lmw_text:name n)))
          " "
          #(small () ,(lmw_text:esc id))))
       #(td () ,(lmw_text:battery b))
       #(td () ,(lmw_text:place p))
       #(td () ,(lmw_text:ago last now))
       #(td () ,(lc ((<- h hs))
                  `#(span (#(class "heard")) ,(lmw_text:heard h))))))))
