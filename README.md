# yuai-source-elixir

Elixir / BEAM source host SDK for [Yuai](https://github.com/yuai-design/yuai), using an automatic C NIF against `libyuai` and an OTP `GenServer` (`Yuai.Host`).

## Usage

```elixir
{:ok, bundle} = Yuai.compile(File.read!("app.yuai"))

greeter =
  Yuai.Source.new()
  |> Yuai.Source.query(:greeting, fn %{"name" => name} -> "Hello #{name}" end)
  |> Yuai.Source.command(:rename, fn %{"next" => next} -> "Hi #{next}" end)

{:ok, host} = Yuai.Host.start_link(bundle: bundle, sources: %{"Greeter" => greeter})
{:ok, tree} = Yuai.Host.tree_snapshot(host)
```

## Testing

```bash
mix test
```
