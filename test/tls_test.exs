defmodule Mua.TLSTest do
  use ExUnit.Case, async: true

  @ip {127, 0, 0, 1}
  @timeout :timer.seconds(3)

  setup_all do
    names = [dNSName: ~c"smtp.example.com", iPAddress: <<127, 0, 0, 1>>]
    san = {:Extension, {2, 5, 29, 17}, false, names}
    cert_opts = [key: {:namedCurve, {1, 2, 840, 10_045, 3, 1, 7}}, digest: :sha256]

    certs =
      :public_key.pkix_test_data(%{
        root: cert_opts,
        peer: [extensions: [san]] ++ cert_opts
      })

    server = [cert: certs[:cert], key: certs[:key], log_level: :none]
    client = [cacerts: Enum.uniq(certs[:cacerts]), hostname: "smtp.example.com", log_level: :none]
    {:ok, server: server, client: client}
  end

  test "direct TLS verifies the requested name and sets a send timeout", ctx do
    {port, server} =
      serve(fn tcp ->
        {:ok, tls} = :ssl.handshake(tcp, ctx.server, @timeout)
        :ok = :ssl.send(tls, "220 ready\r\n")
        assert {:error, :closed} = :ssl.recv(tls, 0, @timeout)
      end)

    opts = [inet_backend: :socket] ++ ctx.client
    assert {:ok, socket, _} = Mua.connect(:ssl, @ip, port, opts, @timeout)
    assert_send_options(socket, 30_000, true)
    Mua.close(socket)
    Task.await(server)
  end

  test "STARTTLS verifies an IP subject alternative name and respects send options", ctx do
    {port, server} =
      serve(fn tcp ->
        :ok = :gen_tcp.send(tcp, "220 ready\r\n")
        accept_upgrade(tcp)
        {:ok, tls} = :ssl.handshake(tcp, ctx.server, @timeout)
        assert {:ok, "NOOP\r\n"} = :ssl.recv(tls, 0, @timeout)
        :ok = :ssl.send(tls, "250 OK\r\n")
        assert {:error, :closed} = :ssl.recv(tls, 0, @timeout)
      end)

    {:ok, socket, _} = Mua.connect(:tcp, @ip, port, [], @timeout)

    opts =
      Keyword.delete(ctx.client, :hostname) ++ [send_timeout: 5000, send_timeout_close: false]

    assert {:ok, tls} = Mua.starttls(socket, "127.0.0.1", opts, @timeout)
    assert_send_options(tls, 5000, false)
    assert :ok = Mua.noop(tls, @timeout)
    Mua.close(tls)
    Task.await(server)
  end

  test "rejects a mismatched name and a trust store containing only the server certificate",
       ctx do
    for override <- [[hostname: "other.example.com"], [cacerts: [ctx.server[:cert]]]] do
      {port, server} =
        serve(fn tcp ->
          assert {:error, _} = :ssl.handshake(tcp, ctx.server, @timeout)
        end)

      opts = Keyword.merge(ctx.client, override) ++ [versions: [:"tlsv1.2"]]

      assert {:error, %Mua.TransportError{reason: {:tls_alert, _}}} =
               Mua.connect(:ssl, @ip, port, opts, @timeout)

      Task.await(server)
    end
  end

  test "invalid TLS options fail before sending STARTTLS" do
    {port, server} =
      serve(fn tcp ->
        :ok = :gen_tcp.send(tcp, "220 ready\r\n")
        assert {:ok, "NOOP\r\n"} = :gen_tcp.recv(tcp, 0, @timeout)
        :ok = :gen_tcp.send(tcp, "250 OK\r\n")
      end)

    {:ok, socket, _} = Mua.connect(:tcp, @ip, port, [], @timeout)

    assert_raise ArgumentError, ~r/no supported default cipher suites/, fn ->
      Mua.starttls(socket, "localhost", [versions: [:"tlsv1.1"]], @timeout)
    end

    assert_raise ArgumentError, ~r/complete TLS handshake/, fn ->
      Mua.starttls(socket, "localhost", [handshake: :hello], @timeout)
    end

    assert :ok = Mua.noop(socket, @timeout)
    Mua.close(socket)
    Task.await(server)
  end

  test "failed TLS setup after a 220 response closes the TCP socket" do
    {port, server} =
      serve(fn tcp ->
        :ok = :gen_tcp.send(tcp, "220 ready\r\n")
        accept_upgrade(tcp)
        assert {:error, :closed} = :gen_tcp.recv(tcp, 0, @timeout)
      end)

    {:ok, socket, _} = Mua.connect(:tcp, @ip, port, [], @timeout)

    assert {:error, %Mua.TransportError{}} =
             Mua.starttls(socket, "localhost", [verify: :invalid], @timeout)

    Task.await(server)
  end

  test "easy_send closes the connection when building the TLS options raises" do
    {port, server} =
      serve(fn tcp ->
        advertise_upgrade(tcp)
        assert {:error, :closed} = :gen_tcp.recv(tcp, 0, @timeout)
      end)

    assert_raise ArgumentError, ~r/complete TLS handshake/, fn ->
      Mua.easy_send("127.0.0.1", "sender@example.com", ["reader@example.org"], "hello",
        port: port,
        ssl: [handshake: :hello],
        timeout: @timeout
      )
    end

    Task.await(server)
  end

  test "easy_send closes the upgraded socket when the second EHLO fails", ctx do
    {port, server} =
      serve(fn tcp ->
        advertise_upgrade(tcp)
        accept_upgrade(tcp)
        {:ok, tls} = :ssl.handshake(tcp, ctx.server, @timeout)
        assert {:ok, "EHLO example.com\r\n"} = :ssl.recv(tls, 0, @timeout)
        :ok = :ssl.send(tls, "550 rejected\r\n")
        assert {:error, :closed} = :ssl.recv(tls, 0, @timeout)
      end)

    assert {:error, %Mua.SMTPError{code: 550}} =
             Mua.easy_send(@ip, "sender@example.com", ["reader@example.org"], "hello",
               port: port,
               ssl: ctx.client,
               timeout: @timeout
             )

    Task.await(server)
  end

  defp assert_send_options(socket, timeout, close?) do
    {:ok, opts} = :ssl.getopts(socket, [:send_timeout, :send_timeout_close])
    assert opts[:send_timeout] == timeout
    assert opts[:send_timeout_close] == close?
  end

  defp advertise_upgrade(tcp) do
    :ok = :gen_tcp.send(tcp, "220 ready\r\n")
    assert {:ok, "EHLO example.com\r\n"} = :gen_tcp.recv(tcp, 0, @timeout)
    :ok = :gen_tcp.send(tcp, "250-localhost\r\n250 STARTTLS\r\n")
  end

  defp accept_upgrade(tcp) do
    assert {:ok, "STARTTLS\r\n"} = :gen_tcp.recv(tcp, 0, @timeout)
    :ok = :gen_tcp.send(tcp, "220 begin TLS\r\n")
  end

  defp serve(session) do
    {:ok, listener} = :gen_tcp.listen(0, ip: @ip, mode: :binary, active: false, packet: :line)
    {:ok, port} = :inet.port(listener)

    server =
      Task.async(fn ->
        {:ok, tcp} = :gen_tcp.accept(listener, @timeout)
        :gen_tcp.close(listener)
        session.(tcp)
      end)

    {port, server}
  end
end
