%%
%% MQTT connector (emqtt).
%%
%% Plays the role of lorawan-server's lorawan_connector_mqtt:
%%   {uplink, #mesh_rx{}}            -> publish JSON to <prefix>/rx/<from>
%%   {node, #mesh_node{}}            -> publish JSON, retained, to <prefix>/node/<id>
%%   {packet, #mesh_packet{}, Bs}    -> publish JSON to <prefix>/packet/<from>     (0.4)
%%   {bridge, Id, {info, Map}}       -> retained, to <prefix>/bridge/<id>/info     (0.4)
%%   {bridge, Id, {status, Map}}     -> retained, to <prefix>/bridge/<id>/status   (0.4)
%%   {answer, #mesh_answer{}}        -> to <prefix>/resp/<ref>                     (0.4.3)
%%   JSON published to <prefix>/tx   -> #mesh_tx{} -> lora_mesh_node:send/1,2
%%   JSON published to <prefix>/req  -> #mesh_req{} -> lora_mesh_node:request/1    (0.4.3)
%%
%% A tx JSON with "bridge": "<id>" is sent through that bridge only.
%%
%% <prefix>/status (retained) says whether lora_mesh itself is up:
%% {"online": true}, or {"online": false} from the broker (MQTT last will)
%% when lora_mesh goes away without saying goodbye.
%%
%% Much simpler than lorawan_connector_mqtt: one broker, fixed topics,
%% no per-node topic templates or connection hierarchy.
%%
%%   {"text": "hello"}                        broadcast, channel 0
%%   {"text": "hi", "to": "!a1b2c3d4"}        direct message
%%   {"text": "hi", "channel": 1}             other channel
%%
%% A request is like a tx, with a name (ref) and an answer:
%%
%%   mesh/req      {"ref": "a1", "type": "text", "to": "!a1b2c3d4", "text": "hi"}
%%   mesh/resp/a1  {"ref": "a1", "ok": true, "type": "text", "ack": "received", ...}
%%
-module(lora_mesh_connector_mqtt).
-behaviour(gen_server).

-export([start_link/1]).
-export([parse_tx/1]).
-export([parse_req/1]).
-export([encode_answer/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-include("lora_mesh.hrl").

-define(RETRY_MS, 5000).

%% how long a request may wait for its answer
-define(REQ_TIMEOUT_S, 30).
-define(REQ_TIMEOUT_MAX_S, 300).
-define(REF_MAX, 64).

-record(state, {
    opts               :: map(),
    prefix             :: binary(),
    conn = undefined   :: pid() | undefined,
    %% each bridge's last info and status, published again after a
    %% reconnect to the broker
    bridges = #{}      :: #{atom() => #{info | status => map()}}}).

%%====================================================================
%% API
%%====================================================================

%% Opts: #{host => "localhost", port => 1883, prefix => <<"mesh">>,
%%         username => ..., password => ...}
start_link(Opts) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, Opts, []).

%%====================================================================
%% gen_server callbacks
%%====================================================================

init(Opts) ->
    process_flag(trap_exit, true),
    self() ! connect,
    {ok, #state{
            opts = Opts,
            prefix = maps:get(prefix, Opts, <<"mesh">>)}}.

handle_call(_Request, _From, State) ->
    {reply, {error, unknownmsg}, State}.

handle_cast(_Request, State) ->
    {noreply, State}.

handle_info(connect, State) ->
    {noreply, do_connect(State)};

handle_info({'EXIT', Conn, Reason}, #state{conn = Conn} = State) ->
    logger:warning("lora_mesh_connector_mqtt: connection exited ~p", [Reason]),
    erlang:send_after(?RETRY_MS, self(), connect),
    {noreply, State#state{conn = undefined}};

handle_info({disconnected, _Code, _Props}, State) ->
    %% emqtt exits right after this; the 'EXIT' clause reconnects.
    {noreply, State};

% mesh -> MQTT
handle_info({uplink, #mesh_rx{}}, #state{conn = undefined} = State) ->
    logger:warning("lora_mesh_connector_mqtt: uplink dropped, broker not connected"),
    {noreply, State};
handle_info({uplink, #mesh_rx{from = From} = Rx},
            #state{conn = Conn, prefix = Prefix} = State) ->
    Topic = <<Prefix/binary, "/rx/", From/binary>>,
    ok = emqtt:publish(Conn, Topic, encode_rx(Rx), 0),
    {noreply, State};

% registry -> MQTT, retained so a new subscriber sees every node at once
handle_info({node, #mesh_node{}}, #state{conn = undefined} = State) ->
    {noreply, State};
handle_info({node, #mesh_node{id = Id} = Node},
            #state{conn = Conn, prefix = Prefix} = State) ->
    Topic = <<Prefix/binary, "/node/", Id/binary>>,
    ok = emqtt:publish(Conn, Topic, encode_node(Node), [{qos, 0}, {retain, true}]),
    {noreply, State};

% every packet (best copy), whatever its port: mesh/packet/<from>
handle_info({packet, _Packet, _Bridges}, #state{conn = undefined} = State) ->
    {noreply, State};
handle_info({packet, Packet, Bridges}, #state{conn = Conn, prefix = Prefix} = State) ->
    case encode_packet(Packet, Bridges) of
        {ok, From, Json} ->
            ok = emqtt:publish(Conn, <<Prefix/binary, "/packet/", From/binary>>, Json, 0);
        {error, Reason} ->
            logger:warning("lora_mesh_connector_mqtt: packet not published ~p", [Reason])
    end,
    {noreply, State};

% a bridge's info or status, retained: mesh/bridge/<id>/info, .../status
handle_info({bridge, Bridge, {Kind, Map}}, #state{bridges = Bridges} = State) ->
    Known = maps:get(Bridge, Bridges, #{}),
    State2 = State#state{bridges = Bridges#{Bridge => Known#{Kind => Map}}},
    publish_bridge(Bridge, Kind, Map, State2),
    {noreply, State2};

% the answer to a request: mesh/resp/<ref>
handle_info({answer, #mesh_answer{ref = Ref}}, #state{conn = undefined} = State) ->
    logger:warning("lora_mesh_connector_mqtt: answer to ~ts dropped, broker not connected", [Ref]),
    {noreply, State};
handle_info({answer, Answer}, State) ->
    publish_answer(Answer, State),
    {noreply, State};

% MQTT -> mesh
handle_info({publish, #{topic := Topic, payload := Payload}}, #state{prefix = Prefix} = State) ->
    Size = byte_size(Prefix),
    case Topic of
        <<Prefix:Size/binary, "/tx">> -> handle_tx(Payload);
        <<Prefix:Size/binary, "/req">> -> handle_req(Payload, State);
        _ -> ok
    end,
    {noreply, State};

handle_info(Unknown, State) ->
    logger:debug("lora_mesh_connector_mqtt: unknown message ~p", [Unknown]),
    {noreply, State}.

terminate(_Reason, #state{conn = undefined}) ->
    ok;
terminate(_Reason, #state{conn = Conn, prefix = Prefix}) ->
    %% a clean goodbye: the broker does not send the last will
    _ = emqtt:publish(Conn, <<Prefix/binary, "/status">>, json(#{online => false}),
                      [{qos, 1}, {retain, true}]),
    _ = emqtt:disconnect(Conn),
    ok.

%%====================================================================
%% Internal
%%====================================================================

handle_tx(Payload) ->
    case parse_tx(Payload) of
        {ok, {Bridge, Tx}} ->
            Result = case Bridge of
                         any -> lora_mesh_node:send(Tx);
                         {protocol, P} -> lora_mesh_node:send_protocol(P, Tx);
                         _ -> lora_mesh_node:send(Bridge, Tx)
                     end,
            case Result of
                ok -> ok;
                {error, Reason} ->
                    logger:warning("lora_mesh_connector_mqtt: send failed ~p", [Reason])
            end;
        {error, Reason} ->
            logger:warning("lora_mesh_connector_mqtt: bad tx ~p", [Reason])
    end.

%% Hand the request to a bridge and go on: the answer comes as
%% {answer, #mesh_answer{}}
handle_req(Payload, State) ->
    case parse_req(Payload) of
        {ok, #mesh_req{ref = Ref, type = Type} = Req} ->
            case lora_mesh_node:request(Req) of
                ok ->
                    ok;
                {error, Reason} ->
                    publish_answer(#mesh_answer{ref = Ref, type = Type, error = Reason}, State)
            end;
        {error, Ref, Reason} ->
            publish_answer(#mesh_answer{ref = Ref, error = Reason}, State);
        {error, Reason} ->
            %% no usable ref, so there is no topic to answer on
            logger:warning("lora_mesh_connector_mqtt: bad req ~p", [Reason])
    end.

do_connect(#state{opts = Opts, prefix = Prefix} = State) ->
    CArgs = [{host, maps:get(host, Opts, "localhost")},
             {port, maps:get(port, Opts, 1883)},
             {clientid, maps:get(clientid, Opts, <<"lora_mesh">>)},
             {clean_start, true},
             {will_topic, <<Prefix/binary, "/status">>},
             {will_payload, json(#{online => false})},
             {will_retain, true},
             {will_qos, 1}
             | credentials(Opts)],
    {ok, Conn} = emqtt:start_link(CArgs),
    case emqtt:connect(Conn) of
        {ok, _Props} ->
            TxTopic = <<Prefix/binary, "/tx">>,
            ReqTopic = <<Prefix/binary, "/req">>,
            {ok, _, _} = emqtt:subscribe(Conn, TxTopic, 1),
            {ok, _, _} = emqtt:subscribe(Conn, ReqTopic, 1),
            logger:notice("lora_mesh_connector_mqtt: connected, listening on ~s and ~s",
                          [TxTopic, ReqTopic]),
            State2 = State#state{conn = Conn},
            {ok, _} = emqtt:publish(Conn, <<Prefix/binary, "/status">>, json(#{online => true}),
                                    [{qos, 1}, {retain, true}]),
            maps:foreach(fun(Bridge, Known) ->
                                 maps:foreach(fun(Kind, Map) ->
                                                      publish_bridge(Bridge, Kind, Map, State2)
                                              end,
                                              Known)
                         end,
                         State#state.bridges),
            State2;
        {error, Reason} ->
            logger:warning("lora_mesh_connector_mqtt: connect failed ~p", [Reason]),
            %% Its 'EXIT' (if any) is ignored: conn stays undefined.
            catch emqtt:stop(Conn),
            erlang:send_after(?RETRY_MS, self(), connect),
            State
    end.

credentials(#{username := User, password := Pass}) ->
    [{username, User},
     {password, Pass}];
credentials(_) ->
    [].

publish_bridge(_Bridge, _Kind, _Map, #state{conn = undefined}) ->
    ok;
publish_bridge(Bridge, Kind, Map, #state{conn = Conn, prefix = Prefix}) ->
    Topic = iolist_to_binary([Prefix, "/bridge/", atom_to_binary(Bridge), "/", atom_to_binary(Kind)]),
    %% QoS 1 like <prefix>/status, so the broker keeps them in order:
    %% "online" first, then each bridge
    {ok, _} = emqtt:publish(Conn, Topic, json(Map#{bridge => Bridge}), [{qos, 1}, {retain, true}]),
    ok.

publish_answer(#mesh_answer{ref = Ref} = Answer, #state{conn = Conn, prefix = Prefix}) ->
    {ok, _} = emqtt:publish(Conn, <<Prefix/binary, "/resp/", Ref/binary>>, encode_answer(Answer), 1),
    ok.

%% #mesh_packet{} -> {ok, FromId, JSON}: every field that is set, the
%% payload decoded by port (lora_mesh_json), and the bridges that heard it
encode_packet(Packet, Bridges) ->
    try lora_mesh_json:packet(Packet) of
        #{from_id := From} = Map -> {ok, From, json(Map#{bridges => Bridges})}
    catch
        Class:Reason -> {error, {Class, Reason}}
    end.

%% #mesh_answer{} -> JSON: only the fields that are set, "ok", and the
%% node's data (telemetry, position or user) beside them. A hop shows
%% both its fields always, null when not known.
encode_answer(#mesh_answer{error = Error, towards = Towards, back = Back, data = Data} = Answer) ->
    Map = ?to_map(mesh_answer, Answer#mesh_answer{towards = hops(Towards),
                                                  back = hops(Back),
                                                  data = undefined}),
    Set = maps:filter(fun(_K, V) -> V =/= undefined end, Map),
    Own = case Data of
              undefined -> #{};
              _ -> Data
          end,
    json(maps:merge(Own, Set#{ok => Error =:= undefined})).

hops(undefined) -> undefined;
hops(Hops) -> [?to_map(mesh_hop, Hop) || Hop <- Hops].

%% #mesh_rx{} -> JSON, nested #mesh_rxq{} as an object
encode_rx(#mesh_rx{rxq = RxQ} = Rx) ->
    Map = ?to_map(mesh_rx, Rx),
    json(Map#{rxq := rxq_map(RxQ)}).

%% #mesh_node{} -> JSON, nested records as objects, bridges as keys
encode_node(#mesh_node{position = Pos, heard_by = HeardBy, routes = Routes} = Node) ->
    Map = ?to_map(mesh_node, Node),
    json(Map#{position := case Pos of
                              undefined -> undefined;
                              _ -> ?to_map(mesh_position, Pos)
                          end,
              heard_by := maps:map(
                            fun(_Bridge, #mesh_heard{rxq = RxQ, at = At}) ->
                                    #{rxq => rxq_map(RxQ),
                                      at => At}
                            end,
                            HeardBy),
              routes := maps:map(fun(_Bridge, Route) -> lora_mesh_path:fill(meshcore, Route) end,
                                 Routes)}).

%% path and relay with the repeater and router names known by now
rxq_map(#mesh_rxq{path = Path, relay = Relay} = RxQ) ->
    ?to_map(mesh_rxq, RxQ#mesh_rxq{path = lora_mesh_path:fill(meshcore, Path),
                                   relay = lora_mesh_path:fill(meshtastic, Relay)}).

json(Term) ->
    iolist_to_binary(json:encode(nulls(Term))).

%% 'undefined' -> null, so JSON readers see a missing value
nulls(undefined) -> null;
nulls(Map) when is_map(Map) -> maps:map(fun(_K, V) -> nulls(V) end, Map);
nulls(List) when is_list(List) -> [nulls(V) || V <- List];
nulls(Other) -> Other.

%% JSON -> {Bridge, #mesh_tx{}}; Bridge = any unless "bridge" is given
-spec parse_tx(binary()) ->
          {ok, {any | atom() | {protocol, atom()}, #mesh_tx{}}} | {error, term()}.
parse_tx(Payload) ->
    %% everything inside try: bad JSON, an unknown bridge name
    %% (binary_to_existing_atom) or a bad "to" all become {error, _}
    try
        tx(json:decode(Payload))
    catch
        error:Reason ->
            {error, Reason}
    end.

tx(#{<<"text">> := Text} = Cmd) ->
    Bridge = case Cmd of
                 #{<<"bridge">> := B} -> binary_to_existing_atom(B);
                 #{<<"protocol">> := <<"meshtastic">>} -> {protocol, meshtastic};
                 #{<<"protocol">> := <<"meshcore">>} -> {protocol, meshcore};
                 #{} -> any
             end,
    {ok, {Bridge,
          #mesh_tx{
             to = parse_to(maps:get(<<"to">>, Cmd, <<"broadcast">>)),
             channel = maps:get(<<"channel">>, Cmd, 0),
             text = Text}}};
tx(_) ->
    {error, no_text}.

%% "broadcast" | "!a1b2c3d4" (Meshtastic) | "@0a0b0c0d0e0f" (MeshCore) | 2712847316
parse_to(<<"broadcast">>) ->
    ?MESH_BROADCAST;
parse_to(<<"!", Hex:8/binary>>) ->
    binary_to_integer(Hex, 16);
parse_to(<<"@", Hex:12/binary>>) ->
    lora_mesh_meshcore:num_from_hex(Hex);
parse_to(Num) when is_integer(Num) ->
    Num.

%% JSON -> #mesh_req{}. Everything but ref is checked after ref, so a
%% mistake can be told to the asker: {error, Ref, Reason}. Without a
%% usable ref: {error, Reason}.
-spec parse_req(binary()) ->
          {ok, #mesh_req{}} | {error, binary(), atom()} | {error, term()}.
parse_req(Payload) ->
    try json:decode(Payload) of
        #{<<"ref">> := Ref} = Cmd ->
            case is_ref(Ref) of
                true -> req(Ref, Cmd);
                false -> {error, bad_ref}
            end;
        _ ->
            {error, no_ref}
    catch
        error:Reason ->
            {error, Reason}
    end.

req(Ref, Cmd) ->
    try
        {ok, #mesh_req{
                ref = Ref,
                type = req_type(Cmd),
                bridge = req_bridge(Cmd),
                to = req_to(Cmd),
                channel = req_channel(Cmd),
                hop_limit = req_hop_limit(Cmd),
                timeout_ms = req_timeout(Cmd) * 1000,
                text = req_binary(<<"text">>, Cmd),
                what = req_binary(<<"what">>, Cmd),
                data = maps:with([<<"position">>, <<"telemetry">>, <<"waypoint">>], Cmd)}}
    catch
        throw:Reason ->
            {error, Ref, Reason}
    end.

%% ref becomes the last part of a topic: letters, digits, - _ . only
is_ref(Ref) when is_binary(Ref), byte_size(Ref) =< ?REF_MAX ->
    re:run(Ref, <<"^[A-Za-z0-9._-]+$">>, [{capture, none}, dollar_endonly]) =:= match;
is_ref(_) ->
    false.

req_type(#{<<"type">> := Type}) when is_binary(Type) -> Type;
req_type(_) -> throw(no_type).

%% text and what: missing is a mistake only for the types that need them,
%% which lora_mesh_request knows
req_binary(Key, Cmd) ->
    case Cmd of
        #{Key := Value} when is_binary(Value) -> Value;
        _ -> undefined
    end.

req_bridge(#{<<"bridge">> := Bridge}) ->
    try binary_to_existing_atom(Bridge)
    catch error:_ -> throw(no_bridge)
    end;
req_bridge(_) ->
    any.

req_to(Cmd) ->
    try parse_to(maps:get(<<"to">>, Cmd, <<"broadcast">>)) of
        To when To >= 0, To =< ?MESH_BROADCAST ->
            To;
        To ->
            case lora_mesh_meshcore:is_node_num(To) of
                true -> To;
                false -> throw(bad_to)
            end
    catch
        error:_ -> throw(bad_to)
    end.

req_channel(Cmd) ->
    case maps:get(<<"channel">>, Cmd, 0) of
        Channel when is_integer(Channel), Channel >= 0, Channel =< 7 -> Channel;
        _ -> throw(bad_channel)
    end.

req_hop_limit(Cmd) ->
    case maps:get(<<"hop_limit">>, Cmd, ?MESH_HOP_LIMIT) of
        Hops when is_integer(Hops), Hops >= 1, Hops =< 7 -> Hops;
        _ -> throw(bad_hop_limit)
    end.

req_timeout(Cmd) ->
    case maps:get(<<"timeout">>, Cmd, ?REQ_TIMEOUT_S) of
        S when is_integer(S), S >= 1, S =< ?REQ_TIMEOUT_MAX_S -> S;
        _ -> throw(bad_timeout)
    end.
