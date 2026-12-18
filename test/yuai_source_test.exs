defmodule YuaiSourceTest do
  use ExUnit.Case

  defp collect_text(nodes) do
    nodes
    |> Enum.flat_map(fn
      %{"kind" => "text", "text" => t} -> [t]
      %{"children" => children} -> [collect_text(children)]
      _ -> []
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" ")
  end

  defp find_tag_id(nodes, tag) do
    Enum.find_value(nodes, fn
      %{"tag" => ^tag, "id" => id} -> id
      %{"children" => children} -> find_tag_id(children, tag)
      _ -> nil
    end)
  end

  test "end-to-end Elixir GenServer host, bound command invalidation, and snapshot signing" do
    src = """
    use generic.*
    source Greeter {
      query greeting(name: String) : String
      command rename(next: String) : Result(String, String) invalidates [greeting]
    }

    component Main {
      signal greeting => Greeter.greeting(name: "Elixir")
      signal rename = Greeter.rename

      render {
        <Column>
          {when greeting {
            Ready(msg) => <Text>{msg}</Text>
          }}
          <Button onClick={rename(next: "BEAM")}>"Rename"</Button>
        </Column>
      }
    }
    """

    assert {:ok, bundle} = Yuai.compile(src)
    assert byte_size(bundle) > 0

    {:ok, state_agent} = Agent.start_link(fn -> "Hello" end)

    greeter =
      Yuai.Source.new()
      |> Yuai.Source.query(:greeting, fn %{"name" => name} ->
        "#{Agent.get(state_agent, & &1)} #{name}"
      end)
      |> Yuai.Source.command(:rename, fn %{"next" => next} ->
        next_prefix = "Hi #{next}"
        Agent.update(state_agent, fn _ -> next_prefix end)
        next_prefix
      end)

    {:ok, host} = Yuai.Host.start_link(bundle: bundle, sources: %{"Greeter" => greeter})

    {:ok, tree} = Yuai.Host.tree_snapshot(host)
    assert collect_text(tree["nodes"]) =~ "Hello Elixir"

    btn_id = find_tag_id(tree["nodes"], "Button")
    assert is_integer(btn_id)

    assert :ok = Yuai.Host.send_user_event(host, btn_id, :click)
    {:ok, tree2} = Yuai.Host.tree_snapshot(host)
    assert collect_text(tree2["nodes"]) =~ "Hi BEAM Elixir"

    assert {:ok, snap} = Yuai.Host.snapshot(host)
    assert {:ok, signed} = Yuai.sign_snapshot(snap, "secret-key")
    assert {:ok, verified} = Yuai.verify_snapshot(signed, "secret-key")
    assert verified == snap

    assert {:ok, env} = Yuai.Host.handoff(host, "secret-key", "/assets/app.ybc", "/_yuai/bridge")
    assert env["version"] == 1
    assert env["bundle_url"] == "/assets/app.ybc"
    assert env["bridge_url"] == "/_yuai/bridge"
    assert env["mode"] == "hydrate"
    assert {:ok, decoded_signed} = Base.decode64(env["snapshot"])
    assert {:ok, ^snap} = Yuai.verify_snapshot(decoded_signed, "secret-key")

    bridge_res =
      Yuai.Host.handle_bridge_batch(host, %{
        "requests" => [
          %{
            "op" => "subscribe",
            "demand_id" => "d-1",
            "source" => "Greeter",
            "query" => "greeting",
            "args" => %{"name" => "Client"}
          },
          %{
            "op" => "command",
            "command_id" => 9,
            "source" => "Greeter",
            "command" => "rename",
            "args" => %{"next" => "Wire"}
          },
          %{
            "op" => "refresh",
            "demand_id" => "d-1",
            "source" => "Greeter",
            "query" => "greeting",
            "args" => %{"name" => "Client"}
          },
          %{"op" => "unsubscribe", "demand_id" => "d-1"}
        ]
      })

    assert bridge_res["responses"] == [
             %{"type" => "data_result", "demand_id" => "d-1", "ok" => true, "value" => "Hi BEAM Client"},
             %{"type" => "command_result", "command_id" => 9, "ok" => true, "value" => "Hi Wire"},
             %{"type" => "data_result", "demand_id" => "d-1", "ok" => true, "value" => "Hi Wire Client"}
           ]

    # Real-time push streaming: push_stream_delta/4 and format_sse_frame/1
    assert {:ok, sse} = Yuai.Host.push_stream_delta(host, "d-1", "append", %{"msg" => "live"})
    assert String.starts_with?(sse, "event: yuai\ndata: ")
    assert String.ends_with?(sse, "\n\n")
    json_body = sse |> String.replace_prefix("event: yuai\ndata: ", "") |> String.replace_suffix("\n\n", "")
    assert JSON.decode!(json_body) == %{
             "type" => "stream_delta",
             "demand_id" => "d-1",
             "op" => "append",
             "value" => %{"msg" => "live"}
           }

    inv_sse = Yuai.format_sse_frame(%{"type" => "invalidate", "demands" => ["d-1"]})
    assert inv_sse == "event: yuai\ndata: #{JSON.encode!(%{"type" => "invalidate", "demands" => ["d-1"]})}\n\n"
  end
end
