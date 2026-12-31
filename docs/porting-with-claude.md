# Porting a project to Erlang and Elixir with Claude: a team guide

December 2026

## What this guide is for

This guide shows how we take a project written in another language and port it to Erlang and Elixir with Claude, piece by piece, with tests and GitHub checks at every step. You bring the domain knowledge; Claude drafts the code and the tests; GitHub and your own machine prove that it works.

It is based on one real case. The [Meshtastic Python examples](https://github.com/pdxlocations/Meshtastic-Python-Examples) were ported to Erlang and LFE (`mte`, in `meshtastic_examples/`), then three of them to Elixir (`mtx`, in `meshtastic_examples_ex/`), all in [lora\_mesh\_demo](https://github.com/tony3333-tw/lora_mesh_demo). The same way of working fits any domain project: a Python script, a C tool, a vendor sample.

## The workflow at a glance

```mermaid
flowchart LR
    pick["Pick one piece<br/>and what done means"]
    draft["Claude drafts<br/>code + tests"]
    local["Unpack, run tests<br/>on your machine"]
    push["Commit and push<br/>GitHub Desktop"]
    ci{"CI green?"}
    hand["Hand check<br/>next to the original"]
    tag["Tag the version<br/>e.g. v0.4.2"]
    back["Back to Claude drafts:<br/>paste the log or the diff, then fix"]
    pick --> draft --> local --> push --> ci
    ci -- green --> hand
    hand -- same --> tag
    ci -- red --> back
    hand -- differs --> back
    back -.-> draft
```

Your machine, GitHub’s check and the hand check each catch different mistakes; a failure at any of them goes back to Claude with the log or the diff.

## Step by step: porting one piece

Port one small piece at a time: one example, one module, one command. Each step below ends with something you can check.

1. **Pick the piece and say what “done” means.** For example: “print-myNodeInfo in Elixir, printing exactly what `mte myinfo` prints.” A clear target makes every later check simple.
2. **Give Claude the original and the context.** Attach or point to the source in the original language, the matching Erlang version if one exists, and your project’s rules (records or maps, code style, which library for MQTT). Claude reads before it writes.
3. **Claude drafts the code and its tests together.** The port keeps the original’s structure and names, so the versions can be read side by side. Tests come with it, not later.
4. **Unpack it into your repo and look before committing.** Claude delivers a `.tar.gz`; `tar -xzf` puts it in place, and `git status` and `git diff --stat` show exactly what changed.
5. **Run the tests yourself.** `rebar3 eunit` or `mix test` on your machine (or the Raspberry Pi). Paste the output back; Claude checks it against what it expected.
6. **Commit and push.** GitHub Actions runs the same tests on its own machines and shows a green check or a red cross.
7. **Try it for real once.** Run the new version next to the old one against the demo, and compare the outputs, for example with `diff`.
8. **Tag the version** when the checks are green and the hand check matches.

## Three kinds of tests

A test is code that checks code: “call this with that input, expect this answer”. Erlang’s tool for it is **EUnit**; Elixir’s is **ExUnit**, the same idea built into Elixir. Both can run all three kinds below; what differs is how much each test covers.

| Kind | Checks | Example in lora\_mesh\_demo | Runs where |
| --- | --- | --- | --- |
| Unit | one function alone, no network | `Client.decode/2` turns a topic into `{:rx, ...}`; `CLI.options/2` reads `--port 1884` | your machine and GitHub, every push |
| Integration | several parts together, real connections | fake radio boards, bridges, router and node registry in `lora_mesh_bridges_tests` | your machine and GitHub, every push |
| End-to-end | the whole chain, as a user sees it | the demo running, then `mtx myinfo` compared with `mte myinfo` through mosquitto | by hand, once before tagging |

**CI is not a fourth kind of test.** CI (continuous integration) means GitHub runs your unit and integration tests automatically on every push. The tests are the same ones you run by hand; CI is the helper that never forgets to run them.

Tests live in each project’s own `test/` folder, next to `src/` (or `lib/` in Elixir), and each project runs its own: `rebar3 eunit` in `lora_mesh/`, `mix test` in `meshtastic_examples_ex/`.

## GitHub’s part

GitHub is the one shared copy of the project. Every machine pulls from it, and one place writes to it.

- **Commits and pushes** go through GitHub Desktop on Windows, which is already signed in. Git Bash is for looking (`git status`, `git diff`, `git log`). The Raspberry Pi and WSL2 only `git pull --ff-only` and run.
- **CI checks** are YAML files in `.github/workflows/`. Ours: `erlang.yml` runs `rebar3 eunit` for lora\_mesh and builds the Erlang and LFE examples; `elixir.yml` runs `mix test` and builds `mtx`. Each `run:` line is a command you could type yourself. Results show in the **Actions** tab and as a check mark beside each commit. On public repositories GitHub’s standard runners are free.
- **Tags** mark a tested version (`v0.4.2`). Tag only when the checks are green and the hand check matches. A pushed tag that people use is never moved; a mistake is fixed in the next version.
- **Releases** on the website add notes to a tag, and are where a Known issue is written down.

The tests are written once per feature; the YAML files change only when the setup changes, such as a new folder or a new Erlang or Elixir version.

## Habits that make it work

- **One step, then wait for the output.** Claude says what to expect before you run something, so every run is a check. A pause of a minute or a month loses nothing.
- **Keep state outside the chat.** Tags, the CHANGELOG and a short handoff file let a new chat pick up where the last one stopped.
- **Ask Claude what it could not test.** It says so plainly, for example when its workspace has no Elixir. Then GitHub’s check and your hand check fill the gap.
- **Compare with the original, not with expectations.** `diff` of two outputs is a stronger check than reading one.

## Pitfalls we hit

| What happened | Lesson |
| --- | --- |
| Tests passed in the cloud, failed now and then on a Raspberry Pi | a test read state before a cast arrived; slow machines find timing races, so run tests on the Pi too |
| Two lora\_mesh instances kept kicking each other off the broker | one MQTT client id per broker |
| The Elixir version printed extra debug lines | Elixir logs debug messages by default, Erlang escripts only notice and above; set the log level |
| A tag was created too early | tag only after the checks are green; an unused early tag can be deleted, a used one never |
| The terminal froze after stopping two examples with `timeout` in the background | a background Erlang VM touching the terminal is paused by Linux; use `< /dev/null` or the foreground |
