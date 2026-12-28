defmodule Mua.TransportTest do
  use ExUnit.Case, async: true

  @ipv4 {127, 0, 0, 1}
  @ipv6 {0, 0, 0, 0, 0, 0, 0, 1}
  @timeout :timer.seconds(2)

  test "TCP sends time out and close the socket by default" do
    opts = connect(listen(@ipv4), @ipv4, [])
    assert opts[:send_timeout] == 30_000
    assert opts[:send_timeout_close]
  end

  test "TCP respects explicit send options" do
    opts = [inet_backend: :inet, send_timeout: 5000, send_timeout_close: false]
    actual = connect(listen(@ipv4), "127.0.0.1", opts)
    assert actual[:send_timeout] == 5000
    assert actual[:send_timeout_close] == false
  end

  test "TCP rejects the socket backend before connecting" do
    listener = listen(@ipv4)
    {:ok, port} = :inet.port(listener)

    assert_raise ArgumentError, ~r/inet_backend: :inet/, fn ->
      Mua.connect(:tcp, @ipv4, port, [inet_backend: :socket], @timeout)
    end

    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
  end

  test "IPv4 literals ignore address family preferences for hostnames" do
    listener = listen(@ipv4)

    for host <- [@ipv4, "127.0.0.1"] do
      connect(listener, host, inet6: true, inet4: false)
    end
  end

  {:ok, interfaces} = :inet.getifaddrs()

  unless Enum.any?(interfaces, fn {_, opts} -> {:addr, @ipv6} in opts end) do
    @tag skip: "IPv6 loopback is unavailable"
  end

  test "IPv6 literals work without opting into IPv6 for hostnames" do
    listener = listen(@ipv6)

    for host <- [@ipv6, "::1"] do
      connect(listener, host, inet6: false)
    end
  end

  test "inet4: false disables IPv4 fallback for hostnames" do
    listener = listen(@ipv4)
    {:ok, port} = :inet.port(listener)

    assert {:error, %Mua.TransportError{}} =
             Mua.connect(:tcp, "localhost", port, [inet6: true, inet4: false], @timeout)

    assert {:error, :timeout} = :gen_tcp.accept(listener, 0)
    connect(listener, "localhost", inet6: true)
  end

  defp listen(ip) do
    {:ok, listener} = :gen_tcp.listen(0, ip: ip, active: false, mode: :binary, packet: :line)
    listener
  end

  defp connect(listener, host, opts) do
    {:ok, port} = :inet.port(listener)

    server =
      Task.async(fn ->
        {:ok, peer} = :gen_tcp.accept(listener, @timeout)
        :ok = :gen_tcp.send(peer, "220 ready\r\n")
        assert {:ok, "NOOP\r\n"} = :gen_tcp.recv(peer, 0, @timeout)
        :ok = :gen_tcp.send(peer, "250 OK\r\n")
        assert {:error, :closed} = :gen_tcp.recv(peer, 0, @timeout)
      end)

    assert {:ok, socket, _} = Mua.connect(:tcp, host, port, opts, @timeout)
    assert is_port(socket)
    {:ok, actual} = :inet.getopts(socket, [:send_timeout, :send_timeout_close])
    assert :ok = Mua.noop(socket, @timeout)
    assert :ok = Mua.close(socket)
    Task.await(server)
    actual
  end
end
