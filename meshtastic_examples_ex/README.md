# meshtastic_examples_ex

> **Status: not tested against lora_mesh yet.** GitHub Actions builds this project and runs its
> tests on every push (the "Elixir examples" check). Running the examples against lora_mesh's
> demo has not been done yet; this line goes away when it has.

Elixir twins of some of the examples in [`../meshtastic_examples`](../meshtastic_examples), with
**lora_mesh as the backend**. Each one is a 1:1 copy of its Erlang version (`mte_*.erl`) and LFE
version (`mtl_*.lfe`): same structure, same names, same output. Read the Elixir version first if
you come from Ruby, then compare it with the Erlang one.

```
radio(s) ── lora_mesh ── your MQTT broker ── mtx (these examples)
```

| Example | Elixir | Erlang | LFE | Like the Python example |
|---|---|---|---|---|
| `messages` | `lib/meshtastic_ex/messages.ex` | `mte_messages.erl` | `mtl_messages.lfe` | print-messages.py, get-all-messages.py |
| `myinfo` | `lib/meshtastic_ex/myinfo.ex` | `mte_myinfo.erl` | `mtl_myinfo.lfe` | print-myNodeInfo |
| `packets` | `lib/meshtastic_ex/packets.ex` | `mte_packets.erl` | `mtl_packets.lfe` | print-packets*.py |

`lib/meshtastic_ex/client.ex` is the Elixir port of the parts of `mtc.erl` these examples use.

## Build

Needs Elixir 1.20 on Erlang/OTP 27 (the examples use OTP 27's `json` module), and lora_mesh 0.4.

```bash
cd meshtastic_examples_ex
mix deps.get
mix escript.build      # -> ./mtx, one file
./mtx                  # list of examples
```

With asdf, a `.tool-versions` in this folder or above could say for example:

```
erlang 27.3.4
elixir 1.20.3-otp-27
```

## Try it against lora_mesh's demo

Start the demo (in `../lora_mesh`: `rebar3 as test shell --start-clean`, then
`lora_mesh_demo_meshtastic:start().`), then compare each example with its Erlang twin:

```bash
./mtx myinfo                 # the same output as: mte myinfo
./mtx messages --seconds 30
./mtx packets                # Ctrl-C ends
./mtx packets --counts
```

Options: `--host H --port N --prefix P` (default `localhost:1883`, `mesh`), `--username U
--password W`, `--bridge ID`, `--seconds S`, `--all`, `--json`, `--raw`, `--log FILE`, `--counts`.

`--raw` prints the decoded packet the way Erlang prints a map, so its output matches `mte packets
--raw`. In `iex -S mix` you can look at the same map in Elixir syntax.

## Tests

```bash
mix test
```

They need no broker: topic decoding, finding a node by name, value formatting, JSON, counting,
and the command-line options.

## Licence

GPL-3.0, like `../meshtastic_examples`, since these are ports of the same Python examples.
