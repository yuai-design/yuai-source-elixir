defmodule Yuai do
  @moduledoc """
  Elixir source host SDK for Yuai over `libyuai` via a BEAM NIF.
  """

  alias Yuai.Native

  def default_web_target do
    %{
      "port" => "web",
      "form" => "desktop",
      "scheme" => "light",
      "width" => 1280,
      "capabilities" => ["hover", "pointer", "rich_layout"]
    }
  end

  def compile(source) when is_binary(source), do: Native.compile(source)
  def sign_snapshot(snap, secret), do: Native.snapshot_sign(snap, secret)
  def verify_snapshot(signed, secret), do: Native.snapshot_verify(signed, secret)

  @doc """
  Format a `yuai-wire/v1` `BridgeResponse` map as an SSE frame (`event: yuai`).
  """
  def format_sse_frame(response) when is_map(response) do
    "event: yuai\ndata: #{JSON.encode!(response)}\n\n"
  end
end
