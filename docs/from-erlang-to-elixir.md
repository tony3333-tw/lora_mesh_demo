# From Erlang to Elixir: what building lora\_mesh with Claude taught us

December 2026

## The story

lora\_mesh is an Erlang bridge between LoRa mesh radios (Meshtastic and MeshCore) and MQTT. Radios hear packets; lora\_mesh merges the copies its gateways hear, keeps a registry of nodes, and publishes everything on topics like `mesh/rx`, `mesh/packet` and `mesh/status`. Any MQTT client can then read the mesh or send into it.

It was built together with Claude over a few months, version by version: v0.3 added MeshCore, v0.3.3 and v0.3.4 ported the Python Meshtastic examples to Erlang and LFE, v0.4.0 added new topics, and v0.4.1 fixed tests that failed only on a Raspberry Pi. All of it runs without radios, on a demo with fake boards, so anyone can try it on a laptop.

The next step is for you: Elixir versions of the examples, so teammates coming from Ruby can read the code in a syntax they know, and learn OTP from it.

## Five things we learned from working with Claude

The way of working ended up feeling a lot like OTP. These five habits made the difference.

1. **One small step, then wait.** Claude gives one step and says what output to expect. You run it, paste the output back, and Claude checks it. Like a process waiting in `receive`, a pause of a minute or a month loses nothing.
2. **Say what you expect before you run it.** “Expect `71 tests, 0 failures`” turns every run into a check. When the Pi showed 10 failures instead, the expectation made it obvious something was off, and the log showed it was one timing race plus nine failures caused by it.
3. **Let it crash, then restart from a known good state.** When an old v0.3.4 shell and the new lora\_mesh fought over one MQTT client id, or an old experiment was left in a folder, we did not patch around it. We read the failure, went back to a tagged version, and fixed the cause.
4. **Keep state outside the session.** Git tags and a short handoff file hold everything needed to continue, like the state passed to the next loop. A new chat starts from that state, not from memory.
5. **Be honest about what is not tested.** Claude says plainly when it cannot run something, for example the Elixir code, since its workspace has no Elixir. So the Elixir README said “not tested against lora\_mesh yet” until the examples had been run by hand next to their Erlang twins, and GitHub Actions builds and tests the code on every push. A green check is something you can trust.

## One example, three languages

Every example exists as twins: same structure, same names, same output. Here is the heart of `myinfo`, which prints each gateway’s own radio: find the node record that belongs to the bridge, add the radio’s `my_info`, print it as JSON.

Erlang (`mte_myinfo.erl`):

```erlang
print_bridge(#{<<"bridge">> := Bridge, <<"my_id">> := MyId} = B, Nodes) ->
    Node = case mtc:find(Nodes, MyId) of
               {ok, N} -> N;
               error -> #{<<"id">> => MyId}
           end,
    io:format("~ts:~n~ts~n",
              [Bridge, mtc:json(Node#{<<"my_info">> => maps:get(<<"my_info">>, B, #{})})]).
```

LFE (`mtl_myinfo.lfe`):

```lisp
(defun print-bridge (b nodes)
  (let* ((my-id (maps:get #"my_id" b))
         (node (case (mtc:find nodes my-id)
                 ((tuple 'ok n) n)
                 ('error (map #"id" my-id)))))
    (io:format "~ts:~n~ts~n"
               (list (maps:get #"bridge" b)
                     (mtc:json (maps:put #"my_info"
                                         (maps:get #"my_info" b (map))
                                         node))))))
```

Elixir (`myinfo.ex`):

```elixir
defp print_bridge(%{"bridge" => bridge, "my_id" => my_id} = b, nodes) do
  node =
    case Client.find(nodes, my_id) do
      {:ok, n} -> n
      :error -> %{"id" => my_id}
    end

  node = Map.put(node, "my_info", Map.get(b, "my_info", %{}))
  IO.write([bridge, ":\n", Client.json(node), "\n"])
end
```

The pattern match on the map, the `case` on `{:ok, n}` or `:error`, and the default for a missing key are the same idea in all three. If you know the Elixir one, you can already read the other two.

## Try it

You need Elixir 1.20 on Erlang/OTP 27, an MQTT broker (mosquitto) on your machine, and rebar3 for the demo.

1. Clone [tony3333-tw/lora\_mesh\_demo](https://github.com/tony3333-tw/lora_mesh_demo).
2. Start the demo in one terminal: in `lora_mesh/`, run `rebar3 as test shell --start-clean`, then `lora_mesh_demo_meshtastic:start().` Fake radios start talking at once.
3. In another terminal, build the Elixir examples: in `meshtastic_examples_ex/`, run `mix deps.get` and `mix escript.build`.
4. Run them: `./mtx myinfo`, `./mtx messages --seconds 30`, `./mtx packets` (Ctrl-C ends it).
5. Compare with the Erlang twin, built with `rebar3 escriptize` in `meshtastic_examples/`: `mte myinfo` should print exactly the same.

Then open the three versions of one example next to each other and read them line by line. The exercises in `docs/` walk through the rest of the demo: status topics, every packet decoded, and a crash and restart.

Found a difference between `mtx` and `mte`, or a step that did not work? That is exactly the feedback the Elixir examples need: open an issue or tell us at the next meetup.

## How GitHub checks the code for us

Nobody wants to trust code that was never run. So every push lets GitHub build and test the Elixir examples on its own servers, and shows the result as a green check or a red cross. Your own machine is not involved.

**Where the instructions live.** GitHub Actions reads YAML files in `.github/workflows/` at the top of the repository. Ours is `.github/workflows/elixir.yml`. It says, in plain words:

```yaml
on:
  push:
    paths:
      - "meshtastic_examples_ex/**"        # run only when the Elixir code changes
jobs:
  test:
    runs-on: ubuntu-latest                  # a fresh Linux machine at GitHub
    defaults:
      run:
        working-directory: meshtastic_examples_ex
    steps:
      - uses: actions/checkout@v4           # get the code
      - uses: erlef/setup-beam@v1           # install Erlang/OTP 27, Elixir 1.20, rebar3
        with:
          otp-version: "27"
          elixir-version: "1.20"
          rebar3-version: "3.24"
      - run: mix local.hex --force          # nobody is there to answer Mix's questions
      - run: mix local.rebar --force
      - run: mix deps.get                   # fetch emqtt and its dependencies
      - run: mix compile --warnings-as-errors
      - run: mix test
      - run: mix escript.build              # build ./mtx
      - run: ./mtx                          # and check that it starts
```

Each `run:` line is a command you could type yourself. If any of them fails, the run stops there and turns red.

**Where to see the result.**

1. On the repository’s page, open the **Actions** tab. Each push has a run called “Elixir examples”, with a yellow dot while it runs, then a green check or a red cross.
2. The same mark shows next to the commit in the commit list, on every branch.
3. For a red cross, click the run, then the job “Elixir 1.20 / OTP 27”. The step that failed is opened, with its error messages. Those lines are what you paste to Claude (or to a teammate) to get it fixed.

**What a green check proves, and what it does not.** It proves the project builds with Elixir 1.20 on OTP 27, without warnings, and that its tests pass. It does not run the examples against lora\_mesh, since GitHub has no MQTT broker or demo running, and it runs on a fast server, not a Raspberry Pi. That part stays a hand check: run `mtx` next to `mte` against the demo once before a version is tagged.

**The same for Erlang and LFE:** `.github/workflows/erlang.yml` runs `rebar3 eunit` for lora\_mesh, and `rebar3 eunit` plus `rebar3 escriptize` for the examples, which compiles every LFE file too. All three languages are checked on every push.

## Where it stands

The Elixir examples are released as v0.4.2: GitHub Actions builds and tests them, and `myinfo`, `messages` and `packets` were run against the demo next to their Erlang twins and printed the same output.

| Version | Content | Status |
| --- | --- | --- |
| v0.4.1 | lora\_mesh 0.4.0 with the test fix; Erlang and LFE examples; exercises in `docs/` | released, tested on a Raspberry Pi 4 |
| v0.4.2 | Elixir twins of `messages`, `myinfo`, `packets`; GitHub Actions checks for Elixir, Erlang and LFE | released, checked by GitHub and tried by hand against the demo |
| v0.4.3 | requests through lora\_mesh: `traceroute`, `request`, `send`, `foxhunt`, the ACK for direct messages | released, in Erlang and LFE |
| v0.4.4 | admin, off unless the config turns it on | planned |

More Elixir twins follow if the team finds them useful. Tell us which examples you would like to read in Elixir first.
