# Physics runs inside the VM (Rustler NIF): room and channel tests need no extra service.
# `mix test --include load` adds the 100-room load test.
ExUnit.start(exclude: [:load])
Ecto.Adapters.SQL.Sandbox.mode(PhoenixApp.Repo, :manual)
