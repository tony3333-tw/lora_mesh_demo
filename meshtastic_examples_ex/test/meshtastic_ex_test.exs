defmodule MeshtasticExTest do
  # These tests need no broker: they check the parts that do not talk
  # to MQTT. Running the examples against lora_mesh's demo is done by
  # hand (see README.md).
  use ExUnit.Case, async: true

  alias MeshtasticEx.{CLI, Client, Packets}

  @client %Client{conn: nil, prefix: "mesh"}

  describe "Client.decode/2" do
    test "sorts topics into kinds" do
      assert {:rx, %{"text" => "hi"}} =
               Client.decode(@client, %{topic: "mesh/rx/!0a0b0c0d", payload: ~s({"text":"hi"})})

      assert {:node, %{"id" => "!0a0b0c0d"}} =
               Client.decode(@client, %{topic: "mesh/node/!0a0b0c0d", payload: ~s({"id":"!0a0b0c0d"})})

      assert {:packet, %{"from_id" => "!0b0b0b0b"}} =
               Client.decode(@client, %{topic: "mesh/packet/!0b0b0b0b", payload: ~s({"from_id":"!0b0b0b0b"})})

      assert {:bridge_info, "home", %{"protocol" => "meshtastic"}} =
               Client.decode(@client, %{topic: "mesh/bridge/home/info", payload: ~s({"protocol":"meshtastic"})})

      assert {:bridge_status, "hill", %{"connected" => true}} =
               Client.decode(@client, %{topic: "mesh/bridge/hill/status", payload: ~s({"connected":true})})

      assert {:status, %{"online" => false}} =
               Client.decode(@client, %{topic: "mesh/status", payload: ~s({"online":false})})
    end

    test "ignores removed retained messages and other prefixes" do
      assert :ignore = Client.decode(@client, %{topic: "mesh/status", payload: ""})
      assert :ignore = Client.decode(@client, %{topic: "other/status", payload: "{}"})
      assert :ignore = Client.decode(@client, %{topic: "meshy/status", payload: "{}"})
    end

    test "JSON null stays the atom :null, as in mtc" do
      assert {:node, %{"position" => :null}} =
               Client.decode(@client, %{topic: "mesh/node/x", payload: ~s({"position":null})})
    end
  end

  describe "Client.topics/2" do
    test "uses the prefix" do
      assert Client.topics(%Client{prefix: "lab"}, :bridges) ==
               ["lab/bridge/+/info", "lab/bridge/+/status"]
    end
  end

  describe "Client.find/2" do
    @nodes [
      %{"id" => "!0a0b0c0d", "num" => 168_496_141, "long_name" => "Hill top", "short_name" => "HT"},
      %{"id" => "!0600d1e5", "num" => 100_717_029, "long_name" => "Home gw", "short_name" => "GW"}
    ]

    test "by long name, short name, id or number, in any case" do
      for name <- ["hill top", "HILL TOP", "ht", "!0a0b0c0d", "168496141"] do
        assert {:ok, %{"id" => "!0a0b0c0d"}} = Client.find(@nodes, name)
      end
    end

    test "an unknown name" do
      assert :error = Client.find(@nodes, "Dave")
    end
  end

  describe "Client.show/1, as Python's print() shows values" do
    test "values" do
      assert Client.show("text") == "text"
      assert Client.show(0.8) == "0.8"
      assert Client.show(15) == "15"
      assert Client.show(:null) == "None"
      assert Client.show(true) == "True"
      assert Client.show(false) == "False"
    end
  end

  describe "Client.get/3" do
    test "a value deep in a map, or the default" do
      p = %{"decoded" => %{"portnum" => "TEXT_MESSAGE_APP"}}
      assert Client.get(p, ["decoded", "portnum"], "Unknown") == "TEXT_MESSAGE_APP"
      assert Client.get(p, ["decoded", "telemetry", "time"], "N/A") == "N/A"
      assert Client.get(%{}, ["decoded"], "Unknown") == "Unknown"
    end
  end

  describe "Client.json/1" do
    test "indented JSON that decodes back to the same map" do
      map = %{"id" => "!0600d1e6", "my_info" => %{"nodedb_count" => 6}}
      text = IO.iodata_to_binary(Client.json(map))
      assert text =~ "\n"
      assert :json.decode(text) == map
    end
  end

  describe "Packets.count/2" do
    test "counts by port and by sender" do
      p1 = %{"from_id" => "!0b0b0b0b", "decoded" => %{"portnum" => "TELEMETRY_APP"}}
      p2 = %{"from_id" => "!0a0b0c0d", "decoded" => %{"portnum" => "TEXT_MESSAGE_APP"}}

      {ports, senders} = Enum.reduce([p1, p2, p1], {%{}, %{}}, &Packets.count/2)

      assert ports == %{"TELEMETRY_APP" => 2, "TEXT_MESSAGE_APP" => 1}
      assert senders == %{"!0b0b0b0b" => 2, "!0a0b0c0d" => 1}
    end
  end

  describe "CLI.options/2" do
    test "the options mte has for these examples" do
      assert {:ok, %{host: "h", port: 1884, seconds: 10, bridge: "home", counts: true}} =
               CLI.options(~w(--host h --port 1884 --seconds 10 --bridge home --counts), %{})
    end

    test "an unknown or incomplete option" do
      assert {:error, "--lfe"} = CLI.options(["--lfe"], %{})
      assert {:error, "ten"} = CLI.options(["--seconds", "ten"], %{})
      assert {:error, "--host"} = CLI.options(["--host"], %{})
    end
  end
end
