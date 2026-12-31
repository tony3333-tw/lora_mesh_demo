%%
%% Trace the route to a node, like send-traceroute-simple.py and
%% print-traceroute.py: every node on the way adds itself (and the SNR
%% it heard the request at), and the answer comes back the same way.
%%
%%   mte traceroute -d School
%%   mte traceroute -d '!0c0c0c0c' --hop-limit 5 --timeout 120
%%
%% The output is the Python library's (onResponseTraceRoute):
%%
%%   Route traced towards destination:
%%   Home gw --> Hill top (9.5dB) --> School (-3.5dB)
%%   Route traced back to us:
%%   School --> Hill top (-3.0dB) --> Home gw (10.25dB)
%%
%% Needs lora_mesh 0.4.3. A radio sends one traceroute per 30 s: a second
%% one too soon gets RATE_LIMIT_EXCEEDED.
%%
-module(mte_traceroute).

-export([run/1]).
-export([lines/2]).

run(Opts) ->
    C = mtc:connect(Opts),
    Names = mtc:names(mtc:nodes(C, Opts)),
    Dest = mtc:dest(C, Opts),
    HopLimit = maps:get(hop_limit, Opts, 3),
    io:format("Sending traceroute request to ~ts (hop limit ~p), this can take a while...~n",
              [mtc:name(Names, Dest), HopLimit]),
    %% there and back over several nodes takes longer than an ACK
    case mtc:request(C, <<"traceroute">>, #{}, maps:merge(#{timeout => 60}, Opts#{to => Dest})) of
        {ok, Answer} -> io:format("~ts", [lines(Answer, Names)]);
        {error, Reason} -> io:format("Traceroute failed: ~ts~n", [Reason]);
        no_answer -> io:format("No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")
    end,
    mtc:disconnect(C).

%% The answer as text. "back" is empty when the radios did not record it.
lines(#{<<"my_id">> := Me, <<"from">> := Dest, <<"towards">> := Towards, <<"back">> := Back}, Names) ->
    ["Route traced towards destination:\n",
     route(Me, Towards, Names)
     | case Back of
           [] -> [];
           _ -> ["Route traced back to us:\n",
                 route(Dest, Back, Names)]
       end].

route(First, Hops, Names) ->
    [mtc:name(Names, First),
     [[" --> ", name(Id, Names), " (", snr(Snr), "dB)"]
      || #{<<"id">> := Id, <<"snr">> := Snr} <- Hops],
     "\n"].

%% null: a node passed it on without saying who it is
name(null, _Names) -> <<"Unknown">>;
name(Id, Names) -> mtc:name(Names, Id).

snr(null) -> <<"?">>;
snr(Snr) -> mtc:show(Snr).
