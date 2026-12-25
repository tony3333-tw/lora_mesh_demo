defmodule MeshtasticEx.Messages do
  @moduledoc """
  Print every text message lora_mesh receives, like print-messages.py.
  With `--seconds S` it stops after S seconds, like get-all-messages.py
  (which listens for 10 seconds).

      mtx messages
      mtx messages --seconds 10

  The twin of `meshtastic_examples/src/mte_messages.erl`.
  """

  alias MeshtasticEx.Client

  def run(opts) do
    client = Client.connect(opts)
    :ok = Client.subscribe(client, :rx)

    deadline =
      case Map.fetch(opts, :seconds) do
        {:ok, s} -> Client.deadline(s * 1000)
        :error -> :infinity
      end

    loop(client, deadline)
    Client.disconnect(client)
  end

  defp loop(client, deadline) do
    case Client.next(client, Client.left(deadline)) do
      {:rx, %{"text" => text}} ->
        IO.puts(text)
        loop(client, deadline)

      :timeout ->
        :ok

      _other ->
        loop(client, deadline)
    end
  end
end
