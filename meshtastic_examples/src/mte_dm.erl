%%
%% Send one direct message and wait for its ACK, like
%% send-direct-message.py (which sends with wantAck and waits).
%%
%%   mte dm -d "Hill top" -m "Test Message"
%%   mte dm -d '!0a0b0c0d' -m hello --timeout 60 --wait 30
%%
%% lora_mesh waits for the ACK (--timeout S, 30) and tells us; this needs
%% lora_mesh 0.4.3. Then it prints what that node sends back for --wait
%% seconds (10).
%%
-module(mte_dm).

-export([run/1]).

run(Opts) ->
    C = mtc:connect(Opts),
    Nodes = mtc:nodes(C, Opts),
    Dest = mtc:dest(C, Opts),
    Name = mtc:name(mtc:names(Nodes), Dest),
    Text = maps:get(message, Opts, "Test Message"),
    %% listen first, so a fast answer is not missed
    ok = mtc:subscribe(C, rx),
    io:format("Sending \"~ts\" to ~ts, waiting for the ACK...~n", [Text, Name]),
    Fields = #{<<"text">> => unicode:characters_to_binary(Text)},
    case mtc:request(C, <<"text">>, Fields, Opts#{to => Dest}) of
        {ok, #{<<"ack">> := <<"received">>}} ->
            io:format("ACK: ~ts has it~n", [Name]);
        {ok, #{<<"ack">> := <<"relayed">>}} ->
            io:format("Another node passed it on, but no ACK from ~ts: it may have arrived~n", [Name]);
        {error, <<"not_supported">>} ->
            %% a MeshCore node (--all): requests are Meshtastic only
            ok = mtc:send_text(C, Text, Opts#{to => Dest}),
            io:format("Sent, without an ACK (lora_mesh has requests for Meshtastic only)~n");
        {error, Reason} ->
            io:format("No ACK: ~ts~n", [Reason]);
        no_answer ->
            io:format("No answer from lora_mesh: is it running, and 0.4.3 or newer?~n")
    end,
    answers(C, Dest, Name, mtc:deadline(maps:get(wait, Opts, 10) * 1000)),
    mtc:disconnect(C).

answers(C, Dest, Name, Deadline) ->
    case mtc:next(C, mtc:left(Deadline)) of
        {rx, #{<<"from">> := Dest, <<"text">> := Text}} ->
            io:format("~ts: ~ts~n", [Name, Text]),
            answers(C, Dest, Name, Deadline);
        timeout ->
            ok;
        _Other ->
            answers(C, Dest, Name, Deadline)
    end.
