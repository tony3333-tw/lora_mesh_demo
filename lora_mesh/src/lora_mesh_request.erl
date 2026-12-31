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
-export([answer/3]).

-include("lora_mesh.hrl").
-include("meshtastic/mesh.hrl").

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
data(#mesh_req{}, _Me) ->
    {error, unknown_type}.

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
    ask_data('TELEMETRY_APP', #telemetry{time = erlang:system_time(second),
                                         variant = Variant}).

ask_data(Port, Rec) ->
    {ok, #data{portnum = Port,
               payload = meshtastic_pb:encode_msg(Rec),
               want_response = true}}.

%% The other node's data as in mesh/packet (telemetry, position or user),
%% and how well our radio heard it
reply(#mesh_packet{from = From, rx_snr = Snr, rx_rssi = Rssi,
                   payload_variant = {decoded, #data{portnum = Port, payload = Payload}}}) ->
    case lora_mesh_json:app(Port, iolist_to_binary(Payload)) of
        #{decode_error := _} ->
            {done, #mesh_answer{error = bad_reply}};
        Map ->
            {done, #mesh_answer{from = lora_mesh_node:node_id(From),
                                rx_snr = Snr,
                                rx_rssi = Rssi,
                                data = Map}}
    end.

routing(#mesh_req{type = <<"text">>, to = To}, _MyNum, To, 'NONE') ->
    {done, #mesh_answer{ack = received,
                        from = lora_mesh_node:node_id(To)}};
routing(#mesh_req{type = <<"text">>}, MyNum, MyNum, 'NONE') ->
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
