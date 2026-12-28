defmodule MuaTest do
  use ExUnit.Case, async: true

  describe "SMTP command arguments" do
    setup do
      host = {127, 0, 0, 1}
      {:ok, listener} = :gen_tcp.listen(0, mode: :binary, ip: host, active: false)
      {:ok, port} = :inet.port(listener)
      {:ok, host: host, port: port, listener: listener}
    end

    test "easy_send checks the entire envelope before connecting", ctx do
      sender = "sender@example.com"
      recipient = "recipient@example.com"
      opts = [port: ctx.port, timeout: 100]

      assert_raise ArgumentError, ~r/CR or LF/, fn ->
        Mua.easy_send(ctx.host, sender <> "\r\n" <> recipient, [recipient], "body")
      end

      for newline <- ["\r", "\n", "\r\n"] do
        assert_raise ArgumentError, ~r/CR or LF/, fn ->
          Mua.easy_send(ctx.host, sender <> newline, [recipient], "body", opts)
        end

        assert_raise ArgumentError, ~r/CR or LF/, fn ->
          Mua.easy_send(
            ctx.host,
            sender,
            [recipient, "<other@example.com#{newline}>"],
            "body",
            opts
          )
        end
      end

      assert {:error, :timeout} = :gen_tcp.accept(ctx.listener, 0)
    end

    test "invalid TLS options fail before sending STARTTLS", ctx do
      {:ok, socket} = :gen_tcp.connect(ctx.host, ctx.port, mode: :binary, active: false)
      {:ok, peer} = :gen_tcp.accept(ctx.listener)

      assert_raise ArgumentError, ~r/no supported default cipher suites/, fn ->
        Mua.starttls(socket, "localhost", [versions: [:"tlsv1.1"]], 1000)
      end

      assert_raise ArgumentError, ~r/complete TLS handshake/, fn ->
        Mua.starttls(socket, "localhost", [handshake: :hello], 1000)
      end

      :ok = :gen_tcp.shutdown(socket, :write)
      assert {:error, :closed} = :gen_tcp.recv(peer, 0, 1000)
    end

    test "low-level commands reject line breaks without writing to the socket", ctx do
      {:ok, socket} = :gen_tcp.connect(ctx.host, ctx.port, mode: :binary, active: false)
      {:ok, peer} = :gen_tcp.accept(ctx.listener)

      for command <- [&Mua.mail_from/3, &Mua.rcpt_to/3, &Mua.vrfy/3, &Mua.helo/3, &Mua.ehlo/3],
          newline <- ["\r", "\n", "\r\n"] do
        assert_raise ArgumentError, ~r/CR or LF/, fn ->
          command.(socket, "example.com#{newline}", 100)
        end
      end

      assert_raise ArgumentError, ~r/CR or LF/, fn ->
        Mua.rcpt_to(socket, "<recipient@example.com\r\n>", 100)
      end

      :ok = :gen_tcp.shutdown(socket, :write)
      assert {:error, :closed} = :gen_tcp.recv(peer, 0, 1000)
    end
  end

  describe "pick_auth_method/1" do
    test "no AUTH extension" do
      extensions = [
        "SIZE 35882577",
        "8BITMIME",
        "STARTTLS",
        "ENHANCEDSTATUSCODES",
        "PIPELINING",
        "CHUNKING",
        "SMTPUTF8"
      ]

      assert Mua.pick_auth_method(extensions) == nil
    end

    test "no supported AUTH method" do
      extensions = [
        "SIZE 35882577",
        "8BITMIME",
        "AUTH XOAUTH2 PLAIN-CLIENTTOKEN OAUTHBEARER XOAUTH",
        "ENHANCEDSTATUSCODES",
        "PIPELINING",
        "CHUNKING",
        "SMTPUTF8"
      ]

      assert Mua.pick_auth_method(extensions) == nil
    end

    test "PLAIN" do
      extensions = [
        "SIZE 35882577",
        "8BITMIME",
        "AUTH PLAIN LOGIN XOAUTH2 PLAIN-CLIENTTOKEN OAUTHBEARER XOAUTH",
        "ENHANCEDSTATUSCODES",
        "PIPELINING",
        "CHUNKING",
        "SMTPUTF8"
      ]

      assert Mua.pick_auth_method(extensions) == :plain
    end

    test "LOGIN" do
      extensions = [
        "SIZE 35882577",
        "8BITMIME",
        "AUTH LOGIN PLAIN XOAUTH2 PLAIN-CLIENTTOKEN OAUTHBEARER XOAUTH",
        "ENHANCEDSTATUSCODES",
        "PIPELINING",
        "CHUNKING",
        "SMTPUTF8"
      ]

      assert Mua.pick_auth_method(extensions) == :login
    end
  end

  test "transport_error message" do
    assert Exception.message(Mua.TransportError.exception(reason: :timeout)) == "timeout"
    assert Exception.message(Mua.TransportError.exception(reason: :closed)) == "socket closed"

    assert Exception.message(Mua.TransportError.exception(reason: :nxdomain)) ==
             "non-existing domain"

    assert Exception.message(Mua.TransportError.exception(reason: :econnrefused)) ==
             "connection refused"

    assert Exception.message(Mua.TransportError.exception(reason: :mua_sad)) ==
             ":mua_sad"
  end

  test "smtp_error message" do
    assert Exception.message(Mua.SMTPError.exception(code: 123, lines: ["a\n", "b"])) == "a\nb"
  end

  test "default cipher suites match the requested TLS versions" do
    host = "smtp.example.com"
    tls12 = Mua.SSL.opts(host, versions: [:"tlsv1.2"])[:ciphers]
    tls13 = Mua.SSL.opts(host, versions: [:"tlsv1.3"])[:ciphers]

    assert Mua.SSL.opts(host)[:ciphers] == tls13 ++ tls12
    assert Enum.any?(tls12, &(&1.key_exchange == :ecdhe_rsa))
    assert Enum.any?(tls12, &(&1.key_exchange == :ecdhe_ecdsa))
    assert Enum.any?(tls13, &(&1.cipher == :aes_128_gcm))

    assert tls12 -- :ssl.cipher_suites(:default, :"tlsv1.2") == []
    assert tls13 -- :ssl.cipher_suites(:exclusive, :"tlsv1.3") == []

    for suite <- tls12 do
      assert suite.key_exchange in [:ecdhe_rsa, :ecdhe_ecdsa]
      assert suite.mac == :aead
    end

    refute Enum.any?(tls12 ++ tls13, &(&1.cipher in [:aes_128_ccm_8, :aes_256_ccm_8]))
  end

  test "explicit cipher and trust options take precedence" do
    opts = [
      ciphers: [~c"TLS_AES_128_GCM_SHA256"],
      cacertfile: "custom.pem",
      partial_chain: fn _ -> :unknown_ca end
    ]

    actual = Mua.SSL.opts("smtp.example.com", opts)
    assert Keyword.take(actual, Keyword.keys(opts)) == opts
    refute Keyword.has_key?(actual, :cacerts)
  end

  if System.otp_release() >= "25" do
    test "default ssl opts post v25" do
      assert [
               {:ciphers, _},
               {:customize_hostname_check, [match_fun: match_fun]},
               {:cacerts, cacerts},
               {:server_name_indication, ~c"smtp.gmail.com"},
               {:versions, [:"tlsv1.3", :"tlsv1.2"]},
               {:verify, :verify_peer},
               {:depth, 4},
               {:secure_renegotiate, true},
               {:reuse_sessions, true}
             ] = Mua.SSL.opts("smtp.gmail.com")

      assert String.ends_with?(
               inspect(match_fun),
               ":public_key.pkix_verify_hostname_match_fun/1>"
             )

      refute Enum.empty?(cacerts)
      assert cacerts == :public_key.cacerts_get()
    end
  end

  if System.otp_release() < "25" do
    test "default ssl opts pre v25" do
      assert [
               {:ciphers, _},
               {:customize_hostname_check, [match_fun: match_fun]},
               {:cacertfile, cacertfile},
               {:server_name_indication, ~c"smtp.gmail.com"},
               {:versions, [:"tlsv1.3", :"tlsv1.2"]},
               {:verify, :verify_peer},
               {:depth, 4},
               {:secure_renegotiate, true},
               {:reuse_sessions, true}
             ] = Mua.SSL.opts("smtp.gmail.com")

      assert String.ends_with?(
               inspect(match_fun),
               ":public_key.pkix_verify_hostname_match_fun/1>"
             )

      assert cacertfile == CAStore.file_path()
    end
  end

  test "ssl opts when host is ip addr" do
    assert_raise ArgumentError,
                 "the :hostname option is required when address is not a binary",
                 fn -> Mua.SSL.opts({127, 0, 0, 1}) end

    opts = Mua.SSL.opts({127, 0, 0, 1}, hostname: "smtp.gmail.com")
    refute Keyword.has_key?(opts, :hostname)
    assert Keyword.fetch!(opts, :server_name_indication) == ~c"smtp.gmail.com"
  end
end
