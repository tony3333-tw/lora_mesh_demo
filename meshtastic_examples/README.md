# meshtastic_examples

The examples of [Meshtastic-Python-Examples](https://github.com/pdxlocations/Meshtastic-Python-Examples)
(pdxlocations, commit 3c56832), rewritten in **Erlang** (`src/mte_*.erl`) and **LFE**
(`src/mtl_*.lfe`), with **lora_mesh as the backend**.

The Python examples talk to one radio through the `meshtastic` library, or to a public
Meshtastic MQTT broker. These talk to **lora_mesh** instead, through your own MQTT broker:

```
radio(s) ── lora_mesh ── your MQTT broker ── mte (these examples)
                                       ├── lme (lora_mesh_examples)
                                       └── lora_mesh_client (Python)
```

lora_mesh keeps the only connection to each radio, so the examples never take a radio away from
it, and they reach every bridge lora_mesh has (on this machine or another). Nothing goes to a
public broker.

This version (0.4.0) has 20 examples. `dm`, `traceroute`, `request`, `send` and `foxhunt` ask
lora_mesh to send something and wait for the answer (`mesh/req`), so they need **lora_mesh 0.4.3**.
The others need lora_mesh 0.4.0. The admin examples are listed under
[Waiting for lora_mesh 0.4.4](#waiting-for-lora_mesh-044).

## Build and run

Needs Erlang/OTP 27+ and rebar3, like lora_mesh. The first build fetches emqtt, LFE and the gpb
and LFE rebar3 plugins, and generates the Meshtastic protobuf module `src/mt_pb.erl` from
`proto/` (for `decode` and `protos`). As with lora_mesh, that compile takes several minutes on a
Raspberry Pi.

```sh
cd meshtastic_examples
rebar3 escriptize                 # -> _build/default/bin/mte, one file
cp _build/default/bin/mte ~/bin/  # optional

mte                               # list of examples
mte nodedb                        # Erlang version
mte nodedb --lfe                  # LFE version
```

lora_mesh must be running and connected to the same broker. Without radios, run lora_mesh's
Meshtastic demo (`./lora_demo.sh` from the repository root, or
`lora_mesh_demo_meshtastic:start().` in `rebar3 as test shell`): its mesh has Hill top, School,
Farm, Tracker and later Dave, and a node that gets a direct message answers "got it: ...".

```sh
mte nodedb                        # Dave, Farm, Hill gw, Hill top, Home gw, School, Tracker
mte messages --seconds 30
mte dm -d School -m "hello"       # ACK: School has it, then School: got it: hello
mte dm -d '!12345678' -m "hello"  # nobody has that number: No ACK: MAX_RETRANSMIT
mte traceroute -d School          # Home gw --> Hill top (9.5dB) --> School (-3.5dB), and back
mte request -d Farm               # its battery, voltage, ...
mte request -d Tracker --what position
mte send --what position --lat 24.147 --lon 120.673 --alt 85
mte send --what waypoint --lat 24.146 --lon 120.679 -m "Meet here" -d School
mte foxhunt -d Tracker            # how strong is its signal now? and now?
mte chat -d "Hill top"            # type lines; "quit" ends
mte autoresponder -c 1
mte packets                       # every packet, parsed by port
mte channels                      # each bridge radio's channels
mte watchdog                      # lora_mesh and its bridges, up or down
mte mqtt-receive                  # everything lora_mesh publishes
```

## The examples

Every example takes `--host H` (localhost) and `--port N` (1883) for the broker, `--prefix P`
(mesh, as lora_mesh's `prefix`), and `--username U --password W` if the broker wants them. `-d
NODE` is a name ("Hill top", "hill"), an id (`!0a0b0c0d`) or a number (`168496141`). Add `--lfe`
to any example to run the LFE version.

| `mte` example | Python examples | Options |
|---|---|---|
| `messages` | print-messages.py, get-all-messages.py | `--seconds S` stops after S s |
| `autoresponder` | autoresponder.py, send-secondary.py | `-m TEXT`, `-c N` (channel 1 = send-secondary) |
| `chat` | send-and-receive.py | `-d NODE` or `-c N` |
| `dm` | send-direct-message.py | `-d NODE -m TEXT`, `--timeout S` for the ACK (30), `--wait S` for answers (10); needs lora_mesh 0.4.3 |
| `traceroute` | send-traceroute-simple.py, print-traceroute.py | `-d NODE`, `--hop-limit N` (3), `--timeout S` (60); needs lora_mesh 0.4.3 |
| `request` | request-telemetry-simple.py, request-enviroment-metrics.py, request-position.py, request-nodeinfo.py | `-d NODE`, `--what telemetry` (or `environment`, `power`, `local_stats`, `position`, `nodeinfo`), `--timeout S` (60); needs lora_mesh 0.4.3 |
| `send` | send-position.py, send-nodeinfo.py, send-telemetry.py, send-device-metrics.py, send-environment-metrics.py, send-waypoint.py | `--what position` (or `nodeinfo`, `telemetry`, `device`, `environment`, `waypoint`), `--lat --lon --alt`, `-m NAME` and `--expire S` (3600) for a waypoint, `-d NODE`, `-c N`; needs lora_mesh 0.4.3 |
| `foxhunt` | foxhunt.py, test-rssi-snr.py | `-d NODE`, `--every S` (15, at least 11), `--seconds S` stops after S s; needs lora_mesh 0.4.3 |
| `nodedb` | print-nodedb.py | `--json`, `--all` (MeshCore nodes too) |
| `packets` | print-packets.py, print-packets-basic.py, print-packets-json.py, print-packets-json-log.py, print-packets-json-log-and-plot.py | none, `--raw`, `--json`, `--log FILE`, `--counts` |
| `myinfo` | print-myNodeInfo | `--bridge ID` |
| `local-stats` | get-local-stats.py | `--bridge ID` |
| `channels` | get-channels.py | `--bridge ID` |
| `preset` | get-config-modem-preset.py | `--bridge ID` |
| `watchdog` | tcp_watchdog.py | `--every S` (10) |
| `decode` | decode-protobuf.py | `--hex HEX` or `--base64 B64`, `--type MSG` |
| `protos` | list-protos.py | |
| `mqtt-receive` | MQTT/receive-mqtt-packets.py | `--topic T1,T2` (`mesh/rx/#,mesh/node/#`) |
| `mqtt-send` | MQTT/send-mqtt-packets.py | `-m TEXT`, `-c N`, `-d '!id'` |
| `mqtt-client` | MQTT/mqtt-client.py | as mqtt-send, then prints what comes back |

`decode` and `protos` work on protobuf bytes alone and need neither lora_mesh nor a broker.

The three `mqtt-*` examples use plain emqtt and the `json` module, without `mtc`: they show
lora_mesh's topics as any MQTT client sees them.

```
mesh/rx/<from>           out        a text message (JSON)
mesh/node/<id>           out, kept  what lora_mesh knows about a node (JSON, retained)
mesh/packet/<from>       out        every packet, decoded by port (0.4.0)
mesh/bridge/<id>/info    out, kept  what a bridge's radio said when it connected (0.4.0)
mesh/bridge/<id>/status  out, kept  whether a bridge is connected (0.4.0)
mesh/status              out, kept  whether lora_mesh is up (0.4.0, the broker's last will)
mesh/req                 in         a request, with a name (ref) for its answer (0.4.3)
mesh/resp/<ref>          out        the answer to that request (0.4.3)
mesh/tx                  in         {"text": "...", "to": "!0a0b0c0d", "channel": 0}
```

From the Erlang shell instead of the escript:

```
rebar3 shell
1> mte:main(["nodedb", "--lfe"]).
2> C = mtc:connect(#{host => "localhost"}).
3> mtc:send_text(C, "hello", #{to => <<"!0c0c0c0c">>}).
```

(`chat` reads the keyboard, so run it with the escript rather than inside `rebar3 shell`.)

## What is different from the Python examples

- **Messages are JSON maps from lora_mesh** with binary keys: `maps:get(<<"text">>, Rx)`,
  `<<"from">>` as `"!0a0b0c0d"`. lora_mesh merges the copies its bridges hear and adds
  `bridges`.
- **Broadcasts go to the Meshtastic mesh** (`"protocol": "meshtastic"`), not to MeshCore radios
  lora_mesh may also have. Direct messages go wherever the node is.
- **dm** asks lora_mesh to wait for the ACK (`mesh/req`, lora_mesh 0.4.3) and says which one came:
  from the node itself ("has it"), or only from a node that passed the message on. Then it prints
  what the node sends back for `--wait` seconds.
- **traceroute** gets the route from lora_mesh already decoded: names or ids, SNR in dB. A radio sends
  one traceroute per 30 s; a second one too soon gets `RATE_LIMIT_EXCEEDED`. (The demo's fake boards
  have no such limit.)
- **request** says "has the question, but did not answer" when only the ACK came. Real nodes do that
  on purpose: they send their position once per 3 minutes, and may send their node info to the same
  asker only once per 12 hours. `NO_RESPONSE` means the node has no such data (no thermometer, say).
- **send** has no default position: the others believe what we send, and send-position.py's 45, -120
  would put your radio in the USA on everyone's map. `device` and `environment` do send sample values
  (69 %, 25.2 °C), so use those two in the demo, or with `-d` to a friend. To everyone, the answer is
  only "our radio has it"; with `-d` the node confirms it.
- **foxhunt** asks every 15 seconds, and not more often than every 11: a radio sends one telemetry
  request per 10 seconds, so the Python examples' "again at once" would mostly get
  `RATE_LIMIT_EXCEEDED`. It also says whether the answer came directly or over a hop: after a hop,
  SNR and RSSI are those of the node that repeated it, not the fox's.
- **nodedb** lists every node any bridge has heard, with which bridges heard it and their SNR.
  It has no per-node SNR, hops, channel use or MAC address.
- **autoresponder** does not answer its own reply text, so two of them don't answer each other
  for ever.
- **myinfo, channels, preset, local-stats** show every bridge's radio, not one radio; `--bridge
  ID` picks one. Private channel keys show as "(hidden)", because lora_mesh does not publish
  secrets unless its config says `{show_secrets, true}`.
- **packets** gets one copy of each packet, with `bridges` saying which bridges heard it.
  `--counts` prints text bar charts every 10 s instead of opening a matplotlib window.
- **watchdog** watches lora_mesh and its bridges instead of one TCP link: lora_mesh reconnects
  its radios by itself, and the watchdog says what is up and what is down.
- **mqtt-send** sends texts as the bridge's own radio, so there is no made-up "Bottastic" node, no
  node info and no position.
- **mqtt-receive** gets JSON that the radios have already decrypted, from your broker; the Python
  example gets encrypted protobuf from the public broker and decrypts it.

## Waiting for lora_mesh 0.4.4

The other Python examples change a radio's settings (admin), which lora_mesh does not accept yet.
The plan:

| lora_mesh adds | Examples it enables | Python examples |
|---|---|---|
| 0.4.4: admin through `mesh/req`, **off unless lora_mesh's config turns it on** | `save-channel`, `admin-keys`, `set-url` | save-channel.py, save-admin-keys.py, set-URL.py |

Not planned: MQTT/serial-mqtt.py (a radio's packets to an MQTT broker) is what lora_mesh itself
does.

Admin stays off by default because anyone who can publish to the broker could otherwise change
the radios' channels and keys.

## The code

| Module | What |
|---|---|
| `mtc` | a small client for lora_mesh: connect, node list, bridges, find a node, send a text, wait for messages and packets. What `meshtastic.tcp_interface` does for the Python examples, through lora_mesh |
| `mtp` | Meshtastic protobufs as maps (decode, compact), for `decode` |
| `mte` | the command line |
| `mt_pb` | generated from `proto/` by gpb at build time |

Messages arrive in the process that called `mtc:connect/1`; `mtc:next/2` waits for the next one.

```erlang
%% mte_messages.erl
case mtc:next(C, mtc:left(Deadline)) of
    {rx, #{<<"text">> := Text}} ->
        io:format("~ts~n", [Text]),
        ...
```

```lisp
;; mtl_messages.lfe
(case (mtc:next c (mtc:left deadline))
  ((tuple 'rx (map #"text" text))
   (io:format "~ts~n" (list text))
   ...
```

## Tests

```sh
rebar3 eunit      # mtc's node lookup, topics (0.4.0 ones too) and mesh/tx and mesh/req JSON, both languages' tx, mtp
```

The examples themselves were run against lora_mesh's Meshtastic demo, in both languages.

## Licence

GPL-3.0, like the Python examples it follows and the Meshtastic protobufs in `proto/`
(see `proto/LICENSE.meshtastic-protobufs`).
