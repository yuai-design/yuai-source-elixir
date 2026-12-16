defmodule Yuai.Source do
  @moduledoc """
  Declarative binding for a Yuai `source` block's queries, streams, and commands.
  """

  defstruct queries: %{}, streams: %{}, commands: %{}

  def new, do: %__MODULE__{}

  def query(%__MODULE__{} = src, name, fun) when is_function(fun, 1) do
    %{src | queries: Map.put(src.queries, to_string(name), fun)}
  end

  def stream(%__MODULE__{} = src, name, fun) when is_function(fun, 1) do
    %{src | streams: Map.put(src.streams, to_string(name), fun)}
  end

  def command(%__MODULE__{} = src, name, fun) when is_function(fun, 1) do
    %{src | commands: Map.put(src.commands, to_string(name), fun)}
  end
end
