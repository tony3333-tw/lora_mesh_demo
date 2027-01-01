%%
%% rebar3 eunit: the parts that need no broker. The examples themselves
%% are tried against lora_mesh's demo (see README.md).
%%
-module(mte_tests).

-include_lib("eunit/include/eunit.hrl").

sample_nodes() ->
    [#{<<"id">> => <<"!0a0b0c0d">>, <<"num">> => 168496141,
       <<"long_name">> => <<"Hill top">>, <<"short_name">> => <<"HILL">>},
     #{<<"id">> => <<"!0c0c0c0c">>, <<"num">> => 202116108,
       <<"long_name">> => null, <<"short_name">> => null}].

find_test() ->
    [Hill, NoName] = sample_nodes(),
    ?assertEqual({ok, Hill}, mtc:find(sample_nodes(), "hill top")),
    ?assertEqual({ok, Hill}, mtc:find(sample_nodes(), "HILL")),
    ?assertEqual({ok, Hill}, mtc:find(sample_nodes(), "168496141")),
    ?assertEqual({ok, NoName}, mtc:find(sample_nodes(), "!0C0C0C0C")),
    ?assertEqual(error, mtc:find(sample_nodes(), "nobody")).

names_test() ->
    Names = mtc:names(sample_nodes()),
    ?assertEqual(<<"Hill top">>, mtc:name(Names, <<"!0a0b0c0d">>)),
    ?assertEqual(<<"!0c0c0c0c">>, mtc:name(Names, <<"!0c0c0c0c">>)),
    ?assertEqual(<<"Bob">>, mtc:sender(#{<<"sender_name">> => <<"Bob">>}, Names)),
    ?assertEqual(<<"Hill top">>, mtc:sender(#{<<"from">> => <<"!0a0b0c0d">>}, Names)).

dest_test() ->
    %% an id needs no broker: it is used as it is
    ?assertEqual(<<"!0a0b0c0d">>, mtc:dest(no_client, #{dest => "!0A0B0C0D"})),
    ?assertError({missing_option, _}, mtc:dest(no_client, #{})).

rx_test() ->
    Rx = #{<<"to">> => <<"!ffffffff">>,
           <<"rxq">> => #{<<"hop_start">> => 3, <<"hop_limit">> => 2}},
    ?assert(mtc:is_channel(Rx)),
    ?assertEqual(1, mtc:hops(Rx)).

decode_test() ->
    C = #{prefix => <<"mesh">>},
    ?assertEqual({rx, #{<<"text">> => <<"hi">>}},
                 mtc:decode(C, #{topic => <<"mesh/rx/!0a0b0c0d">>, payload => <<"{\"text\":\"hi\"}">>})),
    %% a removed retained node record
    ?assertEqual(ignore, mtc:decode(C, #{topic => <<"mesh/node/!0a0b0c0d">>, payload => <<>>})),
    ?assertEqual(ignore, mtc:decode(C, #{topic => <<"other/rx/x">>, payload => <<"{}">>})).

new_topics_test() ->
    %% lora_mesh 0.4.0: packets, bridge info and status, lora_mesh's own status
    C = #{prefix => <<"mesh">>},
    Pub = fun(T) -> #{topic => T, payload => <<"{\"a\":1}">>} end,
    ?assertEqual({packet, #{<<"a">> => 1}}, mtc:decode(C, Pub(<<"mesh/packet/!0a0b0c0d">>))),
    ?assertEqual({bridge_info, <<"home">>, #{<<"a">> => 1}},
                 mtc:decode(C, Pub(<<"mesh/bridge/home/info">>))),
    ?assertEqual({bridge_status, <<"home">>, #{<<"a">> => 1}},
                 mtc:decode(C, Pub(<<"mesh/bridge/home/status">>))),
    ?assertEqual({status, #{<<"a">> => 1}}, mtc:decode(C, Pub(<<"mesh/status">>))),
    ?assertEqual(ignore, mtc:decode(C, Pub(<<"mesh/bridge/home">>))).

tx_test() ->
    ?assertEqual(#{<<"text">> => <<"hi">>, <<"channel">> => 1, <<"protocol">> => <<"meshtastic">>},
                 mte_mqtt_send:tx(#{message => "hi", channel => 1})),
    ?assertEqual(#{<<"text">> => <<"hi">>, <<"channel">> => 0, <<"to">> => <<"!0a0b0c0d">>},
                 mte_mqtt_send:tx(#{message => "hi", dest => "!0a0b0c0d"})),
    %% the LFE twin builds the same JSON
    ?assertEqual(mte_mqtt_send:tx(#{message => "hi", dest => "!0a0b0c0d"}),
                 mtl_mqtt_send:tx(#{message => "hi", dest => "!0a0b0c0d"})).

req_test() ->
    %% the part of a mesh/req that is the same for every type
    ?assertEqual(#{<<"ref">> => <<"r1">>, <<"type">> => <<"text">>, <<"channel">> => 0,
                   <<"hop_limit">> => 3, <<"timeout">> => 30},
                 mtc:req(<<"r1">>, <<"text">>, #{})),
    ?assertEqual(#{<<"ref">> => <<"r1">>, <<"type">> => <<"text">>, <<"channel">> => 1,
                   <<"hop_limit">> => 5, <<"timeout">> => 60, <<"to">> => <<"!0a0b0c0d">>, <<"bridge">> => <<"home">>},
                 mtc:req(<<"r1">>, <<"text">>, #{to => <<"!0a0b0c0d">>, bridge => "home",
                                                 channel => 1, hop_limit => 5, timeout => 60, message => "hi"})).

traceroute_test() ->
    Names = mtc:names(sample_nodes()),
    Hop = fun(Id, Snr) -> #{<<"id">> => Id, <<"snr">> => Snr} end,
    Answer = #{<<"my_id">> => <<"!0600d1e5">>, <<"from">> => <<"!0c0c0c0c">>,
               <<"towards">> => [Hop(<<"!0a0b0c0d">>, 9.5), Hop(null, null), Hop(<<"!0c0c0c0c">>, -3.5)],
               <<"back">> => [Hop(<<"!0600d1e5">>, 10.25)]},
    Text = <<"Route traced towards destination:\n"
             "!0600d1e5 --> Hill top (9.5dB) --> Unknown (?dB) --> !0c0c0c0c (-3.5dB)\n"
             "Route traced back to us:\n"
             "!0c0c0c0c --> !0600d1e5 (10.25dB)\n">>,
    ?assertEqual(Text, iolist_to_binary(mte_traceroute:lines(Answer, Names))),
    ?assertEqual(Text, iolist_to_binary(mtl_traceroute:lines(Answer, Names))),
    %% no way back recorded: only the first two lines
    Short = iolist_to_binary(mte_traceroute:lines(Answer#{<<"back">> := []}, Names)),
    ?assertEqual(nomatch, binary:match(Short, <<"back to us">>)),
    ?assertEqual(Short, iolist_to_binary(mtl_traceroute:lines(Answer#{<<"back">> := []}, Names))).

request_test() ->
    Both = fun(Answer) ->
                   Text = iolist_to_binary(mte_request:lines(Answer)),
                   ?assertEqual(Text, iolist_to_binary(mtl_request:lines(Answer))),
                   Text
           end,
    ?assertEqual(<<"Telemetry received:\nBattery level: 95%\nVoltage: 4.25 V\n">>,
                 Both(#{<<"telemetry">> => #{<<"time">> => 1,
                                             <<"device_metrics">> => #{<<"battery_level">> => 95,
                                                                       <<"voltage">> => 4.25}}})),
    ?assertEqual(<<"Telemetry received:\nenvironment_metrics:\n"
                   "  relative_humidity: 61.00\n  temperature: 22.70\n">>,
                 Both(#{<<"telemetry">> => #{<<"environment_metrics">> =>
                                                 #{<<"temperature">> => 22.700000762939453,
                                                   <<"relative_humidity">> => 61.0}}})),
    ?assertEqual(<<"Position received: (24.146, 120.679) 85m full precision\n">>,
                 Both(#{<<"position">> => #{<<"latitude">> => 24.146, <<"longitude">> => 120.679,
                                            <<"altitude">> => 85, <<"precision_bits">> => 32}})),
    ?assertEqual(<<"Position received: (unknown) position disabled\n">>, Both(#{<<"position">> => #{}})),
    ?assertMatch(<<"Node info received:\n", _/binary>>,
                 Both(#{<<"user">> => #{<<"long_name">> => <<"School">>}})).

send_test() ->
    Both = fun(What, Opts) ->
                   Fields = mte_send:fields(What, Opts),
                   ?assertEqual(Fields, mtl_send:fields(What, Opts)),
                   Fields
           end,
    Place = #{lat => 24.147, lon => 120.673},
    ?assertEqual(#{<<"what">> => <<"position">>,
                   <<"position">> => #{<<"latitude">> => 24.147, <<"longitude">> => 120.673,
                                       <<"altitude">> => 85}},
                 Both("position", Place#{alt => 85})),
    ?assertEqual(#{<<"what">> => <<"position">>,
                   <<"position">> => #{<<"latitude">> => 24.147, <<"longitude">> => 120.673}},
                 Both("position", Place)),
    ?assertEqual(#{<<"what">> => <<"nodeinfo">>}, Both("nodeinfo", #{})),
    ?assertMatch(#{<<"what">> := <<"telemetry">>,
                   <<"telemetry">> := #{<<"device_metrics">> := #{<<"battery_level">> := 69}}},
                 Both("device", #{})),
    ?assertMatch(#{<<"telemetry">> := #{<<"environment_metrics">> := _}}, Both("environment", #{})),
    %% a waypoint has the time in it, so the two may differ by a second
    [?assertMatch(#{<<"waypoint">> := #{<<"name">> := <<"Meet here">>, <<"latitude">> := 24.147}},
                  M:fields("waypoint", Place#{message => "Meet here"}))
     || M <- [mte_send, mtl_send]],
    %% no default position
    [?assertError({missing_option, _}, M:fields(What, #{}))
     || M <- [mte_send, mtl_send], What <- ["position", "waypoint"]].

foxhunt_test() ->
    Line = fun(Result) ->
                   Text = iolist_to_binary(mte_foxhunt:line(Result, <<"Tracker">>)),
                   ?assertEqual(Text, iolist_to_binary(mtl_foxhunt:line(Result, <<"Tracker">>))),
                   Text
           end,
    Answer = #{<<"rx_snr">> => 7.5, <<"rx_rssi">> => -90},
    ?assertEqual(<<"SNR: 7.5  RSSI: -90  direct">>, Line({ok, Answer#{<<"hops">> => 0}})),
    ?assertEqual(<<"SNR: 7.5  RSSI: -90  1 hop: this is the node that repeated it, not Tracker">>,
                 Line({ok, Answer#{<<"hops">> => 1}})),
    ?assertEqual(<<"SNR: 7.5  RSSI: -90  2 hops: this is the node that repeated it, not Tracker">>,
                 Line({ok, Answer#{<<"hops">> => 2}})),
    ?assertEqual(<<"SNR: 7.5  RSSI: -90  hops not known">>, Line({ok, Answer})),
    ?assertEqual(<<"Tracker has the question, but did not answer">>, Line({error, <<"no_reply">>})),
    ?assertEqual(<<"No answer: timeout">>, Line({error, <<"timeout">>})),
    ?assertMatch(<<"No answer from lora_mesh", _/binary>>, Line(no_answer)),
    %% 15 seconds, and never so often that the radio refuses
    [?assertEqual([15, 11, 11, 20, 300],
                  [M:every(O) || O <- [#{}, #{every => 5}, #{every => 11}, #{every => 20}, #{every => 999}]])
     || M <- [mte_foxhunt, mtl_foxhunt]].

compact_test() ->
    Full = mtp:decode(mtp:encode(#{to => 5, decoded => #{portnum => 'TEXT_MESSAGE_APP'}},
                                 mesh_packet),
                      mesh_packet),
    ?assertEqual(#{to => 5, decoded => #{portnum => 'TEXT_MESSAGE_APP'}},
                 mtp:compact(Full, mesh_packet)).
