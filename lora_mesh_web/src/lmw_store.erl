%%% What we know now, in three ETS tables of records. lmw_mqtt writes,
%%% the pages read. No process: just functions on the tables.
-module(lmw_store).

-export([new/0,
         put/1,
         delete/2,
         clear/0,
         view/0]).

-include("lora_mesh_web.hrl").

-define(NODES, lmw_nodes).
-define(BRIDGES, lmw_bridges).
-define(SERVER, lmw_server).

new() ->
    Options = [named_table, public, {read_concurrency, true}],
    ?NODES = ets:new(?NODES, [{keypos, #node.id} | Options]),
    ?BRIDGES = ets:new(?BRIDGES, [{keypos, #bridge.id} | Options]),
    ?SERVER = ets:new(?SERVER, [{keypos, #server.id} | Options]),
    put(#server{}).

%% The record says which table it belongs to
put(#node{} = Node) ->
    insert(?NODES, Node);
put(#bridge{} = Bridge) ->
    insert(?BRIDGES, Bridge);
put(#server{} = Server) ->
    insert(?SERVER, Server).

insert(Table, Record) ->
    true = ets:insert(Table, Record),
    ok.

delete(node, Id) ->
    true = ets:delete(?NODES, Id),
    ok;
delete(bridge, Id) ->
    true = ets:delete(?BRIDGES, Id),
    ok.

%% Forget nodes and bridges: the broker tells us all of them again when
%% we connect (retained messages)
clear() ->
    true = ets:delete_all_objects(?NODES),
    true = ets:delete_all_objects(?BRIDGES),
    ok.

%% Everything a page needs, nodes and bridges sorted
view() ->
    [Server] = ets:lookup(?SERVER, server),
    #view{now = erlang:system_time(second),
          server = Server,
          bridges = lists:keysort(#bridge.id, ets:tab2list(?BRIDGES)),
          nodes = sort_by_name(ets:tab2list(?NODES))}.

sort_by_name(Nodes) ->
    Keyed = [{string:casefold(lmw_text:name(Node)), Node} || Node <- Nodes],
    [Node || {_Name, Node} <- lists:sort(Keyed)].
