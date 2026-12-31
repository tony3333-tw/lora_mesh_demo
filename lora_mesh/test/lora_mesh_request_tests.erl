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
                                args = #{<<"text">> := <<"hi">>}}},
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

%%====================================================================
%% A bridge and a fake node
%%====================================================================

received_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      %% first "relayed", as our own radio reports it, then the real ACK
                      [ack(?MY_NUM, Id, 'NONE'), ack(To, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(#{}),
                      ?assertEqual(#{ref => <<"a1">>, ok => true, type => <<"text">>,
                                     to => <<"!0c0c0c0c">>, from => <<"!0c0c0c0c">>,
                                     bridge => home, ack => received},
                                   answer()),
                      %% answered once, and the timer is gone
                      ?assertEqual(none, answer(1500))
              end).

relayed_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'NONE')] end,
              fun() ->
                      ok = ask(#{}),
                      ?assertMatch(#{ok := true, ack := relayed}, answer())
              end).

error_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'MAX_RETRANSMIT')] end,
              fun() ->
                      ok = ask(#{}),
                      ?assertMatch(#{ok := false, error := 'MAX_RETRANSMIT'}, answer())
              end).

timeout_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      %% the ACK of another packet, and one from a stranger
                      [ack(To, Id bxor 1, 'NONE'), ack(16#0a0b0c0d, Id, 'NONE')]
              end,
              fun() ->
                      ok = ask(#{}),
                      ?assertMatch(#{ref := <<"a1">>, ok := false, error := timeout}, answer())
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
                      ok = ask(#{type => <<"traceroute">>, args => #{}, hop_limit => 5}),
                      ?assertEqual(#{ref => <<"a1">>, ok => true, type => <<"traceroute">>,
                                     to => <<"!0c0c0c0c">>, from => <<"!0c0c0c0c">>,
                                     bridge => home, my_id => lora_mesh_node:node_id(?MY_NUM),
                                     towards => [#{id => <<"!0a0b0c0d">>, snr => 9.5},
                                                 #{id => <<"!0c0c0c0c">>, snr => -3.5}],
                                     back => [#{id => <<"!0a0b0c0d">>, snr => -3.0},
                                              #{id => lora_mesh_node:node_id(?MY_NUM), snr => 10.25}]},
                                   answer())
              end).

%% a node in between that did not say who it is, and no way back
unknown_hops_test_() ->
    with_node(fun(#mesh_packet{id = Id, to = To}) ->
                      [route(To, Id, #route_discovery{route = [?MESH_BROADCAST],
                                                      snr_towards = [-128, 20]})]
              end,
              fun() ->
                      ok = ask(#{type => <<"traceroute">>, args => #{}}),
                      ?assertMatch(#{ok := true,
                                     towards := [#{id := undefined, snr := undefined},
                                                 #{id := <<"!0c0c0c0c">>, snr := 5.0}],
                                     back := []},
                                   answer())
              end).

too_soon_test_() ->
    with_node(fun(#mesh_packet{id = Id}) -> [ack(?MY_NUM, Id, 'RATE_LIMIT_EXCEEDED')] end,
              fun() ->
                      ok = ask(#{type => <<"traceroute">>, args => #{}}),
                      ?assertMatch(#{ok := false, error := 'RATE_LIMIT_EXCEEDED'}, answer())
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
                      ok = ask(#{ref => <<"slow">>}),
                      ok = ask(#{ref => <<"fast">>, to => 16#0a0b0c0d}),
                      ?assertMatch(#{ref := <<"fast">>, ok := true}, answer()),
                      ?assertMatch(#{ref := <<"slow">>, error := timeout}, answer())
              end).

not_sent_test_() ->
    with_node(fun(_) -> [] end,
              fun() ->
                      ok = ask(#{args => #{}}),
                      ?assertMatch(#{error := no_text}, answer()),
                      ok = ask(#{to => ?MESH_BROADCAST}),
                      ?assertMatch(#{error := no_destination}, answer()),
                      ok = ask(#{args => #{<<"text">> => binary:copy(<<"x">>, 234)}}),
                      ?assertMatch(#{error := too_long}, answer()),
                      ok = ask(#{type => <<"dance">>}),
                      ?assertMatch(#{error := unknown_type}, answer()),
                      ?assertEqual({error, no_bridge}, ask(#{bridge => barn})),
                      ?assertEqual({error, not_supported},
                                   ask(#{to => lora_mesh_meshcore:num_from_hex(<<"a1a2a3a4a5a6">>)}))
              end).

%% the radio goes away while a request waits
disconnected_test_() ->
    with_node(fun(_) -> exit(normal) end,
              fun() ->
                      ok = ask(#{timeout_ms => 10000}),
                      ?assertMatch(#{ok := false, error := disconnected}, answer()),
                      ok = ask(#{}),
                      ?assertMatch(#{ok := false, error := not_connected}, answer())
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
             {ok, Port} = lora_mesh_fake_node:start(home, [], Answer),
             {ok, Bridge} = lora_mesh_node:start_link(#{id => home, host => "127.0.0.1", port => Port}),
             receive {bridge, home, {status, #{connected := true}}} -> ok
             after 5000 -> error(not_connected)
             end,
             try Test()
             after lora_mesh_fake_node:stop([Bridge, Router, Reg, Scope])
             end
     end}.

ask(Changes) ->
    Req = #mesh_req{ref = maps:get(ref, Changes, <<"a1">>),
                    type = maps:get(type, Changes, <<"text">>),
                    bridge = maps:get(bridge, Changes, any),
                    to = maps:get(to, Changes, ?SCHOOL),
                    hop_limit = maps:get(hop_limit, Changes, 3),
                    timeout_ms = maps:get(timeout_ms, Changes, 1000),
                    args = maps:get(args, Changes, #{<<"text">> => <<"hi">>})},
    lora_mesh_node:request(Req).

ack(From, Id, Reason) ->
    lora_mesh_fake_node:ack_packet(From, ?MY_NUM, Id, Reason).

route(From, Id, Route) ->
    lora_mesh_fake_node:route_packet(From, ?MY_NUM, Id, Route).

answer() ->
    answer(5000).

answer(Ms) ->
    receive {answer, Map} -> Map
    after Ms -> none
    end.
