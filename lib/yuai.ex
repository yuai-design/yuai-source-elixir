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
end
