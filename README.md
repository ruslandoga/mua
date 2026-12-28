# Mua

[![Documentation badge](https://img.shields.io/badge/Documentation-ff69b4)](https://hexdocs.pm/mua)
[![Hex.pm badge](https://img.shields.io/badge/Package%20on%20hex.pm-informational)](https://hex.pm/packages/mua)
[![Coverage Status](https://coveralls.io/repos/github/ruslandoga/mua/badge.svg?branch=master)](https://coveralls.io/github/ruslandoga/mua?branch=master)

Mua is a minimal SMTP client for Elixir. It sends mail directly to a recipient’s mail server or through a relay. It runs in the calling process.

You can use Mua with [Bamboo](https://github.com/ruslandoga/bamboo_mua) and [Swoosh](https://hexdocs.pm/swoosh/Swoosh.Adapters.Mua.html).

## Installation

Add Mua to your dependencies in `mix.exs`. Mua requires Elixir 1.13 or later.

```elixir
defp deps do
  [
    {:mua, "~> 0.2.0"}
  ]
end
```

## Usage

Start [Mailpit](https://github.com/axllent/mailpit) to capture the example messages locally. Open [the inbox](http://localhost:8025) to see them.

```console
$ docker run -d --rm -p 127.0.0.1:1025:1025 -p 127.0.0.1:8025:8025 -e "MP_SMTP_AUTH_ACCEPT_ANY=1" -e "MP_SMTP_AUTH_ALLOW_INSECURE=1" --name mailpit axllent/mailpit
```

### Send a message

`Mua.easy_send/5` connects to the host you pass in. To look up the recipient domain’s mail servers for direct delivery, pass the domain as the host and set `mx: true`.

```elixir
message = """
Date: Mon, 25 Dec 2023 06:52:15 +0000\r
From: Mua <mua@github.com>\r
Subject: README\r
To: Mr Receiver <receiver1@mailpit.example>\r
CC: Ms Receiver <receiver2@mailpit.example>\r
\r
like and subscribe
"""

{:ok, _receipt} =
  Mua.easy_send(
    _host = "localhost",
    _mail_from = "mua@github.com",
    _rcpt_to = ["receiver1@mailpit.example", "receiver2@mailpit.example"],
    message,
    port: 1025,
    auth: [username: "username", password: "password"]
  )
```

### Run individual SMTP commands

After a STARTTLS upgrade, send `EHLO` again to find out which authentication methods the server offers over TLS.

```elixir
{:ok, socket, _banner} = Mua.connect(:tcp, "localhost", _port = 1025)
{:ok, extensions} = Mua.ehlo(socket, "github.com")

{socket, extensions} =
  if "STARTTLS" in extensions do
    {:ok, socket} = Mua.starttls(socket, "localhost")
    {:ok, extensions} = Mua.ehlo(socket, "github.com")
    {socket, extensions}
  else
    {socket, extensions}
  end

method = Mua.pick_auth_method(extensions)
:ok = Mua.auth(socket, method, username: "username", password: "password")

:ok = Mua.mail_from(socket, "mua@github.com")
:ok = Mua.rcpt_to(socket, "receiver@mailpit.example")

message =
  """
  Date: Mon, 25 Dec 2023 06:52:15 +0000\r
  From: Mua <mua@github.com>\r
  Subject: How was your day?\r
  To: Mr Receiver <receiver@mailpit.example>\r
  \r
  Mine was fine.
  """

{:ok, _receipt} = Mua.data(socket, message)
:ok = Mua.quit(socket)
:ok = Mua.close(socket)
```

## TLS and socket options

For implicit TLS, pass `protocol: :ssl` and the server's TLS port to `Mua.easy_send/5`. With the default TCP connection, Mua upgrades to TLS only if the server advertises `STARTTLS`. Use `:ssl` for TLS options in either case and `:tcp` for the initial TCP connection.

Mua verifies the server name and certificate chain by default. It uses the operating system's trusted roots when available on OTP 25 or later and falls back to the optional `castore` dependency. For a private CA, pass its root in `:cacerts` or `:cacertfile`. OTP manages the certificate file cache. If you need to trust a specific intermediate CA without its root, pass an explicit [`:partial_chain` callback](https://www.erlang.org/doc/apps/ssl/ssl.html#t:anchor_fun/0).

When connecting to an IP tuple, set `:hostname` in the TLS options to the name on the server certificate. IP literals use their own address family. For hostnames, `inet6: true` tries IPv6 first. Add `inet4: false` to disable IPv4 fallback.

TCP and TLS writes have a 30-second timeout by default. You can override `:send_timeout` and `:send_timeout_close`. An upgrade inherits the TCP send options unless you override them in `:ssl`.

## Tests

Run `mix deps.get` and `mix test` for the local tests. With Mailpit running as shown above, run `mix test --include mailpit` to include the SMTP integration tests used in CI.
