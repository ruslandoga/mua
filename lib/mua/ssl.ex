# Adapted from Mint.Core.Transport.SSL at 371f4d7. Compare with Mint 1.12.1.
# https://github.com/elixir-mint/mint/blob/v1.12.1/lib/mint/core/transport/ssl.ex
defmodule Mua.SSL do
  @moduledoc false
  require Record

  @default_versions [:"tlsv1.3", :"tlsv1.2"]

  Record.defrecordp(
    :certificate,
    :Certificate,
    Record.extract(:Certificate, from_lib: "public_key/include/OTP-PUB-KEY.hrl")
  )

  Record.defrecordp(
    :tbs_certificate,
    :OTPTBSCertificate,
    Record.extract(:OTPTBSCertificate, from_lib: "public_key/include/OTP-PUB-KEY.hrl")
  )

  def opts(address, opts \\ []) do
    hostname(address, opts)
    |> default_opts()
    |> Keyword.merge(opts)
    |> Keyword.drop([:timeout, :inet6])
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
      |> add_partial_chain_fun()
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
    match_fun = :public_key.pkix_verify_hostname_match_fun(:https)
    Keyword.put_new(opts, :customize_hostname_check, match_fun: match_fun)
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
        _ ->
          raise_on_missing_castore!()
          Keyword.put(opts, :cacertfile, CAStore.file_path())
      end
    end
  end

  defp add_partial_chain_fun(opts) do
    if Keyword.has_key?(opts, :partial_chain) do
      opts
    else
      case Keyword.fetch(opts, :cacerts) do
        {:ok, cacerts} ->
          cacerts = decode_cacerts(cacerts)
          fun = &partial_chain(cacerts, &1)
          Keyword.put(opts, :partial_chain, fun)

        :error ->
          path = Keyword.fetch!(opts, :cacertfile)
          cacerts = get_cacertfile(path)
          fun = &partial_chain(cacerts, &1)
          Keyword.put(opts, :partial_chain, fun)
      end
    end
  end

  defp get_cacertfile(path) do
    if Application.get_env(:mua, :persistent_term) do
      case :persistent_term.get({:mua, {:cacertfile, path}}, :error) do
        {:ok, cacerts} ->
          cacerts

        :error ->
          cacerts = decode_cacertfile(path)
          :persistent_term.put({:mua, {:cacertfile, path}}, {:ok, cacerts})
          cacerts
      end
    else
      decode_cacertfile(path)
    end
  end

  defp decode_cacertfile(path) do
    File.read!(path)
    |> :public_key.pem_decode()
    |> Enum.filter(&match?(certificate(signature: :not_encrypted), &1))
    |> Enum.map(&:public_key.pem_entry_decode/1)
  end

  defp decode_cacerts(certs) do
    Enum.map(certs, fn
      cert when is_binary(cert) -> :public_key.pkix_decode_cert(cert, :plain)
      {:cert, _, otp_certificate} -> otp_certificate
    end)
  end

  def partial_chain(cacerts, certs) do
    # TODO: Shim this with OTP 21.1 implementation?

    certs =
      certs
      |> Enum.map(&{&1, :public_key.pkix_decode_cert(&1, :plain)})
      |> Enum.drop_while(&cert_expired?/1)

    trusted =
      Enum.find_value(certs, fn {der, cert} ->
        trusted? =
          Enum.find(cacerts, fn cacert ->
            extract_public_key_info(cacert) == extract_public_key_info(cert)
          end)

        if trusted?, do: der
      end)

    if trusted do
      {:trusted_ca, trusted}
    else
      :unknown_ca
    end
  end

  defp cert_expired?({_der, cert}) do
    now = DateTime.utc_now()
    {not_before, not_after} = extract_validity(cert)

    DateTime.compare(now, not_before) == :lt or
      DateTime.compare(now, not_after) == :gt
  end

  defp extract_validity(cert) do
    {:Validity, not_before, not_after} =
      cert
      |> certificate(:tbsCertificate)
      |> tbs_certificate(:validity)

    {to_datetime!(not_before), to_datetime!(not_after)}
  end

  defp extract_public_key_info(cert) do
    cert
    |> certificate(:tbsCertificate)
    |> tbs_certificate(:subjectPublicKeyInfo)
  end

  defp to_datetime!({:utcTime, time}) do
    "20#{time}"
    |> to_datetime!()
  end

  defp to_datetime!({:generalTime, time}) do
    time
    |> to_string()
    |> to_datetime!()
  end

  defp to_datetime!(
         <<year::binary-size(4), month::binary-size(2), day::binary-size(2), hour::binary-size(2),
           minute::binary-size(2), second::binary-size(2), "Z"::binary>>
       ) do
    {:ok, datetime, _} =
      DateTime.from_iso8601("#{year}-#{month}-#{day}T#{hour}:#{minute}:#{second}Z")

    datetime
  end

  defp raise_on_missing_castore! do
    Code.ensure_loaded?(CAStore) ||
      raise """
      default CA trust store not available; please add `:castore` to your project's \
      dependencies or specify the trust store using the :cacertfile/:cacerts option \
      within :ssl options list. From OTP 25, you can also use:

        * :public_key.cacerts_get/0 to get certificates that you loaded from files or
        * from the OS with :public_key.cacerts_load/0,1

      See: https://www.erlang.org/blog/my-otp-25-highlights/#ca-certificates-can-be-fetched-from-the-os-standard-place
      """
  end

  @doc false
  def version do
    Application.spec(:ssl, :vsn)
    |> List.to_string()
    |> String.split(".")
    |> Enum.map(&String.to_integer/1)
  end
end
