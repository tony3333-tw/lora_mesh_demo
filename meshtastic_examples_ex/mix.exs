# Elixir twins of some meshtastic_examples, as MQTT clients of lora_mesh.
#
#   mix deps.get
#   mix escript.build      # -> ./mtx, one file
#   ./mtx myinfo           # the twin of: mte myinfo
#
# emqtt is pinned exactly as in ../meshtastic_examples/rebar.config.
# emqtt's own rebar.config.script reads BUILD_WITHOUT_QUIC; setting it
# here, before the deps are compiled, builds emqtt without its QUIC NIF
# (quicer), the same way ../meshtastic_examples/rebar.config.script does.
System.put_env("BUILD_WITHOUT_QUIC", "1")

defmodule MeshtasticEx.MixProject do
  use Mix.Project

  def project do
    [
      app: :meshtastic_ex,
      version: "0.1.0",
      elixir: "~> 1.20",
      deps: deps(),
      escript: [main_module: MeshtasticEx.CLI, name: "mtx"]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  # emqtt from git, not Hex: a Hex package brings its stored dependency
  # list (with quicer) and ignores BUILD_WITHOUT_QUIC.
  # gun and cowlib pinned: newer gun asks for a cowlib range rebar3
  # cannot parse.
  defp deps do
    [
      {:emqtt, git: "https://github.com/emqx/emqtt.git", tag: "1.16.1"},
      {:gun, "2.1.0", override: true},
      {:cowlib, "2.13.0", override: true}
    ]
  end
end
