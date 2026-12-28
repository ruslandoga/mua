# Adapted from Mint.Core.Transport.SSL at 371f4d7. Compare with Mint 1.12.1.
# https://github.com/elixir-mint/mint/blob/v1.12.1/lib/mint/core/transport/ssl.ex
defmodule Mua.SSL do
  @moduledoc false

  @default_versions [:"tlsv1.3", :"tlsv1.2"]

  def opts(address, opts \\ []) do
    if {:handshake, :hello} in opts do
      raise ArgumentError, "SMTP requires a complete TLS handshake, got handshake: :hello"
    end

    hostname(address, opts)
    |> default_opts()
    |> Keyword.merge(opts)
    |> Keyword.drop([:hostname, :timeout, :inet4, :inet6])
    |> add_verify_opts()
    |> remove_incompatible_opts()
    |> add_ciphers_opt()
  end

  defp hostname(address, opts) when is_list(opts) do
    case Keyword.fetch(opts, :hostname) do
      {:ok, hostname} ->
        hostname

      :error when is_binary(address) ->
        address

      :error ->
        raise ArgumentError, "the :hostname option is required when address is not a binary"
    end
  end

  defp add_verify_opts(opts) do
    verify = Keyword.get(opts, :verify)

    if verify == :verify_peer do
      opts
      |> add_cacerts()
      |> add_customize_hostname_check()
    else
      opts
    end
  end

  defp remove_incompatible_opts(opts) do
    # These are the TLS versions that are compatible with :reuse_sessions and :secure_renegotiate
    # If none of the compatible TLS versions are present in the transport options, then
    # :reuse_sessions and :secure_renegotiate will be removed from the transport options.
    compatible_versions = [:tlsv1, :"tlsv1.1", :"tlsv1.2"]
    versions_opt = Keyword.get(opts, :versions, [])

    if Enum.any?(compatible_versions, &(&1 in versions_opt)) do
      opts
    else
      opts
      |> Keyword.delete(:reuse_sessions)
      |> Keyword.delete(:secure_renegotiate)
    end
  end

  defp add_customize_hostname_check(opts) do
    Keyword.put_new_lazy(opts, :customize_hostname_check, fn ->
      [match_fun: hostname_match_fun()]
    end)
  end

  if System.otp_release() < "27" do
    # Older OTP versions pass IP literals as DNS names to the matcher.
    defp hostname_match_fun do
      match = :public_key.pkix_verify_hostname_match_fun(:https)

      fn
        {:dns_id, host}, {:iPAddress, bytes} ->
          case :inet.parse_strict_address(host) do
            {:ok, ip} -> ip_bytes(ip) == bytes
            {:error, _} -> :default
          end

        reference, presented ->
          match.(reference, presented)
      end
    end

    defp ip_bytes({a, b, c, d}), do: [a, b, c, d]

    defp ip_bytes({a, b, c, d, e, f, g, h}) do
      :binary.bin_to_list(<<a::16, b::16, c::16, d::16, e::16, f::16, g::16, h::16>>)
    end
  else
    defp hostname_match_fun, do: :public_key.pkix_verify_hostname_match_fun(:https)
  end

  defp add_ciphers_opt(opts) do
    Keyword.put_new_lazy(opts, :ciphers, fn ->
      versions = opts[:versions]

      # An empty list makes OTP fall back to its unfiltered defaults.
      case get_ciphers_for_versions(versions) do
        [] -> raise ArgumentError, "no supported default cipher suites for #{inspect(versions)}"
        suites -> suites
      end
    end)
  end

  @doc false
  def get_ciphers_for_versions(versions) do
    # OTP includes earlier versions in :default. TLS 1.3 suites use :any
    # because they negotiate key exchange separately. For TLS 1.2, use
    # ECDHE with authenticated encryption (RFC 9325, sections 4.1 and 4.2).
    versions
    |> Enum.flat_map(&:ssl.cipher_suites(:default, &1))
    |> Enum.uniq()
    |> :ssl.filter_cipher_suites(
      key_exchange: fn
        :any -> :"tlsv1.3" in versions
        kex -> :"tlsv1.2" in versions and kex in [:ecdhe_rsa, :ecdhe_ecdsa]
      end,
      mac: &(&1 == :aead),
      # Older OTP releases include CCM suites with shortened authentication tags.
      cipher: &(&1 not in [:aes_128_ccm_8, :aes_256_ccm_8])
    )
  end

  defp default_opts(hostname) do
    # TODO: Add revocation check

    # Note: the :ciphers option is added once the :versions option
    # has been merged with the user-specified value
    [
      server_name_indication: String.to_charlist(hostname),
      versions: versions(),
      verify: :verify_peer,
      depth: 4,
      secure_renegotiate: true,
      reuse_sessions: true
    ]
  end

  @doc false
  def versions do
    available_versions = :ssl.versions()[:available]
    versions = Enum.filter(@default_versions, &(&1 in available_versions))

    # Remove buggy TLS 1.3 versions
    if version() < [10, 0] do
      versions -- [:"tlsv1.3"]
    else
      versions
    end
  end

  defp add_cacerts(opts) do
    if Keyword.has_key?(opts, :cacertfile) or Keyword.has_key?(opts, :cacerts) do
      opts
    else
      try do
        Keyword.put(opts, :cacerts, :public_key.cacerts_get())
      rescue
        _ -> Keyword.put(opts, :cacertfile, default_cacertfile!())
      end
    end
  end

  if Code.ensure_loaded?(CAStore) do
    defp default_cacertfile!, do: CAStore.file_path()
  else
    defp default_cacertfile! do
      raise """
      default CA trust store not available; please add `:castore` to your project's \
      dependencies or specify the trust store using the :cacertfile/:cacerts option \
      within :ssl options list. From OTP 25, you can also use:

        * :public_key.cacerts_get/0 to get certificates that you loaded from files or
        * from the OS with :public_key.cacerts_load/0,1

      See: https://www.erlang.org/blog/my-otp-25-highlights/#ca-certificates-can-be-fetched-from-the-os-standard-place
      """
    end
  end

  @doc false
  def version do
    Application.spec(:ssl, :vsn)
    |> List.to_string()
    |> String.split(".")
    |> Enum.map(&String.to_integer/1)
  end
end
