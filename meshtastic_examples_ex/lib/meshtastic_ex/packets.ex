defmodule MeshtasticEx.Packets do
  @moduledoc """
  Print every packet lora_mesh's bridges hear, five ways, like the
  print-packets*.py examples (lora_mesh 0.4: mesh/packet/<from>):

      mtx packets                  parsed by port, like print-packets.py
      mtx packets --raw            the packet map as it is, like print-packets-basic.py
      mtx packets --json           as JSON, like print-packets-json.py
      mtx packets --log FILE       as JSON, also kept in FILE (a JSON array),
                                   like print-packets-json-log.py
      mtx packets --counts         packets per port and per sender, every
                                   10 s, as text bar charts, instead of
                                   print-packets-json-log-and-plot.py's
                                   matplotlib window (add --log FILE to keep them)

  lora_mesh merges the copies its bridges hear: one packet, with
  "bridges" saying which bridges heard it.

  The twin of `meshtastic_examples/src/mte_packets.erl`.
  """

  alias MeshtasticEx.Client

  @count_every_ms 10_000

  def run(opts) do
    client = Client.connect(opts)
    # our own radios' packets (local stats) are not logged, as in Python
    mine = for b <- Client.bridges(client, %{all: true}), do: b["my_id"]
    :ok = Client.subscribe(client, :packets)

    mode =
      case opts do
        %{counts: true} -> :counts
        %{raw: true} -> :raw
        %{json: true} -> :json
        %{log: _} -> :json
        _ -> :parsed
      end

    log = Map.get(opts, :log)
    loop(client, mode, log, mine, {%{}, %{}}, Client.deadline(@count_every_ms))
  end

  defp loop(client, mode, log, mine, counts, next) do
    timeout = if mode == :counts, do: Client.left(next), else: :infinity

    case Client.next(client, timeout) do
      {:packet, p} ->
        if log != nil and p["from_id"] not in mine, do: append(log, p)
        show(mode, p)
        loop(client, mode, log, mine, count(p, counts), next)

      :timeout ->
        chart(counts)
        loop(client, mode, log, mine, counts, Client.deadline(@count_every_ms))

      _other ->
        loop(client, mode, log, mine, counts, next)
    end
  end

  defp show(:parsed, p), do: print_packet(p)
  # the decoded map printed as Erlang prints it, so the output is the
  # same as mte's; IO.inspect(p) would print it in Elixir syntax
  defp show(:raw, p), do: IO.write([Client.show(p), "\n\n"])
  defp show(:json, p), do: IO.write([Client.json(p), "\n\n"])
  defp show(:counts, _p), do: :ok

  # ------------------------------------------------------------------
  # --log: a JSON array in a file, one more packet each time
  # ------------------------------------------------------------------

  defp append(file, p) do
    old =
      case File.read(file) do
        {:ok, bin} ->
          try do
            case :json.decode(bin) do
              list when is_list(list) -> list
              _ -> []
            end
          rescue
            _ -> []
          end

        {:error, _} ->
          []
      end

    :ok = File.write(file, :json.format(old ++ [p]))
  end

  # ------------------------------------------------------------------
  # --counts
  # ------------------------------------------------------------------

  @doc false
  def count(p, {ports, senders}) do
    port = Client.get(p, ["decoded", "portnum"], "Unknown")
    from = Map.get(p, "from_id", "?")
    {Map.update(ports, port, 1, &(&1 + 1)), Map.update(senders, from, 1, &(&1 + 1))}
  end

  defp chart({ports, senders}) do
    IO.puts("\nPortnums Frequency")
    bars(ports)
    IO.puts("From Numbers Frequency")
    bars(senders)
  end

  defp bars(counts) do
    counts
    |> Enum.sort_by(fn {_key, n} -> n end, :desc)
    |> Enum.each(fn {key, n} ->
      IO.puts("  #{String.pad_trailing(key, 20)} #{String.duplicate("#", n)} #{n}")
    end)
  end

  # ------------------------------------------------------------------
  # print-packets.py
  # ------------------------------------------------------------------

  defp print_packet(p) do
    IO.puts("Received packet:")
    IO.puts("  From: #{Client.show(Map.get(p, "from", 0))} / #{p["from_id"]}")
    IO.puts("  To: #{Client.show(Map.get(p, "to", 0))} / #{p["to_id"]}")
    field("  Channel", p, "channel")
    field("  SNR", p, "rx_snr")
    field("  RSSI", p, "rx_rssi")
    field("  Hop Limit", p, "hop_limit")
    field("  Hop Start", p, "hop_start")
    field("  Priority", p, "priority")
    field("  via MQTT", p, "via_mqtt")
    IO.puts("  Heard by: #{Enum.join(Map.get(p, "bridges", []), ", ")}")

    case p do
      %{"decoded" => data} ->
        port = Map.get(data, "portnum", "UNKNOWN_APP")
        IO.puts("  Port Number: #{port}")
        print_data(port, data)

      _ ->
        IO.puts("  No 'decoded' key found in the packet. Our node doesn't have the encryption key!")
    end

    IO.puts("")
  end

  defp print_data("NODEINFO_APP", %{"user" => user}) do
    IO.puts("  Node Information:")
    IO.puts("    ID: #{Map.get(user, "id", "N/A")}")
    IO.puts("    Long Name: #{Map.get(user, "long_name", "N/A")}")
    IO.puts("    Short Name: #{Map.get(user, "short_name", "N/A")}")
    IO.puts("    MAC Address: #{Map.get(user, "macaddr", "N/A")}")
    IO.puts("    Hardware Model: #{Map.get(user, "hw_model", "UNSET")}")
    field("    Role", user, "role")
  end

  defp print_data("POSITION_APP", %{"position" => pos}) do
    IO.puts("  Position:")
    IO.puts("    Latitude: #{Client.show(Map.get(pos, "latitude", "N/A"))}")
    IO.puts("    Longitude: #{Client.show(Map.get(pos, "longitude", "N/A"))}")
    IO.puts("    Altitude: #{Client.show(Map.get(pos, "altitude", "N/A"))}")
    field("    PDOP", pos, "PDOP")
    field("    Ground Track", pos, "ground_track")
    field("    Satellites in View", pos, "sats_in_view")
  end

  defp print_data("TEXT_MESSAGE_APP", %{"text" => text}) do
    IO.puts("  Text Message:")
    IO.puts("    Text: #{text}")
  end

  defp print_data("TELEMETRY_APP", %{"telemetry" => t}) do
    IO.puts("  Telemetry:")
    IO.puts("    Time: #{Client.show(Map.get(t, "time", "N/A"))}")

    metrics("    Device Metrics:", t, "device_metrics", [
      {"Battery Level", "battery_level"},
      {"Voltage", "voltage"},
      {"Channel Utilization", "channel_utilization"},
      {"Air Utilization Tx", "air_util_tx"},
      {"Uptime Seconds", "uptime_seconds"}
    ])

    metrics("    Power Metrics:", t, "power_metrics", [
      {"CH1 Voltage", "ch1_voltage"},
      {"CH1 Current", "ch1_current"},
      {"CH2 Voltage", "ch2_voltage"},
      {"CH2 Current", "ch2_current"}
    ])

    metrics("    Environment Metrics:", t, "environment_metrics", [
      {"Temperature", "temperature"},
      {"Relative Humidity", "relative_humidity"},
      {"Barometric Pressure", "barometric_pressure"}
    ])

    metrics("    Local Stats:", t, "local_stats", [
      {"Packets Tx", "num_packets_tx"},
      {"Packets Rx", "num_packets_rx"},
      {"Online Nodes", "num_online_nodes"},
      {"Channel Utilization", "channel_utilization"}
    ])
  end

  defp print_data("NEIGHBORINFO_APP", %{"neighborinfo" => info}) do
    IO.puts("  Neighbor Information:")
    IO.puts("    Node ID: #{Client.show(Map.get(info, "node_id", 0))}")
    IO.puts("    Last Sent By ID: #{Client.show(Map.get(info, "last_sent_by_id", 0))}")

    IO.puts(
      "    Node Broadcast Interval (secs): #{Client.show(Map.get(info, "node_broadcast_interval_secs", 0))}"
    )

    IO.puts("    Neighbors:")

    for n <- Map.get(info, "neighbors", []) do
      IO.puts("      Neighbor ID: #{Client.show(Map.get(n, "node_id", 0))}")
      IO.puts("        SNR: #{Client.show(Map.get(n, "snr", 0.0))}")
    end

    :ok
  end

  defp print_data("RANGE_TEST_APP", %{"text" => text}) do
    IO.puts("  Range Test Information:")
    IO.puts("    Payload: #{text}")
  end

  defp print_data("STORE_FORWARD_APP", %{"store_forward" => sf}) do
    IO.puts("  Store Forward Information:")
    field("    Statistics", sf, "stats")
    field("    History", sf, "history")
    field("    Heartbeat", sf, "heartbeat")
  end

  defp print_data("PAXCOUNTER_APP", %{"paxcounter" => pax}) do
    IO.puts("  Paxcounter Information:")
    IO.puts("    Wifi: #{Client.show(Map.get(pax, "wifi", 0))}")
    IO.puts("    BLE: #{Client.show(Map.get(pax, "ble", 0))}")
    IO.puts("    Uptime: #{Client.show(Map.get(pax, "uptime", 0))}")
  end

  defp print_data(port, _data) do
    IO.puts("  Decoded packet does not contain data we are looking for: #{port}")
  end

  defp metrics(title, telemetry, key, fields) do
    case telemetry do
      %{^key => m} ->
        IO.puts(title)

        for {label, f} <- fields do
          IO.puts("      #{label}: #{Client.show(Map.get(m, f, "N/A"))}")
        end

        :ok

      _ ->
        :ok
    end
  end

  defp field(label, map, key) do
    case map do
      %{^key => v} -> IO.puts("#{label}: #{Client.show(v)}")
      _ -> :ok
    end
  end
end
