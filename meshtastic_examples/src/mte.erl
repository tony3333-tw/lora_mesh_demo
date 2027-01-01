%%
%% mte: run one example from the command line (rebar3 escriptize builds
%% _build/default/bin/mte), or from `rebar3 shell':
%%
%%   mte nodedb                        the Erlang version
%%   mte nodedb --lfe                  the LFE version
%%   mte nodedb --host 192.168.1.10    lora_mesh's broker on another machine
%%
%%   1> mte:main(["nodedb", "--lfe"]).
%%
%% The examples talk to lora_mesh through its MQTT broker; lora_mesh
%% holds the connections to the radios.
%%
%% Options (all optional; each example says which it uses):
%%   broker:  --host H (localhost) --port N (1883) --prefix P (mesh)
%%            --username U --password W
%%   what:    -d/--dest NODE  -m/--message TEXT  -c/--channel N
%%            --bridge ID  --seconds S  --wait S  --every S  --all
%%            --timeout S  --hop-limit N  --what WHAT
%%            --lat DEG  --lon DEG  --alt M  --expire S
%%   output:  --json  --raw  --log FILE  --counts  --topic T1,T2
%%   decode:  --type MSG  --hex HEX  --base64 B64
%%
-module(mte).

-export([main/1]).

%% example -> {Erlang module, LFE module, the Python examples it follows}
-define(EXAMPLES,
        [{"messages", mte_messages, mtl_messages, "print-messages.py, get-all-messages.py"},
         {"autoresponder", mte_autoresponder, mtl_autoresponder, "autoresponder.py, send-secondary.py"},
         {"chat", mte_chat, mtl_chat, "send-and-receive.py"},
         {"dm", mte_dm, mtl_dm, "send-direct-message.py"},
         {"traceroute", mte_traceroute, mtl_traceroute,
          "send-traceroute-simple.py, print-traceroute.py"},
         {"request", mte_request, mtl_request,
          "request-telemetry-simple.py, request-enviroment-metrics.py,\n"
          "                    request-position.py, request-nodeinfo.py"},
         {"send", mte_send, mtl_send,
          "send-position.py, send-nodeinfo.py, send-telemetry.py,\n"
          "                    send-device-metrics.py, send-environment-metrics.py, send-waypoint.py"},
         {"foxhunt", mte_foxhunt, mtl_foxhunt, "foxhunt.py, test-rssi-snr.py"},
         {"nodedb", mte_nodedb, mtl_nodedb, "print-nodedb.py"},
         {"packets", mte_packets, mtl_packets,
          "print-packets.py, print-packets-basic.py, print-packets-json.py,\n"
          "                    print-packets-json-log.py, print-packets-json-log-and-plot.py"},
         {"myinfo", mte_myinfo, mtl_myinfo, "print-myNodeInfo"},
         {"local-stats", mte_local_stats, mtl_local_stats, "get-local-stats.py"},
         {"channels", mte_channels, mtl_channels, "get-channels.py"},
         {"preset", mte_preset, mtl_preset, "get-config-modem-preset.py"},
         {"watchdog", mte_watchdog, mtl_watchdog, "tcp_watchdog.py"},
         {"decode", mte_decode, mtl_decode, "decode-protobuf.py"},
         {"protos", mte_protos, mtl_protos, "list-protos.py"},
         {"mqtt-receive", mte_mqtt_receive, mtl_mqtt_receive, "MQTT/receive-mqtt-packets.py"},
         {"mqtt-send", mte_mqtt_send, mtl_mqtt_send, "MQTT/send-mqtt-packets.py"},
         {"mqtt-client", mte_mqtt_client, mtl_mqtt_client, "MQTT/mqtt-client.py"}]).

main([Name | Args]) ->
    %% print names and emoji as they are, not as \x{...}
    ok = io:setopts(standard_io, [{encoding, unicode}]),
    case lists:keyfind(Name, 1, ?EXAMPLES) of
        {Name, Erl, Lfe, _Like} ->
            with_options(Args, fun(Opts) ->
                                       Module = case maps:get(lfe, Opts, false) of
                                                    true -> Lfe;
                                                    false -> Erl
                                                end,
                                       run(Module, Opts)
                               end);
        false ->
            usage()
    end;
main([]) ->
    usage().

with_options(Args, Fun) ->
    try options(Args, #{}) of
        Opts -> Fun(Opts)
    catch
        throw:{bad_option, Opt} ->
            io:format("unknown or incomplete option: ~ts~n", [Opt]),
            usage()
    end.

run(Module, Opts) ->
    try
        Module:run(Opts)
    catch
        error:{mqtt_connect, Reason} ->
            io:format("cannot reach the MQTT broker at ~s:~p (~p)~n"
                      "(is it running, and is lora_mesh connected to it?)~n",
                      [maps:get(host, Opts, "localhost"), maps:get(port, Opts, 1883), Reason]);
        error:{unknown_node, Dest} ->
            io:format("lora_mesh knows no node '~ts' (use a name, !id or number; "
                      "mte nodedb lists them)~n", [Dest]);
        error:{missing_option, Option} ->
            io:format("this example needs ~s~n", [Option])
    end.

usage() ->
    io:format("usage: mte EXAMPLE [--lfe] [options]~n~n"
              "through lora_mesh (--host H --port N --prefix P, default localhost:1883 mesh):~n"),
    [io:format("  ~-14s ~s~n", [Name, Like]) || {Name, _, _, Like} <- ?EXAMPLES],
    io:format("~nsee README.md for each example's options, and for the examples~n"
              "that wait for lora_mesh 0.4.4~n").

options([], Opts) ->
    Opts;
options(["--lfe" | Rest], Opts) -> options(Rest, Opts#{lfe => true});
options(["--json" | Rest], Opts) -> options(Rest, Opts#{json => true});
options(["--all" | Rest], Opts) -> options(Rest, Opts#{all => true});
options(["--raw" | Rest], Opts) -> options(Rest, Opts#{raw => true});
options(["--counts" | Rest], Opts) -> options(Rest, Opts#{counts => true});
options(["--log", V | Rest], Opts) -> options(Rest, Opts#{log => V});
options(["--bridge", V | Rest], Opts) -> options(Rest, Opts#{bridge => V});
options(["--every", V | Rest], Opts) -> options(Rest, Opts#{every => int(V)});
options(["--host", V | Rest], Opts) -> options(Rest, Opts#{host => V});
options(["--port", V | Rest], Opts) -> options(Rest, Opts#{port => int(V)});
options(["--prefix", V | Rest], Opts) -> options(Rest, Opts#{prefix => V});
options(["--username", V | Rest], Opts) -> options(Rest, Opts#{username => V});
options(["--password", V | Rest], Opts) -> options(Rest, Opts#{password => V});
options([D, V | Rest], Opts) when D =:= "-d"; D =:= "--dest" ->
    options(Rest, Opts#{dest => V});
options([M, V | Rest], Opts) when M =:= "-m"; M =:= "--message" ->
    options(Rest, Opts#{message => V});
options([C, V | Rest], Opts) when C =:= "-c"; C =:= "--channel" ->
    options(Rest, Opts#{channel => int(V)});
options(["--seconds", V | Rest], Opts) -> options(Rest, Opts#{seconds => int(V)});
options(["--wait", V | Rest], Opts) -> options(Rest, Opts#{wait => int(V)});
options(["--timeout", V | Rest], Opts) -> options(Rest, Opts#{timeout => int(V)});
options(["--hop-limit", V | Rest], Opts) -> options(Rest, Opts#{hop_limit => int(V)});
options(["--what", V | Rest], Opts) -> options(Rest, Opts#{what => V});
options(["--lat", V | Rest], Opts) -> options(Rest, Opts#{lat => num(V)});
options(["--lon", V | Rest], Opts) -> options(Rest, Opts#{lon => num(V)});
options(["--alt", V | Rest], Opts) -> options(Rest, Opts#{alt => int(V)});
options(["--expire", V | Rest], Opts) -> options(Rest, Opts#{expire => int(V)});
options(["--topic", V | Rest], Opts) -> options(Rest, Opts#{topics => string:lexemes(V, ",")});
options(["--type", V | Rest], Opts) -> options(Rest, Opts#{type => V});
options(["--hex", V | Rest], Opts) -> options(Rest, Opts#{hex => V});
options(["--base64", V | Rest], Opts) -> options(Rest, Opts#{base64 => V});
options([Other | _], _Opts) ->
    throw({bad_option, Other}).

%% 24.147 or 24
num(V) ->
    try list_to_float(V)
    catch error:badarg -> int(V)
    end.

int(V) ->
    try list_to_integer(V)
    catch error:badarg -> throw({bad_option, V})
    end.
