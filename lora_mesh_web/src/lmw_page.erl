%%% The page as Yaws ehtml terms, in Erlang. lmwl_page.lfe is the same
%%% page in LFE.
%%%
%%% The .yaws pages in priv/www are one call each:
%%%   index.yaws      page/2      the whole page
%%%   live.yaws       live/1      only what changes: htmx asks for it
%%%                               every 2 s and puts it into #live
%%%   version.yaws    update/2    has the page's code changed?
%%%
%%% Everything here is a function from records to ehtml, so it can be
%%% tried in the shell without a browser:
%%%   lmw_page:live(lmw_store:view()).
%%%
%%% Yaws does not escape text in ehtml, so every value that comes from
%%% the mesh goes through lmw_text.
-module(lmw_page).

-export([page/2,
         live/1,
         version/0,
         update/2]).

-include("lora_mesh_web.hrl").

%% index.yaws. Version is version/0 when this page was made.
page(View, Version) ->
    {html, [{lang, "en"}],
     [{head, [],
       [{meta, [{charset, "utf-8"}]},
        {meta, [{name, "viewport"}, {content, "width=device-width, initial-scale=1"}]},
        {title, [], "lora_mesh"},
        {link, [{rel, "stylesheet"}, {href, "/static/leaflet.css"}]},
        {link, [{rel, "stylesheet"}, {href, "/static/lora_mesh_web.css"}]},
        {script, [{src, "/static/htmx.min.js"}], []},
        {script, [{src, "/static/leaflet.js"}], []},
        {script, [{src, "/static/map.js"}, defer], []}]},
      {body, [],
       [{header, [],
         {h1, [], "lora_mesh"}},
        update_check(Version),
        {'div', [{id, "map"}], []},
        {main, [{id, "live"},
                {'hx-get', "/live.yaws"},
                {'hx-trigger', "every 2s"}],
         live(View)},
        {footer, [],
         ["This page is written in Erlang. ",
          {a, [{href, "/lfe/"}], "The same page in LFE"}]}]}]}.

%% every 30 s: is this page still the running version?
update_check(Version) ->
    {'div', [{'hx-get', "/version.yaws?v=" ++ Version},
             {'hx-trigger', "every 30s"}],
     []}.

%% live.yaws: the lights, the places for the map, and the table
live(#view{now = Now, server = Server, bridges = Bridges, nodes = Nodes}) ->
    [{section, [{class, "status"}],
      [broker(Server),
       lora_mesh(Server),
       [bridge(Bridge, Server) || Bridge <- Bridges],
       {span, [{class, "clock"}], lmw_text:clock(Now)}]},
     places(Nodes),
     {table, [],
      [{thead, [],
        {tr, [],
         [{th, [], Title} || Title <- ["Node", "Battery", "Position", "Last heard", "Heard by"]]}},
       {tbody, [],
        rows(Nodes, Now)}]}].

%%====================================================================
%% Keeping an open tab current
%%====================================================================

%% This module's MD5: it changes when the module is rebuilt with a change
version() ->
    binary_to_list(binary:encode_hex(?MODULE:module_info(md5), lowercase)).

%% version.yaws: the answer to a tab whose page is version Old
update(Version, Version) ->
    {ehtml, []};
update(_Old, _New) ->
    [{header, {"HX-Refresh", "true"}},
     {ehtml, []}].

%%====================================================================
%% Status
%%====================================================================

broker(#server{broker = up}) ->
    light("up", "MQTT broker");
broker(#server{broker = down}) ->
    light("down", "MQTT broker: no connection").

lora_mesh(#server{broker = down}) ->
    light("unknown", "lora_mesh: not known");
lora_mesh(#server{lora_mesh = up}) ->
    light("up", "lora_mesh");
lora_mesh(#server{lora_mesh = down}) ->
    light("down", "lora_mesh: stopped");
lora_mesh(#server{lora_mesh = unknown}) ->
    light("unknown", "lora_mesh: not known").

%% A bridge's status stays on the broker when lora_mesh stops, so it only
%% counts while lora_mesh is up
bridge(#bridge{id = Id, connected = Connected}, #server{broker = up, lora_mesh = up}) ->
    case Connected of
        true ->
            light("up", ["bridge ", lmw_text:esc(Id)]);
        false ->
            light("down", ["bridge ", lmw_text:esc(Id), ": no radio"])
    end;
bridge(#bridge{id = Id}, _Server) ->
    light("unknown", ["bridge ", lmw_text:esc(Id)]).

light(Class, Text) ->
    {span, [{class, ["light ", Class]}], Text}.

%%====================================================================
%% The map
%%====================================================================

%% A hidden list of the nodes that have a position; map.js makes the
%% pins on the map the same as this list
places(Nodes) ->
    {ul, [{id, "places"}, hidden],
     [place(Node, Place) || #node{place = #place{} = Place} = Node <- Nodes]}.

place(#node{id = Id} = Node, #place{latitude = Lat, longitude = Lon}) ->
    {li, [{'data-id', lmw_text:esc(Id)},
          {'data-lat', lmw_text:degrees(Lat)},
          {'data-lon', lmw_text:degrees(Lon)}],
     lmw_text:esc(lmw_text:name(Node))}.

%%====================================================================
%% Nodes
%%====================================================================

rows([], _Now) ->
    {tr, [],
     {td, [{colspan, 5}], "No nodes yet."}};
rows(Nodes, Now) ->
    [row(Node, Now) || Node <- Nodes].

row(#node{id = Id, battery = Battery, place = Place, last_heard = LastHeard, heard_by = HeardBy} = Node,
    Now) ->
    {tr, [],
     [{td, [],
       [{b, [], lmw_text:esc(lmw_text:name(Node))},
        " ",
        {small, [], lmw_text:esc(Id)}]},
      {td, [], lmw_text:battery(Battery)},
      {td, [], lmw_text:place(Place)},
      {td, [], lmw_text:ago(LastHeard, Now)},
      {td, [],
       [{span, [{class, "heard"}], lmw_text:heard(Heard)} || Heard <- HeardBy]}]}.
