%%% What the web page knows, as records. Erlang and LFE share this file:
%%% #node{name = Name} in Erlang is (match-node name name) in LFE.

%% where a node is, in degrees and metres
-record(place, {
    latitude               :: number(),
    longitude              :: number(),
    altitude               :: number() | undefined}).

%% one bridge that heard a node
-record(heard, {
    bridge                 :: binary(),
    at                     :: integer() | undefined,   % Unix time
    snr                    :: number() | undefined}).  % dB

%% a node, from mesh/node/<id>
-record(node, {
    id                     :: binary(),                % <<"!0a0b0c0d">>
    protocol               :: binary() | undefined,    % <<"meshtastic">> | <<"meshcore">>
    name                   :: binary() | undefined,
    battery                :: number() | undefined,    % percent; above 100 = on USB power
    place                  :: #place{} | undefined,
    last_heard             :: integer() | undefined,   % Unix time
    heard_by = []          :: [#heard{}]}).

%% a bridge (one radio of lora_mesh), from mesh/bridge/<id>/status
-record(bridge, {
    id                     :: binary(),                % <<"home">>
    protocol               :: binary() | undefined,
    connected = false      :: boolean()}).

%% the two things everything else depends on
-record(server, {
    id = server            :: server,                  % one record, one key
    broker = down          :: up | down,               % our MQTT connection
    lora_mesh = unknown    :: up | down | unknown}).   % from mesh/status

%% everything a page needs: a page is a function of one #view{}
-record(view, {
    now                    :: integer(),               % Unix time
    server                 :: #server{},
    bridges = []           :: [#bridge{}],
    nodes = []             :: [#node{}]}).
