defmodule MeshtasticEx.CLI do
  @moduledoc """
  mtx: run one example from the command line (`mix escript.build`
  builds `./mtx`), or from `iex -S mix`:

      mtx myinfo                        the twin of: mte myinfo
      mtx myinfo --host 192.168.1.10    lora_mesh's broker on another machine

      iex> MeshtasticEx.CLI.main(["myinfo"])

  The examples talk to lora_mesh through its MQTT broker; lora_mesh
  holds the connections to the radios.

  Options (all optional; each example says which it uses):

      broker:  --host H (localhost) --port N (1883) --prefix P (mesh)
               --username U --password W
      what:    --bridge ID  --seconds S  --all
      output:  --json  --raw  --log FILE  --counts

  The twin of `meshtastic_examples/src/mte.erl`, for the examples that
  have an Elixir version so far.
  """

  # example -> {module, the Python examples it follows}
  @examples [
    {"messages", MeshtasticEx.Messages, "print-messages.py, get-all-messages.py"},
    {"packets", MeshtasticEx.Packets,
     "print-packets.py, print-packets-basic.py, print-packets-json.py,\n" <>
       "                    print-packets-json-log.py, print-packets-json-log-and-plot.py"},
    {"myinfo", MeshtasticEx.Myinfo, "print-myNodeInfo"}
  ]

  def main([name | args]) do
    quiet_logs()
    # print names and emoji as they are
    :ok = :io.setopts(:standard_io, encoding: :unicode)

    case List.keyfind(@examples, name, 0) do
      {^name, module, _like} ->
        case options(args, %{}) do
          {:ok, opts} ->
            run(module, opts)

          {:error, option} ->
            IO.puts("unknown or incomplete option: #{option}")
            usage()
        end

      nil ->
        usage()
    end
  end

  def main([]), do: usage()

  # Log only notice and above, as an Erlang escript like mte does.
  # Elixir would otherwise print emqtt's debug messages (every MQTT
  # packet sent and received) in among the example's own output.
  defp quiet_logs do
    :ok = :logger.set_primary_config(:level, :notice)
    Logger.configure(level: :notice)
  end

  defp run(module, opts) do
    module.run(opts)
  rescue
    e in MeshtasticEx.Client.ConnectError ->
      IO.puts(
        "cannot reach the MQTT broker at #{Map.get(opts, :host, "localhost")}:" <>
          "#{Map.get(opts, :port, 1883)} (#{inspect(e.reason)})\n" <>
          "(is it running, and is lora_mesh connected to it?)"
      )
  end

  defp usage do
    IO.puts("usage: mtx EXAMPLE [options]\n")
    IO.puts("through lora_mesh (--host H --port N --prefix P, default localhost:1883 mesh):")

    for {name, _module, like} <- @examples do
      IO.puts("  #{String.pad_trailing(name, 14)} #{like}")
    end

    IO.puts("\nthe Elixir twins of mte's examples; see README.md")
  end

  @doc """
  Command-line arguments -> `{:ok, opts}` or `{:error, option}`.
  """
  def options([], opts), do: {:ok, opts}
  def options(["--json" | rest], opts), do: options(rest, Map.put(opts, :json, true))
  def options(["--all" | rest], opts), do: options(rest, Map.put(opts, :all, true))
  def options(["--raw" | rest], opts), do: options(rest, Map.put(opts, :raw, true))
  def options(["--counts" | rest], opts), do: options(rest, Map.put(opts, :counts, true))
  def options(["--log", v | rest], opts), do: options(rest, Map.put(opts, :log, v))
  def options(["--bridge", v | rest], opts), do: options(rest, Map.put(opts, :bridge, v))
  def options(["--host", v | rest], opts), do: options(rest, Map.put(opts, :host, v))
  def options(["--prefix", v | rest], opts), do: options(rest, Map.put(opts, :prefix, v))
  def options(["--username", v | rest], opts), do: options(rest, Map.put(opts, :username, v))
  def options(["--password", v | rest], opts), do: options(rest, Map.put(opts, :password, v))
  def options(["--port", v | rest], opts), do: int_option(:port, v, rest, opts)
  def options(["--seconds", v | rest], opts), do: int_option(:seconds, v, rest, opts)
  def options([other | _rest], _opts), do: {:error, other}

  defp int_option(key, v, rest, opts) do
    case Integer.parse(v) do
      {n, ""} -> options(rest, Map.put(opts, key, n))
      _ -> {:error, v}
    end
  end
end
