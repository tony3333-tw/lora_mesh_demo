%%
%% Requests to the Meshtastic mesh (0.4.3): what to send for one, and
%% how to read the answer. lora_mesh_node (the bridge) sends the packet,
%% remembers its id, and asks answer/3 about every packet that says "this
%% is for packet <id>" (request_id).
%%
%% Only functions, no process: a new type of request needs a new clause
%% here, not in the bridge, the router or the MQTT connector.
%%
%%   type         sends                      is answered by
%%   text         TEXT_MESSAGE_APP, direct   the ACK (ROUTING_APP)
%%   traceroute   TRACEROUTE_APP, empty      TRACEROUTE_APP: who passed the
%%                                           request and the answer on
%%   request      TELEMETRY_APP,             the same port, with the other
%%                POSITION_APP or            node's data; what is one of
%%                NODEINFO_APP               telemetry | environment | power |
%%                                           local_stats | position | nodeinfo
%%   send         our own data: TELEMETRY_,  to one node: the ACK, as for text;
%%                POSITION_, NODEINFO_ or    to everyone: nobody answers, so
%%                WAYPOINT_APP               "sent" if our radio has reported
%%                                           no error after 2 s
%%
%% Two kinds of ACK reach a Meshtastic sender:
%%   from the destination    it has the message: "ack": "received"
%%   from our own radio      it heard another node repeat the message, so
%%                           the message is on its way, but nobody says
%%                           that it arrived: "ack": "relayed"
%% So "relayed" is only noted; the request keeps waiting for "received"
%% until its time is up.
%%
%% A traceroute and a request get such ACKs too; they are not the answer.
%% But if the node said "I have it" and then nothing, the error is
%% no_reply, not timeout. Firmware does that on purpose: a node sends its
%% position once per 3 minutes, and its node info to the same asker once
%% per 12 hours.
%%
%% Errors count for every type: 'MAX_RETRANSMIT' (nobody has it),
%% 'NO_RESPONSE' (it has no such data), 'RATE_LIMIT_EXCEEDED' (our radio
%% was asked again too soon: one traceroute per 30 s, one telemetry or
%% position per 10 s).
%%
-module(lora_mesh_request).

-export([data/2]).
-export([wait/1]).
-export([answer/3]).
-export([own/2]).

-include("lora_mesh.hrl").
-include("meshtastic/mesh.hrl").

%% to everyone: how long an error from our own radio may take
-define(SENT_MS, 2000).

%% a waypoint without an expiry time is shown for an hour
-define(WAYPOINT_S, 3600).

%% firmware's buffers for a waypoint's texts, less the closing zero
%% (mesh.options); a longer one does not decode there
-define(WAYPOINT_NAME_MAX, 29).
-define(WAYPOINT_DESCRIPTION_MAX, 99).

%% What to send: {ok, #data{}}, or {error, Reason} if the request is not
%% complete. Me is our radio's own #node_info{}.
-spec data(#mesh_req{}, #node_info{} | undefined) -> {ok, #data{}} | {error, atom()}.
data(#mesh_req{type = Type, to = ?MESH_BROADCAST}, _Me)
  when Type =:= <<"text">>; Type =:= <<"traceroute">>; Type =:= <<"request">> ->
    %% the answer comes from one node, so there must be one
    {error, no_destination};
data(#mesh_req{type = <<"text">>, text = undefined}, _Me) ->
    {error, no_text};
data(#mesh_req{type = <<"text">>, text = Text}, _Me) when byte_size(Text) > ?MESH_DATA_PAYLOAD_LEN ->
    {error, too_long};
data(#mesh_req{type = <<"text">>, text = Text}, _Me) ->
    {ok, #data{portnum = 'TEXT_MESSAGE_APP',
               payload = Text}};
data(#mesh_req{type = <<"traceroute">>}, _Me) ->
    %% empty: every node on the way adds itself
    {ok, #data{portnum = 'TRACEROUTE_APP',
               payload = meshtastic_pb:encode_msg(#route_discovery{}, route_discovery),
               want_response = true}};
data(#mesh_req{type = <<"request">>, what = What}, Me) ->
    ask(What, Me);
data(#mesh_req{type = <<"send">>, what = What, data = Data}, Me) ->
    send(What, Data, Me);
data(#mesh_req{}, _Me) ->
    {error, unknown_type}.

%% How long to wait for the answer, and what to say if none comes
%% (undefined: a timeout)
-spec wait(#mesh_req{}) -> {pos_integer(), #mesh_answer{} | undefined}.
wait(#mesh_req{type = <<"send">>, to = ?MESH_BROADCAST, timeout_ms = Ms}) ->
    {min(Ms, ?SENT_MS), #mesh_answer{ack = sent}};
wait(#mesh_req{timeout_ms = Ms}) ->
    {Ms, undefined}.

%% A packet with our request_id came in. MyNum is our radio's number.
%% The bridge fills in ref, type, what, to and bridge.
%%   {done, Answer}   the answer, or an error from the mesh or the radio
%%   {note, Answer}   not the final answer: use it if nothing better comes
%%   ignore           not an answer to this request
-spec answer(#mesh_req{}, non_neg_integer(), #mesh_packet{}) ->
          {done, #mesh_answer{}} | {note, #mesh_answer{}} | ignore.
answer(#mesh_req{type = Type, to = To} = Req, MyNum,
       #mesh_packet{from = From, payload_variant = {decoded, Data}} = Packet) ->
    case {Type, Data} of
        {_, #data{portnum = 'ROUTING_APP', payload = Payload}} ->
            routing(Req, MyNum, From, error_reason(Payload));
        {<<"traceroute">>, #data{portnum = 'TRACEROUTE_APP', payload = Payload}} when From =:= To ->
            traceroute(To, MyNum, Payload);
        {<<"request">>, #data{portnum = Port}}
          when From =:= To, Port =:= 'TELEMETRY_APP';
               From =:= To, Port =:= 'POSITION_APP';
               From =:= To, Port =:= 'NODEINFO_APP' ->
            reply(Packet);
        _ ->
            ignore
    end;
answer(_Req, _MyNum, _Packet) ->
    ignore.

%% Our radio's own #node_info{} comes once, when we connect. Its later
%% telemetry and node info are packets from itself: keep those, so that
%% we do not send yesterday's battery.
-spec own(#node_info{} | undefined, #mesh_packet{}) -> #node_info{} | undefined.
own(#node_info{num = Num} = Me,
    #mesh_packet{from = Num, payload_variant = {decoded, #data{portnum = Port, payload = Payload}}})
  when Port =:= 'TELEMETRY_APP'; Port =:= 'NODEINFO_APP' ->
    Msg = case Port of
              'TELEMETRY_APP' -> telemetry;
              'NODEINFO_APP' -> user
          end,
    try meshtastic_pb:decode_msg(iolist_to_binary(Payload), Msg) of
        #telemetry{variant = {device_metrics, Metrics}} -> Me#node_info{device_metrics = Metrics};
        #user{} = User -> Me#node_info{user = User};
        _ -> Me
    catch
        error:_ -> Me
    end;
own(Me, _Packet) ->
    Me.

%%====================================================================
%% Internal
%%====================================================================

%% A request is the same kind of packet as its answer, with want_response.
%% Telemetry: the kind says what we want. The other node also stores what
%% we send as ours, so device_metrics and the user are our radio's own
%% (as the Python library does), not empty.
ask(<<"telemetry">>, Me) ->
    Metrics = case Me of
                  #node_info{device_metrics = #device_metrics{} = M} -> M;
                  _ -> #device_metrics{}
              end,
    ask_telemetry({device_metrics, Metrics});
ask(<<"environment">>, _Me) ->
    ask_telemetry({environment_metrics, #environment_metrics{}});
ask(<<"power">>, _Me) ->
    ask_telemetry({power_metrics, #power_metrics{}});
ask(<<"local_stats">>, _Me) ->
    ask_telemetry({local_stats, #local_stats{}});
ask(<<"position">>, _Me) ->
    ask_data('POSITION_APP', #position{});
ask(<<"nodeinfo">>, #node_info{user = #user{} = User}) ->
    ask_data('NODEINFO_APP', User);
ask(<<"nodeinfo">>, _Me) ->
    %% the radio did not tell us its own name: do not send an empty one
    {error, no_own_user};
ask(_, _Me) ->
    {error, unknown_what}.

ask_telemetry(Variant) ->
    ask_data('TELEMETRY_APP', telemetry(Variant)).

ask_data(Port, Rec) ->
    {ok, Data} = send_data(Port, Rec),
    {ok, Data#data{want_response = true}}.

%% Our own data for the others. Data is the JSON the asker gave; without
%% it, telemetry and nodeinfo are our radio's own.
send(<<"nodeinfo">>, _Data, #node_info{user = #user{} = User}) ->
    send_data('NODEINFO_APP', User);
send(<<"nodeinfo">>, _Data, _Me) ->
    {error, no_own_user};
send(<<"telemetry">>, #{<<"telemetry">> := #{<<"device_metrics">> := Json}}, _Me) ->
    send_telemetry(device_metrics, #device_metrics{}, Json);
send(<<"telemetry">>, #{<<"telemetry">> := _}, _Me) ->
    {error, bad_data};
send(<<"telemetry">>, _Data, #node_info{device_metrics = #device_metrics{} = Metrics}) ->
    send_data('TELEMETRY_APP', telemetry({device_metrics, Metrics}));
send(<<"environment">>, #{<<"telemetry">> := #{<<"environment_metrics">> := Json}}, _Me) ->
    send_telemetry(environment_metrics, #environment_metrics{}, Json);
send(<<"environment">>, #{<<"telemetry">> := _}, _Me) ->
    {error, bad_data};
send(<<"position">>, #{<<"position">> := Json}, _Me) ->
    place(Json, #position{time = erlang:system_time(second)},
          fun(Pos, Lat, Lon) ->
                  send_data('POSITION_APP', Pos#position{latitude_i = Lat, longitude_i = Lon})
          end);
send(<<"waypoint">>, #{<<"waypoint">> := Json}, #node_info{num = MyNum}) ->
    %% locked_to: only our radio may change it
    place(Json, #waypoint{id = rand:uniform(16#FFFFFFFE),
                          expire = erlang:system_time(second) + ?WAYPOINT_S,
                          locked_to = MyNum},
          fun(#waypoint{name = Name, description = Description}, _Lat, _Lon)
                when byte_size(Name) > ?WAYPOINT_NAME_MAX;
                     byte_size(Description) > ?WAYPOINT_DESCRIPTION_MAX ->
                  {error, too_long};
             (Waypoint, Lat, Lon) ->
                  send_data('WAYPOINT_APP', Waypoint#waypoint{latitude_i = Lat, longitude_i = Lon})
          end);
send(What, _Data, _Me) ->
    case lists:member(What, [<<"telemetry">>, <<"environment">>, <<"position">>, <<"waypoint">>]) of
        true -> {error, no_data};
        false -> {error, unknown_what}
    end.

send_data(Port, Rec) ->
    {ok, #data{portnum = Port,
               payload = meshtastic_pb:encode_msg(Rec)}}.

send_telemetry(Kind, Empty, Json) when is_map(Json), map_size(Json) > 0 ->
    case lora_mesh_json:to_record(Empty, Json) of
        {ok, Metrics} -> send_data('TELEMETRY_APP', telemetry({Kind, Metrics}));
        {error, Reason} -> {error, Reason}
    end;
send_telemetry(_Kind, _Empty, _Json) ->
    {error, bad_data}.

telemetry(Variant) ->
    #telemetry{time = erlang:system_time(second),
               variant = Variant}.

%% A position or waypoint: degrees in the JSON, 1e-7 degrees on air. Rec
%% has the defaults; Fun gets it with the JSON's other fields filled in.
place(#{<<"latitude">> := Lat, <<"longitude">> := Lon} = Json, Rec, Fun)
  when is_number(Lat), Lat >= -90, Lat =< 90,
       is_number(Lon), Lon >= -180, Lon =< 180 ->
    case lora_mesh_json:to_record(Rec, maps:without([<<"latitude">>, <<"longitude">>], Json)) of
        {ok, Rec2} -> Fun(Rec2, round(Lat * 10000000), round(Lon * 10000000));
        {error, Reason} -> {error, Reason}
    end;
place(_Json, _Rec, _Fun) ->
    {error, bad_data}.

%% The other node's data as in mesh/packet (telemetry, position or user),
%% and how well our radio heard it
reply(#mesh_packet{from = From, rx_snr = Snr, rx_rssi = Rssi,
                   hop_start = HopStart, hop_limit = HopLimit,
                   payload_variant = {decoded, #data{portnum = Port, payload = Payload}}}) ->
    case lora_mesh_json:app(Port, iolist_to_binary(Payload)) of
        #{decode_error := _} ->
            {done, #mesh_answer{error = bad_reply}};
        Map ->
            {done, #mesh_answer{from = lora_mesh_node:node_id(From),
                                rx_snr = Snr,
                                rx_rssi = Rssi,
                                hops = hops_taken(HopStart, HopLimit),
                                data = Map}}
    end.

%% hop_start is the limit the packet began with; each repeat takes one
%% away. Old firmware does not send hop_start: then it is not known.
hops_taken(Start, Limit) when Start >= Limit -> Start - Limit;
hops_taken(_Start, _Limit) -> undefined.

routing(#mesh_req{type = Type, to = To}, _MyNum, To, 'NONE')
  when Type =:= <<"text">>; Type =:= <<"send">> ->
    {done, #mesh_answer{ack = received,
                        from = lora_mesh_node:node_id(To)}};
routing(#mesh_req{type = Type}, MyNum, MyNum, 'NONE')
  when Type =:= <<"text">>; Type =:= <<"send">> ->
    {note, #mesh_answer{ack = relayed}};
routing(#mesh_req{to = To}, _MyNum, To, 'NONE') ->
    {note, #mesh_answer{error = no_reply}};
routing(_Req, _MyNum, _From, 'NONE') ->
    ignore;
routing(_Req, _MyNum, _From, undefined) ->
    ignore;
routing(_Req, _MyNum, _From, Reason) ->
    {done, #mesh_answer{error = Reason}}.

error_reason(Payload) ->
    try meshtastic_pb:decode_msg(iolist_to_binary(Payload), routing) of
        #routing{variant = {error_reason, Reason}} -> Reason;
        #routing{} -> undefined
    catch
        error:_ -> undefined
    end.

%% A route_discovery has the nodes in between, and one SNR more than
%% nodes: the last one is the end of the way (To, or our own radio).
traceroute(To, MyNum, Payload) ->
    try meshtastic_pb:decode_msg(iolist_to_binary(Payload), route_discovery) of
        #route_discovery{route = Route,
                         snr_towards = SnrTowards,
                         route_back = RouteBack,
                         snr_back = SnrBack} ->
            Back = case length(SnrBack) =:= length(RouteBack) + 1 of
                       true -> hops(RouteBack ++ [MyNum], SnrBack);
                       false -> []        % old firmware: the way back is not recorded
                   end,
            {done, #mesh_answer{from = lora_mesh_node:node_id(To),
                                my_id = lora_mesh_node:node_id(MyNum),
                                towards = hops(Route ++ [To], SnrTowards),
                                back = Back}}
    catch
        error:_ -> ignore
    end.

hops(Nodes, Snrs) when length(Nodes) =:= length(Snrs) ->
    [#mesh_hop{id = hop_id(Node), snr = snr(Snr)} || {Node, Snr} <- lists:zip(Nodes, Snrs)];
hops(Nodes, _Snrs) ->
    [#mesh_hop{id = hop_id(Node)} || Node <- Nodes].

%% a node that could not read the packet (no key for the channel) passes
%% it on without adding itself: the next node writes "somebody" for it
hop_id(?MESH_BROADCAST) -> undefined;
hop_id(Num) -> lora_mesh_node:node_id(Num).

%% on air: dB * 4, -128 = not known
snr(-128) -> undefined;
snr(Snr) -> Snr / 4.
