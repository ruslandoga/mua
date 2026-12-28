defmodule Mua.ReplySizeTest do
  use ExUnit.Case, async: true

  test "each reply gets 100,000 bytes including codes and line endings" do
    {port, server} =
      serve(fn socket ->
        :ok = :gen_tcp.send(socket, line("220 ", 100_000))
        prefix = List.duplicate(line("250-"), 199)

        for size <- [500, 501] do
          assert {:ok, "NOOP\r\n"} = :gen_tcp.recv(socket, 0, :timer.seconds(2))
          :ok = :gen_tcp.send(socket, [prefix, line("250 ", size)])
        end
      end)

    {:ok, socket, banner} =
      Mua.connect(:tcp, {127, 0, 0, 1}, port, [buffer: 4096], :timer.seconds(2))

    assert byte_size(banner) == 100_000
    assert :ok = Mua.noop(socket, :timer.seconds(2))

    assert {:error, %Mua.TransportError{reason: :reply_too_large} = error} =
             Mua.noop(socket, :timer.seconds(2))

    assert Exception.message(error) == "SMTP reply is too large"
    Task.await(server)
  end

  test "a continuation at the limit leaves no room for a final line" do
    {port, server} = serve(&:gen_tcp.send(&1, List.duplicate(line("220-"), 200)))

    assert {:error, %Mua.TransportError{reason: :reply_too_large}} =
             Mua.easy_send("127.0.0.1", "me@example.org", ["you@example.org"], "Hi",
               port: port,
               timeout: :timer.seconds(2)
             )

    Task.await(server)
  end

  test "an unfinished line cannot be accepted as a complete banner" do
    {port, server} = serve(&:gen_tcp.send(&1, ["220 ", :binary.copy("x", 99_997)]))

    assert {:error, %Mua.TransportError{reason: :reply_too_large}} =
             Mua.connect(:tcp, {127, 0, 0, 1}, port, [], :timer.seconds(2))

    Task.await(server)
  end

  test "a timeout while reading a reply closes the connection" do
    {port, server} =
      serve(fn socket ->
        :ok = :gen_tcp.send(socket, "220 ready\r\n")
        assert {:ok, "NOOP\r\n"} = :gen_tcp.recv(socket, 0, :timer.seconds(2))
        :ok = :gen_tcp.send(socket, "250-first line\r\n")
      end)

    {:ok, socket, _} = Mua.connect(:tcp, {127, 0, 0, 1}, port, [], :timer.seconds(2))
    assert {:error, %Mua.TransportError{reason: :timeout}} = Mua.noop(socket, 100)
    Task.await(server)
  end

  defp line(prefix, size \\ 500), do: [prefix, :binary.copy("x", size - 6), "\r\n"]

  defp serve(send_replies) do
    opts = [mode: :binary, ip: {127, 0, 0, 1}, active: false, packet: :line]
    {:ok, listener} = :gen_tcp.listen(0, opts)
    {:ok, port} = :inet.port(listener)

    server =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, :timer.seconds(2))
        send_replies.(socket)
        assert {:error, :closed} = :gen_tcp.recv(socket, 0, :timer.seconds(2))
      end)

    {port, server}
  end
end
