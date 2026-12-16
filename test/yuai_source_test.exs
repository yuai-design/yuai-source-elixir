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
  end
end
