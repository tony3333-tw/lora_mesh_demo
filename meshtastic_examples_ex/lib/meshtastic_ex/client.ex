defmodule MeshtasticEx.Client do
  @moduledoc """
  A small Elixir client for lora_mesh, over MQTT: the parts of
  `meshtastic_examples/src/mtc.erl` that these examples use.

  lora_mesh publishes, on the broker it is connected to:

      mesh/rx/<id>             a text message from the mesh       (JSON)
      mesh/node/<id>           what lora_mesh knows about a node  (JSON, retained)
      mesh/packet/<id>         every packet, decoded by port      (JSON, lora_mesh 0.4)
      mesh/bridge/<id>/info    each bridge's radio                (JSON, retained, 0.4)
      mesh/bridge/<id>/status  is the bridge connected?           (JSON, retained, 0.4)
      mesh/status              is lora_mesh up?                   (JSON, retained, 0.4)

  Messages arrive in the process that called `connect/1`, as emqtt sends
  them: `{:publish, %{topic: t, payload: p}}`. `next/2` waits for one and
  decodes it. JSON is decoded with Erlang's `:json` (OTP 27), as in mtc,
  so keys stay strings and JSON `null` is the atom `:null`:

      client = MeshtasticEx.Client.connect(%{host: "localhost"})
      :ok = MeshtasticEx.Client.subscribe(client, :rx)
      {:rx, rx} = MeshtasticEx.Client.next(client, :infinity)
      rx["text"]
      MeshtasticEx.Client.disconnect(client)
  """

  defstruct [:conn, :prefix]

  # how long nodes/2 and bridges/2 wait for more retained messages
  @quiet_ms 1000

  # ------------------------------------------------------------------
  # Connection
  # ------------------------------------------------------------------

  @doc """
  Connects to the broker lora_mesh uses. Opts: `:host` ("localhost"),
  `:port` (1883), `:prefix` ("mesh"), `:username`, `:password`.
  Raises `MeshtasticEx.Client.ConnectError` if the broker cannot be reached.
  """
  def connect(opts) do
    {:ok, _} = Application.ensure_all_started(:emqtt)

    args =
      [
        host: String.to_charlist(Map.get(opts, :host, "localhost")),
        port: Map.get(opts, :port, 1883),
        clientid: client_id(),
        clean_start: true
      ] ++ credentials(opts)

    {:ok, conn} = :emqtt.start_link(args)
    # emqtt exits when the broker cannot be reached: unlinked while
    # connecting, so that becomes an error here instead of killing us
    Process.unlink(conn)

    case :emqtt.connect(conn) do
      {:ok, _props} ->
        Process.link(conn)
        %__MODULE__{conn: conn, prefix: Map.get(opts, :prefix, "mesh")}

      {:error, reason} ->
        try do
          :emqtt.stop(conn)
        catch
          :exit, _ -> :ok
        end

        raise MeshtasticEx.Client.ConnectError, reason: reason
    end
  end

  def disconnect(%__MODULE__{conn: conn}) do
    _ = :emqtt.disconnect(conn)
    :ok
  end

  @doc """
  Subscribes to one kind of topic: `:rx`, `:nodes`, `:packets`,
  `:bridges` (every bridge's info and status) or `:status` (lora_mesh's own).
  """
  def subscribe(%__MODULE__{conn: conn} = client, what) do
    for topic <- topics(client, what) do
      {:ok, _, _} = :emqtt.subscribe(conn, topic, 0)
    end

    :ok
  end

  @doc false
  def topics(%__MODULE__{prefix: prefix}, what) do
    case what do
      :rx -> [prefix <> "/rx/#"]
      :nodes -> [prefix <> "/node/#"]
      :packets -> [prefix <> "/packet/#"]
      :bridges -> [prefix <> "/bridge/+/info", prefix <> "/bridge/+/status"]
      :status -> [prefix <> "/status"]
    end
  end

  @doc """
  One emqtt publish map ->
  `{:rx, rx}`, `{:node, node}`, `{:packet, packet}`,
  `{:bridge_info, bridge, info}`, `{:bridge_status, bridge, status}`,
  `{:status, status}`, or `:ignore`.
  """
  # a retained message being removed
  def decode(_client, %{payload: ""}), do: :ignore

  def decode(%__MODULE__{prefix: prefix}, %{topic: topic, payload: payload}) do
    # the topic after "<prefix>/", or nil for a topic of another prefix
    rest =
      if String.starts_with?(topic, prefix <> "/") do
        binary_part(topic, byte_size(prefix) + 1, byte_size(topic) - byte_size(prefix) - 1)
      end

    case rest && String.split(rest, "/") do
      ["rx" | _] ->
        {:rx, :json.decode(payload)}

      ["node" | _] ->
        {:node, :json.decode(payload)}

      ["packet" | _] ->
        {:packet, :json.decode(payload)}

      ["bridge", bridge, "info"] ->
        {:bridge_info, bridge, :json.decode(payload)}

      ["bridge", bridge, "status"] ->
        {:bridge_status, bridge, :json.decode(payload)}

      ["status"] ->
        {:status, :json.decode(payload)}

      _ ->
        :ignore
    end
  end

  @doc """
  Waits up to `timeout` ms (or `:infinity`) for the next message on what
  was subscribed (see `decode/2`), or returns `:timeout`.
  """
  def next(client, timeout) do
    receive do
      {:publish, msg} ->
        case decode(client, msg) do
          :ignore -> next(client, timeout)
          decoded -> decoded
        end
    after
      timeout -> :timeout
    end
  end

  # ------------------------------------------------------------------
  # Nodes
  # ------------------------------------------------------------------

  @doc """
  The Meshtastic nodes lora_mesh knows, sorted by name (MeshCore nodes
  too with `all: true`). lora_mesh keeps them retained on the broker:
  this collects until nothing new arrives for a second.
  """
  def nodes(client, opts) do
    :ok = subscribe(client, :nodes)
    all = collect_nodes(client, %{})

    wanted =
      if Map.get(opts, :all, false) do
        all
      else
        Enum.reject(all, &(Map.get(&1, "protocol", :null) == "meshcore"))
      end

    Enum.sort_by(wanted, &String.downcase(display_name(&1)))
  end

  defp collect_nodes(client, acc) do
    case next(client, @quiet_ms) do
      {:node, %{"id" => id} = node} -> collect_nodes(client, Map.put(acc, id, node))
      :timeout -> Map.values(acc)
      _other -> collect_nodes(client, acc)
    end
  end

  @doc """
  A node by long name, short name (either case), id ("!0a0b0c0d") or
  node number ("168496141"): `{:ok, node}` or `:error`.
  """
  def find(nodes, name) do
    want = String.downcase(to_string(name))

    match = fn node ->
      keys = for k <- ["long_name", "short_name", "id"], do: fold(Map.get(node, k, :null))
      want in keys or want == Integer.to_string(Map.get(node, "num", -1))
    end

    case Enum.find(nodes, match) do
      nil -> :error
      node -> {:ok, node}
    end
  end

  defp fold(:null), do: :null
  defp fold(text), do: String.downcase(text)

  defp display_name(node) do
    case Map.get(node, "long_name", :null) do
      :null -> node["id"]
      name -> name
    end
  end

  # ------------------------------------------------------------------
  # Bridges (lora_mesh 0.4)
  # ------------------------------------------------------------------

  @doc """
  Each bridge's info (mesh/bridge/<id>/info), Meshtastic bridges only
  unless `all: true`, sorted by bridge id; only the bridge named by
  `bridge: "home"` if given. Each map has "bridge", "my_id", "my_info",
  "channels", "config", ... as lora_mesh publishes them, and "status"
  when known. Collects until nothing new arrives for a second.
  """
  def bridges(client, opts) do
    :ok = subscribe(client, :bridges)
    all = collect_bridges(client, %{})

    wanted =
      for {id, info} <- Enum.sort(all),
          Map.has_key?(info, "protocol"),
          Map.get(opts, :all, false) or info["protocol"] == "meshtastic" do
        Map.put(info, "bridge", id)
      end

    case Map.fetch(opts, :bridge) do
      {:ok, name} -> Enum.filter(wanted, &(&1["bridge"] == name))
      :error -> wanted
    end
  end

  defp collect_bridges(client, acc) do
    case next(client, @quiet_ms) do
      {:bridge_info, id, info} ->
        collect_bridges(client, Map.update(acc, id, info, &Map.merge(&1, info)))

      {:bridge_status, id, status} ->
        collect_bridges(client, Map.update(acc, id, %{"status" => status}, &Map.put(&1, "status", status)))

      :timeout ->
        acc

      _other ->
        collect_bridges(client, acc)
    end
  end

  # ------------------------------------------------------------------
  # Values
  # ------------------------------------------------------------------

  @doc """
  A value deep inside a decoded map, like Python's `p.get(...).get(...)`:
  `get(packet, ["decoded", "portnum"], "Unknown")`.
  """
  def get(value, [], _default), do: value

  def get(%{} = map, [key | rest], default) do
    case Map.fetch(map, key) do
      {:ok, v} -> get(v, rest, default)
      :error -> default
    end
  end

  def get(_other, _path, default), do: default

  @doc "A JSON value as text, the way Python's print() shows it."
  def show(v) when is_binary(v), do: v
  def show(v) when is_float(v), do: :erlang.float_to_binary(v, [:short])
  def show(:null), do: "None"
  def show(true), do: "True"
  def show(false), do: "False"
  def show(v) when is_atom(v), do: Atom.to_string(v)
  def show(v), do: IO.iodata_to_binary(:io_lib.format(~c"~p", [v]))

  @doc "Indented JSON (iodata), like json.dumps(x, indent=2)."
  def json(term), do: :json.format(term)

  # ------------------------------------------------------------------
  # Waiting "until then" across several next/2 calls
  # ------------------------------------------------------------------

  def deadline(:infinity), do: :infinity
  def deadline(ms), do: System.monotonic_time(:millisecond) + ms

  def left(:infinity), do: :infinity
  def left(deadline), do: max(0, deadline - System.monotonic_time(:millisecond))

  # ------------------------------------------------------------------
  # Internal
  # ------------------------------------------------------------------

  defp client_id do
    "mtx-#{System.unique_integer([:positive])}-#{:rand.uniform(1_000_000)}"
  end

  defp credentials(%{username: user, password: pass}), do: [username: user, password: pass]
  defp credentials(_opts), do: []
end

defmodule MeshtasticEx.Client.ConnectError do
  defexception [:reason]

  @impl true
  def message(%{reason: reason}), do: "cannot connect to the MQTT broker: #{inspect(reason)}"
end
