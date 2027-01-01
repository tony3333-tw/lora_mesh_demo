# Roadmap

Where lora_mesh_demo is going, one tagged version at a time. What each released version changed
is in [CHANGELOG.md](CHANGELOG.md); how to try it is in [docs/](docs/). The plan as a picture:
[docs/diagrams/roadmap.mmd](docs/diagrams/roadmap.mmd).

## Rules

- **v0.4.x adds features; it does not restructure.** The split into separate apps waits for v0.5.
- **New Meshtastic-only code goes in Meshtastic modules**, not in the router, the registry or the
  MQTT connector, so the v0.5 split stays easy.
- **Requests reach bridges through pg, and answers come back the same way**, so they work across
  two Erlang VMs.
- **lora_mesh's own version follows the tag that changes it** (v0.3.1 only added examples, so the
  next lora_mesh was 0.3.2).
- **Each version is tested before it is tagged**: by GitHub Actions on every push, on a Raspberry
  Pi 4 for lora_mesh's tests, and by hand against the demo for new examples. A tag that people use
  is never moved; a problem in a tagged version is fixed in the next one.

## Released

| Version | Content |
|---|---|
| v0.3 | lora_mesh 0.3: MeshCore bridge |
| v0.3.1 | `lora_mesh_examples/` (`lme`) |
| v0.3.2 | repeater paths (MeshCore), last relay (Meshtastic), routes |
| v0.3.3 | `meshtastic_examples` 0.1.0: 24 examples straight to a radio; `mte fake-radio` |
| v0.3.4 | `meshtastic_examples` 0.2.0: 10 examples as MQTT clients of lora_mesh |
| v0.4.0 | lora_mesh 0.4.0: `mesh/packet`, `mesh/bridge/<id>/info` and `/status`, `mesh/status`, `show_secrets`; `meshtastic_examples` 0.3.0: 16 examples |
| v0.4.1 | lora_mesh test fix for slow machines (`wait_node/2`) |
| v0.4.2 | `meshtastic_examples_ex/`: Elixir twins of `messages`, `myinfo`, `packets` (`mtx`); GitHub Actions for Elixir, Erlang and LFE; guides in `docs/` |
| v0.4.3 | lora_mesh 0.4.3: requests, `mesh/req` → `mesh/resp/<ref>`, through pg; `meshtastic_examples` 0.4.0: `traceroute`, `request`, `send`, `foxhunt`, and the ACK for `dm` (20 examples) |

## Next

### v0.4.4: admin, off unless lora_mesh's config turns it on (lora_mesh 0.4.4)

- admin through `mesh/req`: `save-channel`, `admin-keys`, `set-url`
- settings examples only against fake radios

## Small fixes, not yet given a version

Examples and tools

- `lme` crashes with an `erl_crash.dump` when the broker closes the connection: exit with a clear
  message instead, as `mte` does
- `mte messages --from`: show the sender
- an `mte` bridges view: `bridges` and the best SNR per message
- `packets --seconds S` for `mte` and `mtx`, as `messages` has, so a run can stop by itself
- more Elixir twins, in the order the team asks for them (the v0.4.3 examples too)
- the Python client: requests (`mesh/req`) and the 0.4.0 topics; it reads only `mesh/rx` and
  `mesh/node` today

lora_mesh

- at a clean stop, publish `connected:false` for each bridge, so retained bridge statuses do not
  go stale
- a default MQTT client id that includes the node name, so two lora_mesh on one broker cannot
  silently kick each other off
- the MeshCore tests: clean up with eunit fixtures, so one failing test cannot break the rest

Dependencies and checks

- revisit the pinned gun 2.1.0 and cowlib 2.13.0 (Mix reports security advisories for both): see
  whether newer versions now work with rebar3 in all three projects
- GitHub Actions for `lora_mesh_examples/` (Erlang and LFE) and `lora_mesh_client/` (Python,
  `pytest`)

## Later: v0.5.x

- split lora_mesh into apps: core, MeshCore, Meshtastic, which also separates the GPL and MIT parts
- test clustering on two Erlang VMs
