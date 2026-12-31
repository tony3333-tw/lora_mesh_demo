%%
%% Ask a node for something and print its answer, like the request-*.py
%% examples:
%%
%%   mte request -d Farm                       telemetry (battery, voltage, ...),
%%                                             request-telemetry-simple.py
%%   mte request -d Farm --what environment    request-enviroment-metrics.py
%%   mte request -d Farm --what position       request-position.py
%%   mte request -d Farm --what nodeinfo       request-nodeinfo.py
%%
%% Also --what local_stats | power (other telemetry kinds). The answer
%% is printed the way the Python library prints it.
%%
%% Needs lora_mesh 0.4.3. Real nodes do not answer every time: a position
%% once per 3 minutes, node info once per 12 hours to the same asker.
%%
-module(mte_request).

-export([run/1]).
-export([lines/1]).

run(Opts) ->
    C = mtc:connect(Opts),
    Names = mtc:names(mtc:nodes(C, Opts)),
    Dest = mtc:dest(C, Opts),
    Name = mtc:name(Names, Dest),
    What = unicode:characters_to_binary(maps:get(what, Opts, "telemetry")),
    io:format("Asking ~ts for its ~ts, waiting for the answer...~n", [Name, What]),
    case mtc:request(C, <<"request">>, #{<<"what">> => What},
                     maps:merge(#{timeout => 60}, Opts#{to => Dest})) of
        {ok, Answer} -> io:format("~ts", [lines(Answer)]);
        {error, <<"no_reply">>} -> io:format("~ts has the question, but did not answer~n", [Name]);
        {error, Reason} -> io:format("No answer: ~ts~n", [Reason]);
        no_answer -> io:format("No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")
    end,
    mtc:disconnect(C).

%% The answer as text
lines(#{<<"telemetry">> := #{<<"device_metrics">> := M}}) ->
    ["Telemetry received:\n",
     line("Battery level: ~ts%~n", M, <<"battery_level">>),
     line("Voltage: ~ts V~n", M, <<"voltage">>),
     line("Total channel utilization: ~ts%~n", M, <<"channel_utilization">>),
     line("Transmit air utilization: ~ts%~n", M, <<"air_util_tx">>),
     line("Uptime: ~ts s~n", M, <<"uptime_seconds">>)];
lines(#{<<"telemetry">> := Telemetry}) ->
    ["Telemetry received:\n"
     | [[Kind, ":\n",
         [["  ", K, ": ", number(V), "\n"] || {K, V} <- lists:sort(maps:to_list(Values))]]
        || {Kind, Values} <- maps:to_list(maps:remove(<<"time">>, Telemetry))]];
lines(#{<<"position">> := Pos}) ->
    Where = case Pos of
                #{<<"latitude">> := Lat, <<"longitude">> := Lon} ->
                    ["(", mtc:show(Lat), ", ", mtc:show(Lon), ")"];
                _ ->
                    "(unknown)"
            end,
    Precision = case maps:get(<<"precision_bits">>, Pos, 0) of
                    32 -> " full precision";
                    0 -> " position disabled";
                    Bits -> io_lib:format(" precision:~p", [Bits])
                end,
    ["Position received: ", Where, line(" ~tsm", Pos, <<"altitude">>), Precision, "\n"];
lines(#{<<"user">> := User}) ->
    ["Node info received:\n", mtc:json(User), "\n"].

line(Format, Map, Key) ->
    case Map of
        #{Key := V} -> io_lib:format(Format, [number(V)]);
        _ -> []
    end.

%% two decimals are enough for a measured value
number(V) when is_float(V) -> float_to_binary(V, [{decimals, 2}]);
number(V) -> mtc:show(V).
