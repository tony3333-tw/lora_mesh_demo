%%% Values as text for the page, used by both languages. Every function
%%% gives a UTF-8 binary that is safe to put into HTML.
%%%
%%% Names come from radios, so a name can be anything, also
%%% <script>...</script>. Yaws's ehtml does not change text: esc/1 does.
-module(lmw_text).

-export([name/1,
         esc/1,
         battery/1,
         place/1,
         degrees/1,
         ago/2,
         heard/1,
         clock/1]).

-include("lora_mesh_web.hrl").

-define(NOTHING, <<"–"/utf8>>).

%% as it is, for sorting; use esc/1 for the page
name(#node{name = undefined, id = Id}) ->
    Id;
name(#node{name = <<>>, id = Id}) ->
    Id;
name(#node{name = Name}) ->
    Name.

esc(Text) when is_binary(Text) ->
    yaws_api:htmlize(Text).

%% Meshtastic says 101 for a node on USB power
battery(undefined) ->
    ?NOTHING;
battery(Percent) when Percent > 100 ->
    <<"USB">>;
battery(Percent) ->
    format("~b%", [round(Percent)]).

place(undefined) ->
    ?NOTHING;
place(#place{latitude = Lat, longitude = Lon, altitude = undefined}) ->
    format("~.5f, ~.5f", [float(Lat), float(Lon)]);
place(#place{altitude = Alt} = Place) ->
    format("~ts, ~b m", [place(Place#place{altitude = undefined}), round(Alt)]).

%% for the map: 6 decimals are 10 cm
degrees(Degrees) ->
    format("~.6f", [float(Degrees)]).

ago(undefined, _Now) ->
    <<"never">>;
ago(Then, Now) when Now - Then < 60 ->
    format("~b s ago", [max(0, Now - Then)]);
ago(Then, Now) when Now - Then < 3600 ->
    format("~b min ago", [(Now - Then) div 60]);
ago(Then, Now) when Now - Then < 86400 ->
    format("~b h ago", [(Now - Then) div 3600]);
ago(Then, Now) ->
    format("~b days ago", [(Now - Then) div 86400]).

%% "home 4.8 dB"
heard(#heard{bridge = Bridge, snr = undefined}) ->
    esc(Bridge);
heard(#heard{bridge = Bridge, snr = Snr}) ->
    format("~ts ~.1f dB", [esc(Bridge), float(Snr)]).

clock(UnixTime) ->
    {_Date, {H, M, S}} = calendar:system_time_to_local_time(UnixTime, second),
    format("~2..0b:~2..0b:~2..0b", [H, M, S]).

format(Format, Args) ->
    unicode:characters_to_binary(io_lib:format(Format, Args)).
