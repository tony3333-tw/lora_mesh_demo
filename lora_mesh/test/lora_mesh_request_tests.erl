%% Requests (0.4.3): mesh/req JSON -> #mesh_req{}, and a bridge that sends
%% a text to a fake node and waits for its ACK, over real TCP. No broker:
%% this process stands in for the MQTT connector.
-module(lora_mesh_request_tests).

-include_lib("eunit/include/eunit.hrl").
-include("lora_mesh.hrl").
-include("meshtastic/mesh.hrl").

-define(SCHOOL, 16#0c0c0c0c).
-define(MY_NUM, (erlang:phash2(home))).     % lora_mesh_fake_node's number

%%====================================================================
%% JSON
%%====================================================================

parse(Json) ->
    lora_mesh_connector_mqtt:parse_req(iolist_to_binary(Json)).

parse_test() ->
    _ = home,   % bridge ids are atoms that already exist (from config)
    ?assertMatch({ok, #mesh_req{ref = <<"a1">>,
                                type = <<"text">>,
                                bridge = any,
                                to = ?SCHOOL,
                                channel = 0,
                                timeout_ms = 30000,
                                text = <<"hi">>,
                                what = undefined}},
                 parse("{\"ref\":\"a1\",\"type\":\"text\",\"to\":\"!0c0c0c0c\",\"text\":\"hi\"}")),
    ?assertMatch({ok, #mesh_req{bridge = home, channel = 1, timeout_ms = 5000}},
                 parse("{\"ref\":\"a1\",\"type\":\"text\",\"bridge\":\"home\",\"channel\":1,\"timeout\":5}")).

%% with a good ref, the asker is told what is wrong
mistakes_test() ->
    Req = fun(More) -> parse(["{\"ref\":\"a1\",\"type\":\"text\",", More, "}"]) end,
    ?assertEqual({error, <<"a1">>, no_type}, parse("{\"ref\":\"a1\"}")),
    ?assertEqual({error, <<"a1">>, bad_to}, Req("\"to\":\"School\"")),
    ?assertEqual({error, <<"a1">>, bad_to}, Req("\"to\":-1")),
    ?assertEqual({error, <<"a1">>, bad_to}, Req("\"to\":8589934592")),
    ?assertEqual({error, <<"a1">>, bad_channel}, Req("\"channel\":8")),
    ?assertEqual({error, <<"a1">>, bad_timeout}, Req("\"timeout\":0")),
    ?assertEqual({error, <<"a1">>, bad_hop_limit}, Req("\"hop_limit\":8")),
    ?assertEqual({error, <<"a1">>, bad_timeout}, Req("\"timeout\":301")),
    ?assertEqual({error, <<"a1">>, no_bridge}, Req("\"bridge\":\"no_such_bridge_xyz\"")).

%% ref becomes part of a topic, so + # / and spaces are not allowed
ref_test() ->
    Ref = fun(R) -> parse(["{\"type\":\"text\",\"ref\":", R, "}"]) end,
    [?assertEqual({error, bad_ref}, Ref(R))
     || R <- ["\"\"", "\"a/b\"", "\"#\"", "\"+\"", "\"a b\"", "\"a\\n\"", "7",
              ["\"", lists:duplicate(65, $a), "\""]]],
    ?assertEqual({error, no_ref}, parse("{\"type\":\"text\"}")),
    ?assertMatch({error, _}, parse("not json")).

send_parse_test() ->
    ?assertMatch({ok, #mesh_req{type = <<"send">>,
                                what = <<"position">>,
                                to = ?MESH_BROADCAST,
                                data = #{<<"position">> := #{<<"latitude">> := 24.147}}}},
                 parse("{\"ref\":\"a1\",\"type\":\"send\",\"what\":\"position\","
                       "\"position\":{\"latitude\":24.147,\"longitude\":120.673}}")).

%% the JSON of a send -> what goes on air
send_data_test() ->
    Me = #node_info{num = 7,
                    user = #user{long_name = <<"Home gw">>},
                    device_metrics = #device_metrics{battery_level = 101}},
    Send = fun(What, Data) ->
                   Req = #mesh_req{ref = <<"a1">>, type = <<"send">>, what = What, data = Data},
                   case lora_mesh_request:data(Req, Me) of
                       {ok, #data{portnum = Port, payload = Payload, want_response = Want}} ->
                           ?assertNotEqual(true, Want),
                           {Port, lora_mesh_json:app(Port, iolist_to_binary(Payload))};
                       {error, Reason} ->
                           Reason
                   end
           end,
    Place = #{<<"latitude">> => 24.147, <<"longitude">> => 120.673},
    Pos = fun(More) -> #{<<"position">> => maps:merge(Place, More)} end,
    Way = fun(More) -> #{<<"waypoint">> => maps:merge(Place, More)} end,
    Tel = fun(Kind, Values) -> #{<<"telemetry">> => #{Kind => Values}} end,
    ?assertMatch({'POSITION_APP', #{position := #{latitude := 24.147, longitude := 120.673, altitude := 85}}},
                 Send(<<"position">>, Pos(#{<<"altitude">> => 85.0}))),
    ?assertMatch({'NODEINFO_APP', #{user := #{long_name := <<"Home gw">>}}}, Send(<<"nodeinfo">>, #{})),
    %% telemetry: the radio's own, or given
    ?assertMatch({_, #{telemetry := #{device_metrics := #{battery_level := 101}}}},
                 Send(<<"telemetry">>, #{})),
    ?assertMatch({_, #{telemetry := #{device_metrics := #{battery_level := 69}}}},
                 Send(<<"telemetry">>, Tel(<<"device_metrics">>, #{<<"battery_level">> => 69}))),
    ?assertMatch({_, #{telemetry := #{environment_metrics := #{temperature := 25.5}}}},
                 Send(<<"environment">>, Tel(<<"environment_metrics">>, #{<<"temperature">> => 25.5}))),
    {'WAYPOINT_APP', #{waypoint := Waypoint}} = Send(<<"waypoint">>, Way(#{<<"name">> => <<"Meet here">>})),
    ?assertMatch(#{name := <<"Meet here">>, latitude_i := 241470000, locked_to := 7, id := _}, Waypoint),
    ?assert(maps:get(expire, Waypoint) > erlang:system_time(second) + 3500),
    %% mistakes
    ?assertEqual(no_data, Send(<<"position">>, #{})),
    ?assertEqual(no_data, Send(<<"environment">>, #{})),
    ?assertEqual(unknown_what, Send(<<"power">>, #{})),
    ?assertEqual(unknown_what, Send(undefined, #{})),
    ?assertEqual(bad_data, Send(<<"position">>, #{<<"position">> => #{<<"latitude">> => 24.147}})),
    ?assertEqual(bad_data, Send(<<"position">>, #{<<"position">> => 7})),
    ?assertEqual(bad_data, Send(<<"position">>, Pos(#{<<"latitude">> => 91}))),
    ?assertEqual(bad_data, Send(<<"position">>, Pos(#{<<"altitude">> => <<"high">>}))),
    ?assertEqual(bad_data, Send(<<"position">>, Pos(#{<<"colour">> => 1}))),
    ?assertEqual(bad_data, Send(<<"telemetry">>, Tel(<<"device_metrics">>, #{<<"battery_level">> => -1}))),
    ?assertEqual(bad_data, Send(<<"telemetry">>, Tel(<<"device_metrics">>, #{}))),
    ?assertEqual(bad_data, Send(<<"environment">>, Tel(<<"device_metrics">>, #{<<"battery_level">> => 1}))),
    ?assertEqual(bad_data, Send(<<"waypoint">>, Way(#{<<"name">> => 7}))),
    ?assertEqual(too_long, Send(<<"waypoint">>, Way(#{<<"name">> => binary:copy(<<"x">>, 30)}))).

%% #mesh_answer{} -> the JSON of mesh/resp/<ref>: what lora_mesh/README.md says
encode_test() ->
    Json = fun(Answer) -> json:decode(lora_mesh_connector_mqtt:encode_answer(Answer)) end,
    Base = #mesh_answer{ref = <<"a1">>, type = <<"text">>, bridge = home, to = <<"!0c0c0c0c">>},
    ?assertEqual(#{<<"ref">> => <<"a1">>, <<"ok">> => true, <<"type">> => <<"text">>,
                   <<"bridge">> => <<"home">>, <<"to">> => <<"!0c0c0c0c">>,
                   <<"from">> => <<"!0c0c0c0c">>, <<"ack">> => <<"received">>},
                 Json(Base#mesh_answer{from = <<"!0c0c0c0c">>, ack = received})),
    ?assertEqual(#{<<"ref">> => <<"a1">>, <<"ok">> => false, <<"error">> => <<"bad_to">>},
                 Json(#mesh_answer{ref = <<"a1">>, error = bad_to})),
    %% a hop always has both fields, and an empty way back is shown
    ?assertMatch(#{<<"towards">> := [#{<<"id">> := null, <<"snr">> := null},
                                     #{<<"id">> := <<"!0c0c0c0c">>, <<"snr">> := 5.0}],
                   <<"back">> := []},
                 Json(Base#mesh_answer{towards = [#mesh_hop{}, #mesh_hop{id = <<"!0c0c0c0c">>, snr = 5.0}],
                                       back = []})),
    %% the node's data stands beside the other fields, not under "data"
    Data = Json(Base#mesh_answer{what = <<"telemetry">>, rx_snr = 7.5, rx_rssi = -90,
                                 data = #{telemetry => #{device_metrics => #{battery_level => 95}}}}),
    ?assertMatch(#{<<"what">> := <<"telemetry">>, <<"rx_snr">> := 7.5, <<"rx_rssi">> := -90,
                   <<"telemetry">> := #{<<"device_metrics">> := #{<<"battery_level">> := 95}}},
                 Data),
    ?assertNot(maps:is_key(<<"data">>, Data)).

%%====================================================================
%% A bridge and a fake node
%%====================================================================

received_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      %% first "relayed", as our own radio reports it, then the real ACK
                      [ack(?MY_NUM, Id, 'NONE'), ack(To, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(text()),
                      ?assertEqual(#mesh_answer{ref = <<"a1">>, type = <<"text">>,
                                                to = <<"!0c0c0c0c">>, from = <<"!0c0c0c0c">>,
                                                bridge = home, ack = received},
                                   answer()),
                      %% answered once, and the timer is gone
                      ?assertEqual(none, answer(1500))
              end).

relayed_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'NONE')] end,
              fun() ->
                      ok = ask(text()),
                      ?assertMatch(#mesh_answer{error = undefined, ack = relayed}, answer())
              end).

error_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'MAX_RETRANSMIT')] end,
              fun() ->
                      ok = ask(text()),
                      ?assertMatch(#mesh_answer{error = 'MAX_RETRANSMIT'}, answer())
              end).

timeout_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      %% the ACK of another packet, and one from a stranger
                      [ack(To, Id bxor 1, 'NONE'), ack(16#0a0b0c0d, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(text()),
                      ?assertMatch(#mesh_answer{ref = <<"a1">>, error = timeout}, answer())
              end).

%% Hill top is in between; the ACK that comes first is not the answer
traceroute_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To, hop_limit = 5,
                               payload_variant = {decoded, #data{portnum = 'TRACEROUTE_APP',
                                                                 want_response = true}}}) ->
                      [ack(To, Id, 'NONE'),
                       route(To, Id, #route_discovery{route = [16#0a0b0c0d],
                                                      snr_towards = [38, -14],
                                                      route_back = [16#0a0b0c0d],
                                                      snr_back = [-12, 41]})]
              end,
              fun() ->
                      ok = ask((traceroute())#mesh_req{hop_limit = 5}),
                      MyId = lora_mesh_node:node_id(?MY_NUM),
                      ?assertEqual(#mesh_answer{ref = <<"a1">>, type = <<"traceroute">>,
                                                to = <<"!0c0c0c0c">>, from = <<"!0c0c0c0c">>,
                                                bridge = home, my_id = MyId,
                                                towards = [#mesh_hop{id = <<"!0a0b0c0d">>, snr = 9.5},
                                                           #mesh_hop{id = <<"!0c0c0c0c">>, snr = -3.5}],
                                                back = [#mesh_hop{id = <<"!0a0b0c0d">>, snr = -3.0},
                                                        #mesh_hop{id = MyId, snr = 10.25}]},
                                   answer())
              end).

%% a node in between that did not say who it is, and no way back
unknown_hops_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      [route(To, Id, #route_discovery{route = [?MESH_BROADCAST],
                                                      snr_towards = [-128, 20]})]
              end,
              fun() ->
                      ok = ask(traceroute()),
                      ?assertMatch(#mesh_answer{error = undefined,
                                                towards = [#mesh_hop{id = undefined, snr = undefined},
                                                           #mesh_hop{id = <<"!0c0c0c0c">>, snr = 5.0}],
                                                back = []},
                                   answer())
              end).

too_soon_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'RATE_LIMIT_EXCEEDED')] end,
              fun() ->
                      ok = ask(traceroute()),
                      ?assertMatch(#mesh_answer{error = 'RATE_LIMIT_EXCEEDED'}, answer())
              end).

%% what we ask for goes out as the right packet, with our own data in it,
%% and what comes back is the same as in mesh/packet
telemetry_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To,
                               payload_variant = {decoded, #data{portnum = 'TELEMETRY_APP',
                                                                 payload = Payload,
                                                                 want_response = true}}}) ->
                      #telemetry{variant = {device_metrics, #device_metrics{battery_level = 101}}} =
                          meshtastic_pb:decode_msg(Payload, telemetry),
                      Metrics = #device_metrics{battery_level = 74, voltage = 4.0},
                      [ack(To, Id, 'NONE'),
                       data(To, Id, 'TELEMETRY_APP', #telemetry{variant = {device_metrics, Metrics}})]
              end,
              fun() ->
                      ok = ask(what(<<"telemetry">>)),
                      Metrics = #{battery_level => 74, voltage => 4.0},
                      ?assertEqual(#mesh_answer{ref = <<"a1">>, type = <<"request">>,
                                                what = <<"telemetry">>, bridge = home,
                                                to = <<"!0c0c0c0c">>, from = <<"!0c0c0c0c">>,
                                                rx_snr = 7.5, rx_rssi = -90, hops = 1,
                                                data = #{telemetry => #{device_metrics => Metrics}}},
                                   answer())
              end).

%% hops: 0 when we heard the node itself, undefined from old firmware
hops_test() ->
    Req = what(<<"telemetry">>),
    Hops = fun(Start, Limit) ->
                   Packet = data(?SCHOOL, 1, 'TELEMETRY_APP',
                                 #telemetry{variant = {device_metrics, #device_metrics{battery_level = 74}}}),
                   {done, Answer} = lora_mesh_request:answer(Req, ?MY_NUM,
                                                             Packet#mesh_packet{hop_start = Start,
                                                                                hop_limit = Limit}),
                   Answer#mesh_answer.hops
           end,
    ?assertEqual([0, 2, undefined], [Hops(3, 3), Hops(3, 1), Hops(0, 3)]).

telemetry_kinds_test_() ->
    with_node(fun(#mesh_packet{payload_variant = {decoded, #data{payload = Payload}}}) ->
                      #telemetry{variant = {Kind, _}} = meshtastic_pb:decode_msg(Payload, telemetry),
                      asked ! {kind, Kind},
                      []
              end,
              fun() ->
                      register(asked, self()),
                      Kinds = [begin
                                   ok = ask(what(What)),
                                   receive {kind, Kind} -> Kind after 5000 -> none end
                               end
                               || What <- [<<"environment">>, <<"power">>, <<"local_stats">>]],
                      unregister(asked),
                      ?assertEqual([environment_metrics, power_metrics, local_stats], Kinds)
              end).

position_and_nodeinfo_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To,
                               payload_variant = {decoded, #data{portnum = Port, payload = Payload}}}) ->
                      case Port of
                          'POSITION_APP' ->
                              [data(To, Id, Port, #position{latitude_i = 241460000, longitude_i = 1206790000})];
                          'NODEINFO_APP' ->
                              %% our own name goes with the question
                              #user{long_name = <<"Home gw">>} = meshtastic_pb:decode_msg(Payload, user),
                              [data(To, Id, Port, #user{long_name = <<"School">>})]
                      end
              end,
              fun() ->
                      ok = ask(what(<<"position">>)),
                      ?assertMatch(#mesh_answer{error = undefined,
                                                data = #{position := #{latitude := 24.146,
                                                                       longitude := 120.679}}},
                                   answer()),
                      ok = ask(what(<<"nodeinfo">>)),
                      ?assertMatch(#mesh_answer{error = undefined,
                                                data = #{user := #{long_name := <<"School">>}}},
                                   answer())
              end).

%% it has the question but does not answer: not the same as "nobody there"
no_reply_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) -> [ack(To, Id, 'NONE')] end,
              fun() ->
                      ok = ask(what(<<"position">>)),
                      ?assertMatch(#mesh_answer{what = <<"position">>, error = no_reply}, answer()),
                      ok = ask(what(<<"weather">>)),
                      ?assertMatch(#mesh_answer{error = unknown_what}, answer()),
                      ok = ask(what(undefined)),
                      ?assertMatch(#mesh_answer{error = unknown_what}, answer())
              end).

%% to one node: its ACK, as for a text
send_to_one_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = ?SCHOOL, want_ack = true,
                               payload_variant = {decoded, #data{portnum = 'NODEINFO_APP'}}}) ->
                      [ack(?SCHOOL, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(send(<<"nodeinfo">>)),
                      ?assertMatch(#mesh_answer{error = undefined, ack = received,
                                                type = <<"send">>, what = <<"nodeinfo">>},
                                   answer())
              end).

%% to everyone: no ACK asked for; "sent" after two seconds, or the
%% radio's own error before that
send_to_everyone_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = ?MESH_BROADCAST, want_ack = false,
                               payload_variant = {decoded, #data{portnum = Port}}}) ->
                      case Port of
                          'NODEINFO_APP' -> [];
                          'TELEMETRY_APP' -> [ack(?MY_NUM, Id, 'RATE_LIMIT_EXCEEDED')]
                      end
              end,
              fun() ->
                      Everyone = (send(<<"nodeinfo">>))#mesh_req{to = ?MESH_BROADCAST, timeout_ms = 30000},
                      ok = ask(Everyone),
                      ?assertEqual(none, answer(1000)),
                      ?assertMatch(#mesh_answer{error = undefined, ack = sent, from = undefined}, answer(2000)),
                      ok = ask(Everyone#mesh_req{what = <<"telemetry">>}),
                      ?assertMatch(#mesh_answer{error = 'RATE_LIMIT_EXCEEDED', ack = undefined}, answer(1000))
              end).

%% our radio's battery changes after we connected: send the new one
own_telemetry_test_() ->
    with_node(fun(#mesh_packet{payload_variant = {decoded, #data{portnum = 'NODEINFO_APP'}}}) ->
                      Metrics = #device_metrics{battery_level = 55},
                      [data(?MY_NUM, 0, 'TELEMETRY_APP', #telemetry{variant = {device_metrics, Metrics}})];
                 (#mesh_packet{id = Id, payload_variant = {decoded, #data{payload = Payload}}}) ->
                      #telemetry{variant = {device_metrics, #device_metrics{battery_level = 55}}} =
                          meshtastic_pb:decode_msg(Payload, telemetry),
                      [ack(?SCHOOL, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(send(<<"nodeinfo">>)),
                      ?assertMatch(#mesh_answer{error = timeout}, answer()),
                      ok = ask(send(<<"telemetry">>)),
                      ?assertMatch(#mesh_answer{ack = received}, answer())
              end).

%% two at once: each ACK finds its own request
two_requests_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      case To of
                          ?SCHOOL -> [];
                          _ -> [ack(To, Id, 'NONE')]
                      end
              end,
              fun() ->
                      ok = ask((text())#mesh_req{ref = <<"slow">>}),
                      ok = ask((text())#mesh_req{ref = <<"fast">>, to = 16#0a0b0c0d}),
                      ?assertMatch(#mesh_answer{ref = <<"fast">>, error = undefined}, answer()),
                      ?assertMatch(#mesh_answer{ref = <<"slow">>, error = timeout}, answer())
              end).

not_sent_test_() ->
    with_node(fun(_) -> [] end,
              fun() ->
                      ok = ask((text())#mesh_req{text = undefined}),
                      ?assertMatch(#mesh_answer{error = no_text}, answer()),
                      ok = ask((text())#mesh_req{to = ?MESH_BROADCAST}),
                      ?assertMatch(#mesh_answer{error = no_destination}, answer()),
                      ok = ask((text())#mesh_req{text = binary:copy(<<"x">>, 234)}),
                      ?assertMatch(#mesh_answer{error = too_long}, answer()),
                      ok = ask((text())#mesh_req{type = <<"dance">>}),
                      ?assertMatch(#mesh_answer{error = unknown_type}, answer()),
                      ?assertEqual({error, no_bridge}, ask((text())#mesh_req{bridge = barn})),
                      MeshCore = lora_mesh_meshcore:num_from_hex(<<"a1a2a3a4a5a6">>),
                      ?assertEqual({error, not_supported}, ask((text())#mesh_req{to = MeshCore}))
              end).

%% the radio goes away while a request waits
disconnected_test_() ->
    with_node(fun(_) -> exit(normal) end,
              fun() ->
                      ok = ask((text())#mesh_req{timeout_ms = 10000}),
                      ?assertMatch(#mesh_answer{error = disconnected}, answer()),
                      ok = ask(text()),
                      ?assertMatch(#mesh_answer{error = not_connected}, answer())
              end).

%%====================================================================
%% Helpers
%%====================================================================

flush() ->
    receive _ -> flush()
    after 0 -> ok
    end.

%% lora_mesh without MQTT: this process gets what the connector would
with_node(Answer, Test) ->
    {timeout, 20,
     fun() ->
             %% eunit runs tests in one process: forget the last test's messages
             flush(),
             {ok, Scope} = pg:start_link(?PG_SCOPE),
             {ok, Reg} = lora_mesh_registry:start_link(#{notify => undefined}),
             {ok, Router} = lora_mesh_router:start_link(#{dedup_ms => 10, subscriber => self()}),
             Me = #node_info{num = ?MY_NUM,
                             user = #user{long_name = <<"Home gw">>},
                             device_metrics = #device_metrics{battery_level = 101}},
             {ok, Port} = lora_mesh_fake_node:start(home, [{node_info, Me}], Answer),
             {ok, Bridge} = lora_mesh_node:start_link(#{id => home, host => "127.0.0.1", port => Port}),
             receive {bridge, home, {status, #{connected := true}}} -> ok
             after 5000 -> error(not_connected)
             end,
             try Test()
             after lora_mesh_fake_node:stop([Bridge, Router, Reg, Scope])
             end
     end}.

ask(#mesh_req{} = Req) ->
    lora_mesh_node:request(Req).

ack(From, Id, Reason) ->
    lora_mesh_fake_node:ack_packet(From, ?MY_NUM, Id, Reason).

data(From, Id, Port, Rec) ->
    lora_mesh_fake_node:reply_packet(From, ?MY_NUM, Id, Port, meshtastic_pb:encode_msg(Rec)).

%% requests to School, one second to answer
text() ->
    #mesh_req{ref = <<"a1">>, type = <<"text">>, to = ?SCHOOL, timeout_ms = 1000, text = <<"hi">>}.

traceroute() ->
    (text())#mesh_req{type = <<"traceroute">>, text = undefined}.

send(What) ->
    (text())#mesh_req{type = <<"send">>, text = undefined, what = What}.

what(What) ->
    (text())#mesh_req{type = <<"request">>, text = undefined, what = What}.

route(From, Id, Route) ->
    lora_mesh_fake_node:route_packet(From, ?MY_NUM, Id, Route).

answer() ->
    answer(5000).

answer(Ms) ->
    receive {answer, #mesh_answer{} = Answer} -> Answer
    after Ms -> none
    end.
