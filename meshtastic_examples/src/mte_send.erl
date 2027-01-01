%%
%% Send one packet of our radio's data, like the send-*.py examples:
%%
%%   mte send --what position --lat 24.147 --lon 120.673 --alt 85
%%                                     send-position.py
%%   mte send --what nodeinfo          send-nodeinfo.py (our radio's own name)
%%   mte send --what telemetry         send-telemetry.py (our radio's own battery, ...)
%%   mte send --what device            send-device-metrics.py (sample values: 69%, 4.1 V)
%%   mte send --what environment       send-environment-metrics.py (sample values: 25.2 C, 69%)
%%   mte send --what waypoint --lat 24.146 --lon 120.679 -m "Meet here"
%%                                     send-waypoint.py (for --expire seconds, 3600)
%%
%% To everyone, or with -d NODE to one node, which confirms it. -c N
%% sends on channel N. Needs lora_mesh 0.4.3.
%%
%% The others believe what we send: a wrong position puts our radio at a
%% wrong place on everyone's map. So there is no default position.
%%
-module(mte_send).

-export([run/1]).
-export([fields/2]).

run(Opts) ->
    What = maps:get(what, Opts, "position"),
    Fields = fields(What, Opts),
    C = mtc:connect(Opts),
    {Name, Opts2} = case Opts of
                        #{dest := _} ->
                            Names = mtc:names(mtc:nodes(C, Opts)),
                            Dest = mtc:dest(C, Opts),
                            {mtc:name(Names, Dest), Opts#{to => Dest}};
                        _ ->
                            {<<"everyone">>, Opts}
                    end,
    io:format("Sending ~ts to ~ts...~n", [What, Name]),
    case mtc:request(C, <<"send">>, Fields, Opts2) of
        {ok, #{<<"ack">> := <<"sent">>}} ->
            io:format("Sent: our radio has it (nobody confirms what goes to everyone)~n");
        {ok, #{<<"ack">> := <<"received">>}} ->
            io:format("ACK: ~ts has it~n", [Name]);
        {ok, #{<<"ack">> := <<"relayed">>}} ->
            io:format("Another node passed it on, but no ACK from ~ts: it may have arrived~n", [Name]);
        {error, Reason} ->
            io:format("Not sent, or not confirmed: ~ts~n", [Reason]);
        no_answer ->
            io:format("No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")
    end,
    mtc:disconnect(C).

%% What to send, as the JSON fields of the request
fields("position", Opts) ->
    Alt = case Opts of
              #{alt := A} -> #{<<"altitude">> => A};
              _ -> #{}
          end,
    #{<<"what">> => <<"position">>,
      <<"position">> => maps:merge(place(Opts), Alt)};
fields("waypoint", Opts) ->
    Name = unicode:characters_to_binary(maps:get(message, Opts, "Point 1")),
    Waypoint = #{<<"name">> => Name,
                 <<"expire">> => erlang:system_time(second) + maps:get(expire, Opts, 3600),
                 <<"icon">> => 16#1F4CD},                    % the round pushpin emoji
    #{<<"what">> => <<"waypoint">>,
      <<"waypoint">> => maps:merge(place(Opts), Waypoint)};
fields("device", _Opts) ->
    Metrics = #{<<"battery_level">> => 69,
                <<"voltage">> => 4.1,
                <<"channel_utilization">> => 42.0,
                <<"air_util_tx">> => 1.0},
    #{<<"what">> => <<"telemetry">>,
      <<"telemetry">> => #{<<"device_metrics">> => Metrics}};
fields("environment", _Opts) ->
    Metrics = #{<<"temperature">> => 25.2,
                <<"relative_humidity">> => 69.0},
    #{<<"what">> => <<"environment">>,
      <<"telemetry">> => #{<<"environment_metrics">> => Metrics}};
fields(What, _Opts) ->
    %% nodeinfo, telemetry: lora_mesh fills in our radio's own
    #{<<"what">> => unicode:characters_to_binary(What)}.

place(#{lat := Lat, lon := Lon}) ->
    #{<<"latitude">> => Lat, <<"longitude">> => Lon};
place(_Opts) ->
    error({missing_option, "--lat and --lon"}).
