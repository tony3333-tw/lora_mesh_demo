defmodule MeshtasticEx.Myinfo do
  @moduledoc """
  Print each bridge's own radio as JSON, like print-myNodeInfo
  (`interface.getMyNodeInfo()`): lora_mesh's record of that node, with
  the radio's my_info (lora_mesh 0.4: mesh/bridge/<id>/info).

      mtx myinfo
      mtx myinfo --bridge home

  The twin of `meshtastic_examples/src/mte_myinfo.erl`.
  """

  alias MeshtasticEx.Client

  def run(opts) do
    client = Client.connect(opts)

    case Client.bridges(client, opts) do
      [] ->
        IO.puts("no Meshtastic bridge has reported its radio yet (lora_mesh 0.4 needed)")

      bridges ->
        nodes = Client.nodes(client, opts)
        Enum.each(bridges, &print_bridge(&1, nodes))
    end

    Client.disconnect(client)
  end

  defp print_bridge(%{"bridge" => bridge, "my_id" => my_id} = b, nodes) do
    node =
      case Client.find(nodes, my_id) do
        {:ok, n} -> n
        :error -> %{"id" => my_id}
      end

    node = Map.put(node, "my_info", Map.get(b, "my_info", %{}))
    # as mte_myinfo's io:format("~ts:~n~ts~n", ...)
    IO.write([bridge, ":\n", Client.json(node), "\n"])
  end
end
