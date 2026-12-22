defmodule PhoenixAppWeb.PageControllerTest do
  use PhoenixAppWeb.ConnCase, async: true

  test "GET / serves the client shell", %{conn: conn} do
    conn = get(conn, ~p"/")
    body = html_response(conn, 200)
    assert body =~ "Postamt"
    # either the built shell or the "not built" hint, never a crash
    assert body =~ "/assets/app.js" or body =~ "not built"
  end
end
