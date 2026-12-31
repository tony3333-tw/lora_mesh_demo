%%
%% Requests to the Meshtastic mesh (0.4.3): what to send for one, and
%% how to read the answer. lora_mesh_node (the bridge) sends the packet,
%% remembers its id, and asks answer/3 about every packet that says "this
%% is for packet <id>" (request_id).
%%
%% Only functions, no process: a new type of request needs a new clause
%% here, not in the bridge, the router or the MQTT connector.
%%
%%   type     sends                      is answered by
%%   text     TEXT_MESSAGE_APP, direct   the ACK (ROUTING_APP)
%%
%% Two kinds of ACK reach a Meshtastic sender:
%%   from the destination    it has the message: "ack": "received"
%%   from our own radio      it heard another node repeat the message, so
%%                           the message is on its way, but nobody says
%%                           that it arrived: "ack": "relayed"
%% So "relayed" is only noted; the request keeps waiting for "received"
%% until its time is up.
%%
-module(lora_mesh_request).

-export([data/1]).
-export([answer/3]).

-include("lora_mesh.hrl").
-include("meshtastic/mesh.hrl").

%% What to send: {ok, #data{}}, or {error, Reason} if the request is not
%% complete.
-spec data(#mesh_req{}) -> {ok, #data{}} | {error, atom()}.
data(#mesh_req{type = <<"text">>, to = ?MESH_BROADCAST}) ->
    %% an ACK comes from one node, so there must be one
    {error, no_destination};
data(#mesh_req{type = <<"text">>, args = #{<<"text">> := Text}})
  when is_binary(Text), byte_size(Text) > ?MESH_DATA_PAYLOAD_LEN ->
    {error, too_long};
data(#mesh_req{type = <<"text">>, args = #{<<"text">> := Text}}) when is_binary(Text) ->
    {ok, #data{portnum = 'TEXT_MESSAGE_APP',
               payload = Text}};
data(#mesh_req{type = <<"text">>}) ->
    {error, no_text};
data(#mesh_req{}) ->
    {error, unknown_type}.

%% A packet with our request_id came in. MyNum is our radio's number.
%%   {done, Map}   the answer (Map goes into the JSON)
%%   {note, Map}   not the final answer: use Map if nothing better comes
%%   {error, R}    the mesh or the radio says no, e.g. 'MAX_RETRANSMIT'
%%   ignore        not an answer to this request
-spec answer(#mesh_req{}, non_neg_integer(), #mesh_packet{}) ->
          {done, map()} | {note, map()} | {error, atom() | integer()} | ignore.
answer(Req, MyNum, #mesh_packet{from = From, payload_variant = {decoded, Data}}) ->
    case Data of
        #data{portnum = 'ROUTING_APP', payload = Payload} ->
            routing(Req, MyNum, From, error_reason(Payload));
        _ ->
            ignore
    end;
answer(_Req, _MyNum, _Packet) ->
    ignore.

%%====================================================================
%% Internal
%%====================================================================

routing(#mesh_req{to = To}, _MyNum, To, 'NONE') ->
    {done, #{ack => received,
             from => lora_mesh_node:node_id(To)}};
routing(_Req, MyNum, MyNum, 'NONE') ->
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
