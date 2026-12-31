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
%%
%% Two kinds of ACK reach a Meshtastic sender:
%%   from the destination    it has the message: "ack": "received"
%%   from our own radio      it heard another node repeat the message, so
%%                           the message is on its way, but nobody says
%%                           that it arrived: "ack": "relayed"
%% So "relayed" is only noted; the request keeps waiting for "received"
%% until its time is up.
%%
%% A traceroute gets such ACKs too; they are not its answer. Errors count
%% for every type: 'MAX_RETRANSMIT', or 'RATE_LIMIT_EXCEEDED' when the
%% radio was asked again too soon (firmware: one traceroute per 30 s).
%%
-module(lora_mesh_request).

-export([data/1]).
-export([answer/3]).

-include("lora_mesh.hrl").
-include("meshtastic/mesh.hrl").

%% What to send: {ok, #data{}}, or {error, Reason} if the request is not
%% complete.
-spec data(#mesh_req{}) -> {ok, #data{}} | {error, atom()}.
data(#mesh_req{type = Type, to = ?MESH_BROADCAST})
  when Type =:= <<"text">>; Type =:= <<"traceroute">> ->
    %% the answer comes from one node, so there must be one
    {error, no_destination};
data(#mesh_req{type = <<"text">>, args = #{<<"text">> := Text}})
  when is_binary(Text), byte_size(Text) > ?MESH_DATA_PAYLOAD_LEN ->
    {error, too_long};
data(#mesh_req{type = <<"text">>, args = #{<<"text">> := Text}}) when is_binary(Text) ->
    {ok, #data{portnum = 'TEXT_MESSAGE_APP',
               payload = Text}};
data(#mesh_req{type = <<"text">>}) ->
    {error, no_text};
data(#mesh_req{type = <<"traceroute">>}) ->
    %% empty: every node on the way adds itself
    {ok, #data{portnum = 'TRACEROUTE_APP',
               payload = meshtastic_pb:encode_msg(#route_discovery{}, route_discovery),
               want_response = true}};
data(#mesh_req{}) ->
    {error, unknown_type}.

%% A packet with our request_id came in. MyNum is our radio's number.
%%   {done, Map}   the answer (Map goes into the JSON)
%%   {note, Map}   not the final answer: use Map if nothing better comes
%%   {error, R}    the mesh or the radio says no, e.g. 'MAX_RETRANSMIT'
%%   ignore        not an answer to this request
-spec answer(#mesh_req{}, non_neg_integer(), #mesh_packet{}) ->
          {done, map()} | {note, map()} | {error, atom() | integer()} | ignore.
answer(#mesh_req{type = Type, to = To} = Req, MyNum,
       #mesh_packet{from = From, payload_variant = {decoded, Data}}) ->
    case {Type, Data} of
        {_, #data{portnum = 'ROUTING_APP', payload = Payload}} ->
            routing(Req, MyNum, From, error_reason(Payload));
        {<<"traceroute">>, #data{portnum = 'TRACEROUTE_APP', payload = Payload}} when From =:= To ->
            traceroute(To, MyNum, Payload);
        _ ->
            ignore
    end;
answer(_Req, _MyNum, _Packet) ->
    ignore.

%%====================================================================
%% Internal
%%====================================================================

routing(#mesh_req{type = <<"text">>, to = To}, _MyNum, To, 'NONE') ->
    {done, #{ack => received,
             from => lora_mesh_node:node_id(To)}};
routing(#mesh_req{type = <<"text">>}, MyNum, MyNum, 'NONE') ->
    {note, #{ack => relayed}};
routing(_Req, _MyNum, _From, 'NONE') ->
    ignore;
routing(_Req, _MyNum, _From, undefined) ->
    ignore;
routing(_Req, _MyNum, _From, Reason) ->
    {error, Reason}.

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
            {done, #{from => lora_mesh_node:node_id(To),
                     my_id => lora_mesh_node:node_id(MyNum),
                     towards => hops(Route ++ [To], SnrTowards),
                     back => Back}}
    catch
        error:_ -> ignore
    end.

%% [#{id => <<"!0a0b0c0d">>, snr => 9.5}]: this node heard it, this well
hops(Nodes, Snrs) when length(Nodes) =:= length(Snrs) ->
    [#{id => hop_id(Node), snr => snr(Snr)} || {Node, Snr} <- lists:zip(Nodes, Snrs)];
hops(Nodes, _Snrs) ->
    [#{id => hop_id(Node), snr => undefined} || Node <- Nodes].

%% a node that could not read the packet (no key for the channel) passes
%% it on without adding itself: the next node writes "somebody" for it
hop_id(?MESH_BROADCAST) -> undefined;
hop_id(Num) -> lora_mesh_node:node_id(Num).

%% on air: dB * 4, -128 = not known
snr(-128) -> undefined;
snr(Snr) -> Snr / 4.
