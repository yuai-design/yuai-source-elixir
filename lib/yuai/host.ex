defmodule Yuai.Host do
  @moduledoc """
  OTP `GenServer` driving a Yuai bytecode VM against Elixir `Yuai.Source` bindings.
  """

  use GenServer
  alias Yuai.Native

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  def tree_snapshot(pid), do: GenServer.call(pid, :tree_snapshot)
  def snapshot(pid), do: GenServer.call(pid, :snapshot)

  def handoff(pid, secret, bundle_url, bridge_url, mode \\ "hydrate") do
    GenServer.call(pid, {:handoff, secret, bundle_url, bridge_url, mode})
  end

  def handle_bridge_batch(pid, requests_or_envelope) do
    GenServer.call(pid, {:handle_bridge_batch, requests_or_envelope})
  end

  def send_user_event(pid, node_id, event, payload \\ nil) do
    GenServer.call(pid, {:user_event, node_id, to_string(event), payload})
  end

  def push_stream_delta(pid, demand_id, op \\ "delta", value) do
    GenServer.call(pid, {:push_stream_delta, to_string(demand_id), to_string(op), value})
  end

  def set_target(pid, target), do: GenServer.call(pid, {:set_target, target})

  @impl true
  def init(opts) do
    bundle = Keyword.fetch!(opts, :bundle)
    sources = Keyword.get(opts, :sources, %{}) |> Map.new(fn {k, v} -> {to_string(k), v} end)
    route = Keyword.get(opts, :route, %{"path" => "/", "params" => %{}})
    target = Keyword.get(opts, :target, Yuai.default_web_target())

    case Native.vm_init_with_target(bundle, JSON.encode!(route), JSON.encode!(target)) do
      {:ok, vm, batch_json} ->
        resolve_batch(vm, sources, batch_json)
        {:ok, %{vm: vm, sources: sources}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:tree_snapshot, _from, %{vm: vm} = state) do
    case Native.vm_tree_json(vm) do
      {:ok, raw} -> {:reply, {:ok, JSON.decode!(raw)}, state}
      err -> {:reply, err, state}
    end
  end

  def handle_call(:snapshot, _from, %{vm: vm} = state) do
    {:reply, Native.vm_snapshot(vm), state}
  end

  def handle_call({:handoff, secret, bundle_url, bridge_url, mode}, _from, %{vm: vm} = state) do
    with {:ok, snap} <- Native.vm_snapshot(vm),
         {:ok, signed} <- Yuai.sign_snapshot(snap, secret) do
      envelope = %{
        "version" => 1,
        "bundle_url" => bundle_url,
        "snapshot" => Base.encode64(signed),
        "bridge_url" => bridge_url,
        "mode" => mode || "hydrate"
      }

      {:reply, {:ok, envelope}, state}
    else
      err -> {:reply, err, state}
    end
  end

  def handle_call({:handle_bridge_batch, requests_or_envelope}, _from, %{sources: sources} = state) do
    requests =
      cond do
        is_list(requests_or_envelope) -> requests_or_envelope
        is_map(requests_or_envelope) -> Map.get(requests_or_envelope, "requests") || Map.get(requests_or_envelope, :requests) || []
        true -> []
      end

    responses =
      Enum.flat_map(requests, fn req ->
        op = field(req, "op")

        case op do
          op when op in ["subscribe", "refresh"] ->
            source_name = field(req, "source")
            query_name = field(req, "query")
            demand_id = field(req, "demand_id")
            kind = field(req, "kind")
            args = field(req, "args") || %{}
            src = Map.get(sources, source_name)

            fun =
              cond do
                is_nil(src) -> nil
                kind == "stream" -> Map.get(src.streams, query_name) || Map.get(src.queries, query_name)
                true -> Map.get(src.queries, query_name) || Map.get(src.streams, query_name)
              end

            {ok, val} = invoke_handler(fun, args, "Unbound query #{source_name}.#{query_name}")

            [
              %{
                "type" => "data_result",
                "demand_id" => demand_id,
                "ok" => ok,
                "value" => val
              }
            ]

          "command" ->
            source_name = field(req, "source")
            command_name = field(req, "command")
            command_id = field(req, "command_id")
            args = field(req, "args") || %{}
            src = Map.get(sources, source_name)
            fun = src && Map.get(src.commands, command_name)
            {ok, val} = invoke_handler(fun, args, "Unbound command #{source_name}.#{command_name}")

            [
              %{
                "type" => "command_result",
                "command_id" => command_id,
                "ok" => ok,
                "value" => val
              }
            ]

          _ ->
            []
        end
      end)

    {:reply, %{"responses" => responses}, state}
  end

  def handle_call({:user_event, node_id, event, payload}, _from, %{vm: vm, sources: sources} = state) do
    msg = JSON.encode!(%{"type" => "user_event", "node_id" => node_id, "event" => event, "payload" => payload})
    case Native.vm_dispatch(vm, msg) do
      {:ok, batch} ->
        resolve_batch(vm, sources, batch)
        {:reply, :ok, state}

      err ->
        {:reply, err, state}
    end
  end

  def handle_call({:push_stream_delta, demand_id, op, value}, _from, %{vm: vm, sources: sources} = state) do
    payload = %{
      "type" => "stream_delta",
      "demand_id" => demand_id,
      "op" => op,
      "value" => value
    }

    case Native.vm_dispatch(vm, JSON.encode!(payload)) do
      {:ok, batch} ->
        resolve_batch(vm, sources, batch)
        {:reply, {:ok, Yuai.format_sse_frame(payload)}, state}

      err ->
        {:reply, err, state}
    end
  end

  def handle_call({:set_target, target}, _from, %{vm: vm, sources: sources} = state) do
    case Native.vm_set_target(vm, JSON.encode!(target)) do
      {:ok, batch} ->
        resolve_batch(vm, sources, batch)
        {:reply, :ok, state}

      err ->
        {:reply, err, state}
    end
  end

  defp resolve_batch(_vm, _sources, ""), do: :ok
  defp resolve_batch(vm, sources, batch_json), do: do_resolve(vm, sources, batch_json, 8)

  defp do_resolve(_vm, _sources, _json, 0), do: :ok
  defp do_resolve(vm, sources, batch_json, rounds_left) do
    case JSON.decode(batch_json) do
      {:ok, batch} when is_map(batch) ->
        next_after_cmds =
          Enum.reduce(Map.get(batch, "commands", []), "", fn cmd, _acc ->
            src = Map.get(sources, cmd["source"])
            fun = src && Map.get(src.commands, cmd["command"])
            {ok, val} = invoke_handler(fun, cmd["args"] || %{}, "Unbound command #{cmd["source"]}.#{cmd["command"]}")
            msg = JSON.encode!(%{"type" => "command_result", "command_id" => cmd["command_id"], "ok" => ok, "value" => val})
            case Native.vm_dispatch(vm, msg) do
              {:ok, b} -> b
              _ -> ""
            end
          end)

        next_after_demands =
          Enum.reduce(Map.get(batch, "demands", []), next_after_cmds, fn d, acc ->
            if d["op"] in ["subscribe", "refresh"] do
              src = Map.get(sources, d["source"])
              fun =
                cond do
                  is_nil(src) -> nil
                  d["kind"] == "stream" -> Map.get(src.streams, d["query"]) || Map.get(src.queries, d["query"])
                  true -> Map.get(src.queries, d["query"])
                end

              if fun do
                {ok, val} = invoke_handler(fun, d["args"] || %{}, "Unbound query")
                msg = JSON.encode!(%{"type" => "data_result", "demand_id" => d["demand_id"], "ok" => ok, "value" => val})
                case Native.vm_dispatch(vm, msg) do
                  {:ok, b} -> b
                  _ -> acc
                end
              else
                acc
              end
            else
              acc
            end
          end)

        if next_after_demands != "" do
          do_resolve(vm, sources, next_after_demands, rounds_left - 1)
        else
          :ok
        end

      _ ->
        :ok
    end
  end

  defp field(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, v} -> v
      :error -> Map.get(map, String.to_atom(key))
    end
  end

  defp invoke_handler(nil, _args, missing_msg), do: {false, missing_msg}
  defp invoke_handler(fun, args, _missing_msg) do
    case fun.(args) do
      {:ok, v} -> {true, v}
      {:error, reason} -> {false, to_string(reason)}
      v -> {true, v}
    end
  rescue
    e -> {false, Exception.message(e)}
  end
end
