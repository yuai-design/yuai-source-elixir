defmodule YuaiSource.MixProject do
  use Mix.Project

  def project do
    [
      app: :yuai_source,
      version: "0.1.0",
      elixir: "~> 1.18",
      compilers: [:yuai_nif | Mix.compilers()],
      start_permanent: Mix.env() == :prod,
      deps: []
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end
end

defmodule Mix.Tasks.Compile.YuaiNif do
  use Mix.Task.Compiler

  @impl true
  def run(_args) do
    priv_dir = Path.join([Mix.Project.app_path(), "priv"])
    File.mkdir_p!(priv_dir)
    out = Path.join(priv_dir, "yuai_nif.so")
    src = Path.expand("c_src/yuai_nif.c")
    erts_inc = Path.join([:code.root_dir(), "erts-#{:erlang.system_info(:version)}", "include"])
    lib_dir = System.get_env("YUAI_LIB_DIR") || Path.expand("../yuai/target/release")

    os_flags =
      case :os.type() do
        {:unix, :darwin} -> ["-dynamiclib", "-undefined", "dynamic_lookup"]
        _ -> ["-shared"]
      end

    args =
      ["-O2", "-fPIC"] ++
        os_flags ++
        [
          "-I#{erts_inc}",
          "-L#{lib_dir}",
          "-Wl,-rpath,#{lib_dir}",
          src,
          "-lyuai",
          "-o",
          out
        ]

    case System.cmd("cc", args, stderr_to_stdout: true) do
      {_output, 0} ->
        {:ok, []}

      {output, code} ->
        Mix.raise("Failed to compile yuai_nif.c (exit #{code}):\n#{output}")
    end
  end
end
