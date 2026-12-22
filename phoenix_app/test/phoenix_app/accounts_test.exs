defmodule PhoenixApp.AccountsTest do
  use PhoenixApp.DataCase

  alias PhoenixApp.Accounts

  defp user!(nick, pw \\ "secret-pass-1") do
    {:ok, u} = Accounts.register(%{"nick" => nick, "password" => pw})
    u
  end

  test "register validates nick and password" do
    assert {:error, cs} = Accounts.register(%{"nick" => "", "password" => "secret-pass-1"})
    assert errors_on(cs).nick != []
    assert {:error, cs} = Accounts.register(%{"nick" => "Ok", "password" => "short"})
    assert errors_on(cs).password != []
  end

  test "nick is unique ignoring case and password is hashed" do
    u = user!("Mike")
    refute u.password_hash == "secret-pass-1"
    assert {:error, cs} = Accounts.register(%{"nick" => "MIKE", "password" => "secret-pass-1"})
    assert errors_on(cs).nick != []
  end

  test "authenticate accepts the right password, any nick case" do
    u = user!("Jack")
    assert {:ok, %{id: id}} = Accounts.authenticate("jack", "secret-pass-1")
    assert id == u.id
    assert {:error, :invalid_credentials} = Accounts.authenticate("jack", "wrong-pass-11")
    assert {:error, :invalid_credentials} = Accounts.authenticate("nobody", "secret-pass-1")
  end

  test "tokens round-trip and reject garbage" do
    u = user!("Zombie")
    assert {:ok, %{id: id}} = Accounts.verify_token(Accounts.sign_token(u))
    assert id == u.id
    assert :error = Accounts.verify_token("garbage")
    assert :error = Accounts.verify_token(nil)
  end

  test "record_match adds scores for accounts (incl. early leavers), skips guests" do
    a = user!("Alpha")
    b = user!("Bravo")
    settings = %{duration_ms: 180_000, map: "test.map"}

    rows = [
      %{place: 1, player: "u1", nick: "Alpha", score: 300, clean: 3, left: false},
      %{place: 2, player: "gX", nick: "Guest", score: 200, clean: 2, left: false},
      %{place: 3, player: "u2", nick: "Bravo", score: 50, clean: 0, left: true}
    ]

    users = %{"u1" => a.id, "u2" => b.id}
    assert {:ok, totals} = Accounts.record_match("ABCDE", settings, rows, users)
    assert totals == %{a.id => 300, b.id => 50}

    assert {:ok, totals} = Accounts.record_match("ABCDE", settings, rows, users)
    assert totals == %{a.id => 600, b.id => 100}
    assert Accounts.total_points(a.id) == 600
  end

  test "record_match with only guests writes nothing" do
    rows = [%{place: 1, player: "gX", nick: "G", score: 10, clean: 1, left: false}]
    assert {:ok, %{}} = Accounts.record_match("ABCDE", %{duration_ms: 1, map: "m"}, rows, %{})
    assert Repo.aggregate(PhoenixApp.Accounts.MatchRecord, :count) == 0
  end
end
