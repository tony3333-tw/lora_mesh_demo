%% JSON -> records -> HTML, in both languages, and Yaws itself on a free
%% port. No broker and no lora_mesh.
-module(lora_mesh_web_tests).

-include_lib("eunit/include/eunit.hrl").
-include("lora_mesh_web.hrl").

-define(NOW, 1798825030).

%%====================================================================
%% JSON -> records
%%====================================================================

%% a real message from the demo
node_test() ->
    Json = <<"{\"id\":\"!0a0b0c0d\",\"protocol\":\"meshtastic\",\"long_name\":\"Hill top\",\"battery_level\":null,"
             "\"position\":{\"time\":0,\"latitude\":24.1477,\"longitude\":120.6736,\"altitude\":null},"
             "\"heard_by\":{\"home\":{\"at\":1798825026,\"rxq\":{\"rx_snr\":4.75,\"rx_rssi\":-90}}},"
             "\"last_heard\":1798825026}">>,
    ?assertEqual({put, #node{id = <<"!0a0b0c0d">>,
                             protocol = <<"meshtastic">>,
                             name = <<"Hill top">>,
                             battery = undefined,
                             place = #place{latitude = 24.1477, longitude = 120.6736},
                             last_heard = 1798825026,
                             heard_by = [#heard{bridge = <<"home">>, at = 1798825026, snr = 4.75}]}},
                 lmw_json:message([<<"node">>, <<"!0a0b0c0d">>], Json)).

status_test() ->
    ?assertEqual({put, #bridge{id = <<"home">>, protocol = <<"meshtastic">>, connected = true}},
                 lmw_json:message([<<"bridge">>, <<"home">>, <<"status">>],
                                  <<"{\"connected\":true,\"protocol\":\"meshtastic\"}">>)),
    ?assertEqual({lora_mesh, up}, lmw_json:message([<<"status">>], <<"{\"online\":true}">>)),
    ?assertEqual({lora_mesh, down}, lmw_json:message([<<"status">>], <<"{\"online\":false}">>)),
    ?assertEqual({delete, node, <<"!1">>}, lmw_json:message([<<"node">>, <<"!1">>], <<>>)).

%% anybody can write to the broker: nothing may crash us
strange_test() ->
    Node = [<<"node">>, <<"!1">>],
    [?assertEqual(ignore, lmw_json:message(Topic, Payload))
     || {Topic, Payload} <- [{Node, <<"hello">>},
                             {Node, <<"[1]">>},
                             {[<<"status">>], <<"{}">>},
                             {[<<"other">>], <<"{}">>}]],
    ?assertEqual({put, #node{id = <<"!1">>}},
                 lmw_json:message(Node, <<"{\"long_name\":7,\"battery_level\":\"x\",\"heard_by\":[],"
                                          "\"position\":{\"latitude\":99,\"longitude\":1}}">>)).

%%====================================================================
%% Records -> text and HTML
%%====================================================================

text_test() ->
    ?assertEqual(<<"63%">>, lmw_text:battery(63)),
    ?assertEqual(<<"USB">>, lmw_text:battery(101)),
    ?assertEqual(<<"24.14773, 120.67362, 85 m">>,
                 lmw_text:place(#place{latitude = 24.1477326, longitude = 120.6736222, altitude = 85})),
    ?assertEqual(<<"24.00000, 120.00000">>, lmw_text:place(#place{latitude = 24, longitude = 120})),
    ?assertEqual([<<"never">>, <<"4 s ago">>, <<"2 min ago">>, <<"3 h ago">>, <<"2 days ago">>, <<"0 s ago">>],
                 [lmw_text:ago(Then, ?NOW)
                  || Then <- [undefined, ?NOW - 4, ?NOW - 130, ?NOW - 11000, ?NOW - 180000, ?NOW + 5]]).

view() ->
    #view{now = ?NOW,
          server = #server{broker = up, lora_mesh = up},
          bridges = [#bridge{id = <<"hill">>, connected = false},
                     #bridge{id = <<"home">>, connected = true}],
          nodes = [#node{id = <<"!0d0d0d0d">>,
                         name = <<"Tracker">>,
                         battery = 63,
                         place = #place{latitude = 24.1477326, longitude = 120.6736222, altitude = 85},
                         last_heard = ?NOW - 4,
                         heard_by = [#heard{bridge = <<"hill">>, snr = 6.0},
                                     #heard{bridge = <<"home">>}]},
                   #node{id = <<"!1">>}]}.

html(Ehtml) ->
    unicode:characters_to_binary(yaws_api:ehtml_expand(Ehtml)).

has(Html, Text) ->
    binary:match(Html, unicode:characters_to_binary(Text)) =/= nomatch.

live_test() ->
    Html = html(lmw_page:live(view())),
    [?assert(has(Html, Text))
     || Text <- ["<b>Tracker</b>", "63%", "24.14773, 120.67362, 85 m", "4 s ago", "hill 6.0 dB",
                 "<b>!1</b>", "never", "bridge hill: no radio", "light up\">bridge home"]].

%% the map's list: only nodes with a position, and what map.js needs
places_test() ->
    View = view(),
    Html = html(lmw_page:live(View)),
    ?assert(has(Html, "<li data-id=\"!0d0d0d0d\" data-lat=\"24.147733\" data-lon=\"120.673622\">Tracker</li>")),
    ?assertNot(has(Html, "data-id=\"!1\"")),
    Wicked = #node{id = <<"\"><script>">>, name = <<"<b>x">>, place = #place{latitude = 1, longitude = 2}},
    [?assert(has(html(M:live(View#view{nodes = [Wicked]})),
                 "data-id=\"&quot;&gt;&lt;script&gt;\" data-lat=\"1.000000\" data-lon=\"2.000000\">&lt;b&gt;x<"))
     || M <- [lmw_page, lmwl_page]].

%% Erlang and LFE give the same ehtml, in every state
twins_test() ->
    View = view(),
    [?assertEqual(lmw_page:live(V), lmwl_page:live(V))
     || V <- [View,
              View#view{nodes = [], bridges = []}
              | [View#view{server = #server{broker = Broker, lora_mesh = LoraMesh}}
                 || Broker <- [up, down], LoraMesh <- [up, down, unknown]]]],
    ?assert(has(html(lmwl_page:page(View, "1")), "written in LFE")).

%% an open tab reloads when the page's code has changed, and only then
update_test() ->
    [begin
         ?assertEqual(32, length(M:version())),
         ?assertEqual({ehtml, []}, M:update(M:version(), M:version())),
         ?assertEqual([{header, {"HX-Refresh", "true"}}, {ehtml, []}], M:update("old", M:version()))
     end
     || M <- [lmw_page, lmwl_page]].

%% lora_mesh has stopped: an old "connected" must not look like news
stopped_test() ->
    View = view(),
    Html = html(lmw_page:live(View#view{server = #server{broker = up, lora_mesh = down}})),
    ?assert(has(Html, "lora_mesh: stopped")),
    ?assert(has(Html, "light unknown\">bridge home")).

%% a radio with a wicked name
escape_test() ->
    View = #view{now = ?NOW,
                 server = #server{},
                 nodes = [#node{id = <<"<i>">>, name = <<"<script>alert(1)</script>">>,
                                heard_by = [#heard{bridge = <<"<u>">>, snr = 1.0}]},
                          #node{id = <<"!2">>, name = <<"學校"/utf8>>}]},
    [begin
         Html = html(M:live(View)),
         [?assertNot(has(Html, Bad)) || Bad <- ["<script", "<i>", "<u>"]],
         ?assert(has(Html, "&lt;script&gt;")),
         ?assertNotEqual(nomatch, binary:match(iolist_to_binary(yaws_api:ehtml_expand(M:live(View))),
                                               <<"學校"/utf8>>))
     end
     || M <- [lmw_page, lmwl_page]].

%%====================================================================
%% Yaws
%%====================================================================

yaws_test_() ->
    {timeout, 30,
     fun() ->
             {ok, _} = application:ensure_all_started(inets),
             ok = lmw_store:new(),
             ok = lmw_store:put(#node{id = <<"!0c0c0c0c">>, name = <<"學校"/utf8>>}),
             Port = free_port(),
             LogDir = filename:join("/tmp", "lmw_test_" ++ integer_to_list(Port)),
             ok = lmw_app:start_yaws({127,0,0,1}, Port, LogDir),
             Get = fun(Path) ->
                           Url = "http://localhost:" ++ integer_to_list(Port) ++ Path,
                           {ok, {{_, Status, _}, Headers, Body}} =
                               httpc:request(get, {Url, []}, [], [{body_format, binary}]),
                           {Status, Body, proplists:get_value("hx-refresh", Headers)}
                   end,
             try
                 [begin
                      {200, Html, undefined} = Get(Path),
                      ?assertNotEqual(nomatch, binary:match(Html, <<"學校"/utf8>>))
                  end
                  || Path <- ["/", "/live.yaws", "/lfe/", "/lfe/live.yaws"]],
                 ?assertMatch({200, <<"<!DOCTYPE html>", _/binary>>, _}, Get("/")),
                 ?assertMatch({200, <<"var htmx", _/binary>>, _}, Get("/static/htmx.min.js")),
                 [?assertMatch({200, _, _}, Get("/static/" ++ File))
                  || File <- ["lora_mesh_web.css", "leaflet.css", "leaflet.js", "map.js"]],
                 ?assertMatch({200, _, undefined}, Get("/version.yaws?v=" ++ lmw_page:version())),
                 ?assertMatch({200, _, "true"}, Get("/version.yaws?v=old")),
                 ?assertMatch({200, _, undefined}, Get("/lfe/version.yaws?v=" ++ lmwl_page:version())),
                 ?assertMatch({200, _, "true"}, Get("/lfe/version.yaws")),
                 ?assertMatch({404, _, _}, Get("/nothing"))
             after
                 application:stop(yaws),
                 file:del_dir_r(LogDir)
             end
     end}.

free_port() ->
    {ok, Socket} = gen_tcp:listen(0, [{ip, {127,0,0,1}}]),
    {ok, Port} = inet:port(Socket),
    ok = gen_tcp:close(Socket),
    Port.
