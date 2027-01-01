%%
%% Fox hunt: somebody hides a radio (the fox), and you walk around with
%% yours to find it. This keeps asking the fox for its telemetry and
%% shows how strong each answer is, like foxhunt.py and
%% test-rssi-snr.py: the nearer, the stronger.
%%
%%   mte foxhunt -d Tracker
%%   mte foxhunt -d '!0d0d0d0d' --every 20 --seconds 600
%%
%% It asks every --every seconds (15), for --seconds S or until Ctrl-C.
%% Not more often than every 11: a radio sends one telemetry request per
%% 10 seconds (the Python examples ask again at once).
%%
%% "direct" means we heard the fox itself. After a hop the strength is
%% that of the node that repeated the answer, so it does not show the way
%% to the fox.
%%
%% Needs lora_mesh 0.4.3.
%%
-module(mte_foxhunt).

-export([run/1]).
-export([every/1]).
-export([line/2]).

-define(EVERY_S, 15).
-define(EVERY_MIN_S, 11).

run(Opts) ->
    Every = every(Opts),
    C = mtc:connect(Opts),
    Names = mtc:names(mtc:nodes(C, Opts)),
    Fox = mtc:dest(C, Opts),
    Name = mtc:name(Names, Fox),
    io:format("Hunting ~ts, asking every ~p seconds. Ctrl-C ends.~n", [Name, Every]),
    End = case maps:find(seconds, Opts) of
              {ok, S} -> mtc:deadline(S * 1000);
              error -> infinity
          end,
    %% stop waiting for one answer before it is time for the next question
    hunt(C, Opts#{to => Fox, timeout => Every - 1}, Name, Every, End),
    mtc:disconnect(C).

hunt(C, Opts, Name, Every, End) ->
    Next = mtc:deadline(Every * 1000),
    Result = mtc:request(C, <<"request">>, #{<<"what">> => <<"telemetry">>}, Opts),
    io:format("~ts~n", [line(Result, Name)]),
    case mtc:left(End) of
        0 ->
            ok;
        Left ->
            rest(C, mtc:deadline(min(Left, mtc:left(Next)))),
            case mtc:left(End) of
                0 -> ok;
                _ -> hunt(C, Opts, Name, Every, End)
            end
    end.

%% wait, and throw away what else arrives (node records)
rest(C, Deadline) ->
    case mtc:next(C, mtc:left(Deadline)) of
        timeout -> ok;
        _Other -> rest(C, Deadline)
    end.

every(Opts) ->
    case maps:get(every, Opts, ?EVERY_S) of
        S when S < ?EVERY_MIN_S ->
            io:format("--every ~p is too often for a radio: using ~p~n", [S, ?EVERY_MIN_S]),
            ?EVERY_MIN_S;
        S ->
            min(S, 300)         % lora_mesh waits 300 s at most
    end.

%% One answer as text
line({ok, #{<<"rx_snr">> := Snr, <<"rx_rssi">> := Rssi} = Answer}, Name) ->
    ["SNR: ", mtc:show(Snr), "  RSSI: ", mtc:show(Rssi), "  ",
     case maps:get(<<"hops">>, Answer, null) of
         null -> "hops not known";
         0 -> "direct";
         1 -> ["1 hop: this is the node that repeated it, not ", Name];
         N -> [mtc:show(N), " hops: this is the node that repeated it, not ", Name]
     end];
line({error, <<"no_reply">>}, Name) ->
    [Name, " has the question, but did not answer"];
line({error, Reason}, _Name) ->
    ["No answer: ", Reason];
line(no_answer, _Name) ->
    "No answer from lora_mesh: is it running, and 0.4.3 or newer?".
