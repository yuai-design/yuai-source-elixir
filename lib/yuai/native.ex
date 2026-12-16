defmodule Yuai.Native do
  @on_load :load_nif

  def load_nif do
    path = Application.app_dir(:yuai_source, "priv/yuai_nif")
    :erlang.load_nif(String.to_charlist(path), 0)
  end

  def compile(_source), do: :erlang.nif_error(:nif_not_loaded)
  def snapshot_sign(_snap, _secret), do: :erlang.nif_error(:nif_not_loaded)
  def snapshot_verify(_signed, _secret), do: :erlang.nif_error(:nif_not_loaded)
  def vm_init_with_target(_bundle, _route_json, _target_json), do: :erlang.nif_error(:nif_not_loaded)
  def vm_restore(_bundle, _snap), do: :erlang.nif_error(:nif_not_loaded)
  def vm_dispatch(_vm, _input_json), do: :erlang.nif_error(:nif_not_loaded)
  def vm_set_target(_vm, _target_json), do: :erlang.nif_error(:nif_not_loaded)
  def vm_tree_json(_vm), do: :erlang.nif_error(:nif_not_loaded)
  def vm_snapshot(_vm), do: :erlang.nif_error(:nif_not_loaded)
end
