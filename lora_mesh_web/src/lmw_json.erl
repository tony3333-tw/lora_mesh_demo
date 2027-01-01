%%% lora_mesh's MQTT messages -> our records.
%%%
%%%   mesh/node/<id>              {put, #node{}}
%%%   mesh/bridge/<id>/status     {put, #bridge{}}
%%%   mesh/status                 {lora_mesh, up | down}
%%%
%%% An empty message on a retained topic means "forget this one":
%%% {delete, node | bridge, Id}. Anything else, or JSON that is not as we
%%% expect: ignore.
%%%
%%% This is the only module that sees JSON maps. Every value is checked
%%% here, because anybody who can reach the broker can write to it.
-module(lmw_json).

-export([message/2]).

-include("lora_mesh_web.hrl").

%% Topic is without the prefix: [<<"node">>, <<"!0a0b0c0d">>]
message([<<"node">>, Id], <<>>) ->
    {delete, node, Id};
message([<<"bridge">>, Id, <<"status">>], <<>>) ->
    {delete, bridge, Id};
message(Topic, Payload) ->
    try json:decode(Payload) of
        Map when is_map(Map) ->
            record(Topic, Map);
        _ ->
            ignore
    catch
        error:_ ->
            ignore
    end.

record([<<"node">>, Id], Map) ->
    {put, #node{id = Id,
                protocol = text(<<"protocol">>, Map),
                name = text(<<"long_name">>, Map),
                battery = number(<<"battery_level">>, Map),
                place = place(Map),
                last_heard = integer(<<"last_heard">>, Map),
                heard_by = heard_by(Map)}};
record([<<"bridge">>, Id, <<"status">>], Map) ->
    {put, #bridge{id = Id,
                  protocol = text(<<"protocol">>, Map),
                  connected = maps:get(<<"connected">>, Map, false) =:= true}};
record([<<"status">>], #{<<"online">> := true}) ->
    {lora_mesh, up};
record([<<"status">>], #{<<"online">> := false}) ->
    {lora_mesh, down};
record(_Topic, _Map) ->
    ignore.

place(#{<<"position">> := #{<<"latitude">> := Lat, <<"longitude">> := Lon} = Pos})
  when is_number(Lat), abs(Lat) =< 90, is_number(Lon), abs(Lon) =< 180 ->
    #place{latitude = Lat,
           longitude = Lon,
           altitude = number(<<"altitude">>, Pos)};
place(_Map) ->
    undefined.

%% {"home": {"at": 1798825026, "rxq": {"rx_snr": 4.75, ...}}, ...}
heard_by(#{<<"heard_by">> := Bridges}) when is_map(Bridges) ->
    [heard(Bridge, Info) || {Bridge, Info} <- lists:sort(maps:to_list(Bridges)),
                            is_map(Info)];
heard_by(_Map) ->
    [].

heard(Bridge, Info) ->
    Snr = case Info of
              #{<<"rxq">> := #{} = Rxq} ->
                  number(<<"rx_snr">>, Rxq);
              _ ->
                  undefined
          end,
    #heard{bridge = Bridge,
           at = integer(<<"at">>, Info),
           snr = Snr}.

%% A field of the right kind, or undefined (missing, null, or wrong)
text(Key, Map) ->
    case Map of
        #{Key := V} when is_binary(V) ->
            V;
        _ ->
            undefined
    end.

number(Key, Map) ->
    case Map of
        #{Key := V} when is_number(V) ->
            V;
        _ ->
            undefined
    end.

integer(Key, Map) ->
    case Map of
        #{Key := V} when is_integer(V) ->
            V;
        _ ->
            undefined
    end.
