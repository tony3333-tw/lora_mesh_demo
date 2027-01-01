%%% lora_mesh_web: a web page that shows lora_mesh's nodes.
%%%
%%%   lora_mesh --MQTT--> lmw_mqtt --records--> lmw_store (ETS)
%%%                                                 |
%%%   browser <--HTML--- Yaws <--ehtml--- lmw_page (Erlang)
%%%                     (*.yaws)          lmwl_page (LFE)
%%%
%%% It talks to lora_mesh over MQTT only, so it can run anywhere the
%%% broker can be reached, and lora_mesh does not know about it.
-module(lmw_app).
-behaviour(application).

-export([start/2,
         stop/1,
         start_yaws/3]).

start(_Type, _Args) ->
    {ok, Sup} = lmw_sup:start_link(),
    Listen = env(listen, {127,0,0,1}),
    Port = env(port, 19000),
    LogDir = filename:join(code:priv_dir(lora_mesh_web), "log"),
    ok = start_yaws(Listen, Port, LogDir),
    logger:notice("lora_mesh_web: open http://localhost:~p in a browser", [Port]),
    {ok, Sup}.

stop(_State) ->
    application:stop(yaws).

%% Yaws inside our own Erlang, so there is no yaws.conf: it serves
%% priv/www, where / is the page in Erlang and /lfe/ the page in LFE.
start_yaws(Listen, Port, LogDir) ->
    DocRoot = filename:join(code:priv_dir(lora_mesh_web), "www"),
    ok = filelib:ensure_dir(filename:join(LogDir, "x")),
    Server = [{servername, "localhost"},
              {listen, Listen},
              {port, Port},
              {access_log, false}],
    Global = [{logdir, LogDir}],
    yaws:start_embedded(DocRoot, Server, Global, "lora_mesh_web").

env(Key, Default) ->
    application:get_env(lora_mesh_web, Key, Default).
