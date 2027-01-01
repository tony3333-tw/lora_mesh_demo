%%% The MQTT client: what lora_mesh publishes goes into lmw_store.
%%%
%%% Nodes and bridges are retained on the broker, so right after we
%%% connect we get all of them. When the connection is lost we try again
%%% every 5 seconds; until then the page shows what we knew, and says
%%% that the broker is gone.
-module(lmw_mqtt).
-behaviour(gen_server).

-export([start_link/0,
         init/1,
         handle_call/3,
         handle_cast/2,
         handle_info/2]).

-include("lora_mesh_web.hrl").

-define(RETRY_MS, 5000).

-record(state, {
    conn = undefined       :: pid() | undefined,
    prefix                 :: binary()}).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    process_flag(trap_exit, true),
    self() ! connect,
    Prefix = unicode:characters_to_binary(env(prefix, "mesh")),
    {ok, #state{prefix = Prefix}}.

handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

handle_cast(_Request, State) ->
    {noreply, State}.

handle_info(connect, State) ->
    {noreply, connect(State)};

handle_info({publish, #{topic := Topic, payload := Payload}}, #state{prefix = Prefix} = State) ->
    Size = byte_size(Prefix),
    case Topic of
        <<Prefix:Size/binary, "/", Rest/binary>> ->
            store(lmw_json:message(binary:split(Rest, <<"/">>, [global]), Payload));
        _ ->
            ok
    end,
    {noreply, State};

handle_info({'EXIT', Conn, Reason}, #state{conn = Conn} = State) ->
    logger:warning("lora_mesh_web: lost the MQTT broker (~p)", [Reason]),
    {noreply, lost(State)};

handle_info(_Other, State) ->
    %% also the 'EXIT' of a connection that never worked
    {noreply, State}.

%%====================================================================
%% Internal
%%====================================================================

connect(#state{prefix = Prefix} = State) ->
    {ok, Conn} = emqtt:start_link(options()),
    case catch emqtt:connect(Conn) of
        {ok, _Properties} ->
            ok = lmw_store:clear(),
            ok = lmw_store:put(#server{broker = up}),
            [{ok, _, _} = emqtt:subscribe(Conn, <<Prefix/binary, Topic/binary>>, 1)
             || Topic <- [<<"/status">>, <<"/bridge/+/status">>, <<"/node/#">>]],
            logger:notice("lora_mesh_web: connected to the MQTT broker"),
            State#state{conn = Conn};
        Error ->
            logger:warning("lora_mesh_web: cannot reach the MQTT broker (~p)", [Error]),
            lost(State)
    end.

lost(State) ->
    ok = lmw_store:put(#server{broker = down}),
    erlang:send_after(?RETRY_MS, self(), connect),
    State#state{conn = undefined}.

store({put, Record}) ->
    lmw_store:put(Record);
store({delete, Kind, Id}) ->
    lmw_store:delete(Kind, Id);
store({lora_mesh, UpOrDown}) ->
    lmw_store:put(#server{broker = up, lora_mesh = UpOrDown});
store(ignore) ->
    ok.

%% A random client id: two pages on one broker do not disturb each other
options() ->
    Id = io_lib:format("lora_mesh_web-~8.16.0b", [rand:uniform(16#ffffffff)]),
    [{host, env(mqtt_host, "localhost")},
     {port, env(mqtt_port, 1883)},
     {clientid, iolist_to_binary(Id)},
     {clean_start, true}]
        ++ [{Option, Value} || {Option, Key} <- [{username, mqtt_username},
                                                 {password, mqtt_password}],
                               (Value = env(Key, undefined)) =/= undefined].

env(Key, Default) ->
    application:get_env(lora_mesh_web, Key, Default).
