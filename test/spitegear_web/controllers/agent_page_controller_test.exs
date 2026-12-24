defmodule SpitegearWeb.AgentPageControllerTest do
  use SpitegearWeb.ConnCase, async: false

  alias Spitegear.Settings
  alias Spitegear.Wargear.HTTP.Login
  alias Spitegear.Wargear.HTTP.Page
  alias Spitegear.Wargear.HTTP.RateLimit

  @token "test-agent-token"
  @view "/games/view/123"

  setup do
    put_token(@token)
    on_exit(fn -> Application.delete_env(:spitegear, :agent_fetch_token) end)

    # A fresh limiter per test
    :ok = Supervisor.terminate_child(Spitegear.Supervisor, RateLimit)
    {:ok, _} = Supervisor.restart_child(Spitegear.Supervisor, RateLimit)

    {:ok, _} = Settings.put("wargear_cookie", "session=old")
    :ok
  end

  test "returns the page HTML without wargear's headers or cookies" do
    Req.Test.stub(Page, fn conn ->
      assert conn.host == "www.wargear.net"
      assert conn.request_path == @view
      assert conn.query_string == ""
      assert Plug.Conn.get_req_header(conn, "cookie") == ["session=old"]

      conn
      |> Plug.Conn.put_resp_header("set-cookie", "session=secret")
      |> Plug.Conn.put_resp_header("x-wargear", "1")
      |> Req.Test.html("<html>game</html>")
    end)

    conn = request(@view)

    assert html_response(conn, 200) == "<html>game</html>"
    assert get_resp_header(conn, "set-cookie") == []
    assert get_resp_header(conn, "x-wargear") == []
  end

  test "fetches the log page with the log snapshot query" do
    Req.Test.stub(Page, fn conn ->
      assert conn.request_path == "/games/log/123"
      assert conn.query_string == "showsetup=1&showips="
      Req.Test.html(conn, "log")
    end)

    assert html_response(request("/games/log/123"), 200) == "log"
  end

  test "refuses a missing or wrong token" do
    stub_unreachable()

    for header <- [nil, "Bearer wrong", "Bearer ", @token, "Basic #{@token}"] do
      assert json_response(request(@view, header), 401) == %{"error" => "unauthorized"}
    end
  end

  test "refuses every request when the token is unset or blank" do
    stub_unreachable()

    for token <- [nil, "", "   "] do
      put_token(token)

      for header <- [nil, "Bearer ", "Bearer #{token}", "Bearer #{@token}"] do
        assert request(@view, header).status == 401
      end
    end
  end

  test "rejects paths that are not allowed" do
    stub_unreachable()

    paths = [
      "",
      "/games/view/",
      "/games/view/abc",
      "/games/view/12a",
      "/games/view/123/",
      "/games/view/123\n",
      "/games/view/123?x=1",
      "/games/view/123#x",
      "/games/view/../../player/logout",
      "/games/view/%31",
      "/games/join/123",
      "/games/log/123?showips=1",
      "games/view/123",
      "//evil.example/games/view/123",
      "https://evil.example/games/view/123",
      "https://www.wargear.net/games/view/123"
    ]

    for path <- paths do
      assert json_response(request(path), 400) == %{"error" => "path not allowed"}, inspect(path)
    end
  end

  test "rejects a missing path, a list path and extra parameters" do
    stub_unreachable()

    for query <- ["", "?path[]=#{@view}", "?path=#{@view}&showips=1"] do
      conn = build_conn() |> authorize("Bearer #{@token}") |> get("/api/agent/page" <> query)
      assert conn.status == 400, query
    end
  end

  test "returns 502 when wargear fails, without retrying" do
    Req.Test.expect(Page, &Plug.Conn.send_resp(&1, 500, "secret details"))
    assert json_response(request(@view), 502) == %{"error" => "wargear request failed"}

    Req.Test.expect(Page, &Req.Test.transport_error(&1, :timeout))
    assert json_response(request(@view), 502) == %{"error" => "wargear request failed"}

    Req.Test.verify!()
  end

  test "follows a redirect on wargear.net" do
    Req.Test.expect(Page, &redirect(&1, "/games/view/456"))

    Req.Test.expect(Page, fn conn ->
      assert conn.request_path == "/games/view/456"
      Req.Test.html(conn, "moved")
    end)

    assert html_response(request(@view), 200) == "moved"
  end

  test "does not follow a redirect to another host or to plain HTTP" do
    for location <- [
          "https://evil.example/",
          "//evil.example/",
          "http://www.wargear.net/games/view/123"
        ] do
      Req.Test.expect(Page, &redirect(&1, location))
      assert request(@view).status == 502, location
    end

    Req.Test.verify!()
  end

  describe "expired session" do
    setup do
      System.put_env("WARGEAR_USERNAME", "user")
      System.put_env("WARGEAR_PASSWORD", "password")

      on_exit(fn ->
        System.delete_env("WARGEAR_USERNAME")
        System.delete_env("WARGEAR_PASSWORD")
      end)

      Req.Test.stub(Login, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("set-cookie", "session=new; path=/")
        |> Req.Test.html("")
      end)

      :ok
    end

    test "refreshes the cookie and retries once" do
      Req.Test.expect(Page, &Req.Test.html(&1, "/player/login?login_required=1"))

      Req.Test.expect(Page, fn conn ->
        assert Plug.Conn.get_req_header(conn, "cookie") == ["session=new"]
        Req.Test.html(conn, "fresh")
      end)

      assert html_response(request(@view), 200) == "fresh"
      assert Settings.get("wargear_cookie") == "session=new"
    end

    test "handles a redirect to the login page" do
      Req.Test.expect(Page, &redirect(&1, "/player/login?login_required=1"))
      Req.Test.expect(Page, &Req.Test.html(&1, "fresh"))

      assert html_response(request(@view), 200) == "fresh"
    end

    test "returns 502 if the session is still expired after one retry" do
      Req.Test.expect(Page, 2, &Req.Test.html(&1, "login_required=1"))

      assert request(@view).status == 502
      Req.Test.verify!()
    end

    test "returns 502 if the login fails" do
      Req.Test.stub(Login, &Req.Test.transport_error(&1, :timeout))
      Req.Test.expect(Page, &Req.Test.html(&1, "login_required=1"))

      assert request(@view).status == 502
      Req.Test.verify!()
    end
  end

  test "limits requests to 30 a minute" do
    Req.Test.stub(Page, &Req.Test.html(&1, "ok"))

    # Refused requests do not count towards the limit
    for _ <- 1..40, do: request(@view, "Bearer wrong")
    for _ <- 1..40, do: request("/nope")

    for _ <- 1..30, do: assert(request(@view).status == 200)
    assert json_response(request(@view), 429) == %{"error" => "rate limit exceeded"}
  end

  test "the limit window slides" do
    for _ <- 1..30, do: assert(RateLimit.allow?(0))
    refute RateLimit.allow?(59_999)
    assert RateLimit.allow?(60_000)
  end

  defp put_token(token), do: Application.put_env(:spitegear, :agent_fetch_token, token)

  defp request(path, authorization \\ "Bearer #{@token}") do
    build_conn()
    |> authorize(authorization)
    |> get("/api/agent/page?" <> URI.encode_query(path: path))
  end

  defp authorize(conn, nil), do: conn
  defp authorize(conn, value), do: put_req_header(conn, "authorization", value)

  defp redirect(conn, location) do
    conn
    |> Plug.Conn.put_resp_header("location", location)
    |> Plug.Conn.send_resp(302, "")
  end

  defp stub_unreachable do
    Req.Test.stub(Page, fn _conn -> flunk("wargear.net must not be called") end)
  end
end
