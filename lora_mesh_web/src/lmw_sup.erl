%%% One worker: the MQTT client. The supervisor makes the ETS tables, so
%%% they stay when the worker crashes and the page can still be shown.
-module(lmw_sup).
-behaviour(supervisor).

-export([start_link/0,
         init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ok = lmw_store:new(),
    Mqtt = #{id => lmw_mqtt,
             start => {lmw_mqtt, start_link, []}},
    {ok, {#{strategy => one_for_one}, [Mqtt]}}.
