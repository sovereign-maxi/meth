defmodule Meth.TxBuilder do
  @moduledoc """
  Build ERC-20 transfer transactions for withdrawals.

  Constructs, signs (via provided private key), and RLP-encodes
  Ethereum transactions for ERC-20 token transfers.
  """

  require Logger

  # secp256k1 curve order
  @secp256k1_n 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
  @secp256k1_half_n div(@secp256k1_n, 2)

  # An address is exactly 20 bytes of hex, with or without the 0x
  # prefix. Anything else would be silently zero-padded into a
  # different (likely burn) address downstream.
  @address_re ~r/\A(0x)?[0-9a-fA-F]{40}\z/

  @doc """
  Build an ERC-20 transfer transaction.

  Required params: `:rpc_url`, `:from`, `:contract`, `:to`, `:amount`.
  Returns a map with all transaction fields ready for signing.

  Nonce is fetched using `"pending"` to account for unconfirmed
  transactions in the mempool. If you manage nonces externally,
  build the tx map yourself and pass it directly to `sign_transaction/2`.
  """
  @spec build_erc20_transfer(map()) :: {:ok, map()} | {:error, term()}
  def build_erc20_transfer(params) do
    with :ok <- validate_build_params(params),
         {:ok, calldata} <- Meth.ERC20.encode_transfer(params[:to], params[:amount]),
         {:ok, nonce} <-
           Meth.Client.get_transaction_count(params[:rpc_url], params[:from], "pending"),
         {:ok, gas_price} <- Meth.Client.gas_price(params[:rpc_url]) do
      tx = %{
        nonce: nonce,
        gas_price: gas_price,
        gas_limit: Meth.Gas.erc20_transfer_gas(),
        to: params[:contract],
        value: 0,
        data: calldata,
        from: params[:from]
      }

      {:ok, tx}
    end
  end

  @doc """
  Sign a transaction with a private key using secp256k1.

  Returns the hex-encoded signed transaction ready for broadcast.
  The private key must be a 32-byte binary. `chain_id` is the EIP-155
  chain the signature binds to — it is a required parameter because
  signing for the wrong chain must never happen silently. The `tx`
  map must include a `:from` field (the sender address) for recovery
  id derivation, or the recovery id defaults to 0.
  """
  @spec sign_transaction(map(), binary(), pos_integer()) :: {:ok, String.t()} | {:error, term()}
  def sign_transaction(tx, private_key, chain_id)
      when is_binary(private_key) and byte_size(private_key) == 32 and is_integer(chain_id) and
             chain_id > 0 do
    rlp_data = rlp_encode_for_signing(tx, chain_id)
    tx_hash = Meth.Keccak.hash_256(rlp_data)

    # The {:digest, tx_hash} wrapper signs the keccak digest AS-IS —
    # no second hash is applied (verified against OpenSSL verify).
    # The declared :sha256 only sets the expected digest length;
    # `:none` is rejected as a digest type by some OpenSSL 3 builds.
    der_sig = :crypto.sign(:ecdsa, :sha256, {:digest, tx_hash}, [private_key, :secp256k1])

    case decode_der_signature(der_sig) do
      {:ok, r_bin, s_bin} ->
        build_signed_tx(tx, tx_hash, r_bin, s_bin, private_key, chain_id)

      :error ->
        {:error, :invalid_signature_encoding}
    end
  rescue
    _error ->
      # Deliberately a static message — an exception payload can carry
      # call details near key material on some runtimes.
      Logger.error("TxBuilder: signing failed")
      {:error, :signing_failed}
  end

  def sign_transaction(_tx, private_key, _chain_id)
      when not (is_binary(private_key) and byte_size(private_key) == 32),
      do: {:error, :invalid_private_key}

  def sign_transaction(_tx, _private_key, _chain_id), do: {:error, :invalid_chain_id}

  # --- Signing Internals ---

  @doc """
  Returns the keccak-256 digest that `sign_transaction/3` signs for
  `tx` on `chain_id` — RLP-encoded per EIP-155. Exposed so callers
  and tests can pin the exact bytes being signed independently of
  the (random-nonce) signature.
  """
  @spec signing_hash(map(), pos_integer()) :: binary()
  def signing_hash(tx, chain_id) when is_integer(chain_id) and chain_id > 0 do
    Meth.Keccak.hash_256(rlp_encode_for_signing(tx, chain_id))
  end

  # EIP-2: enforce low-s to prevent signature malleability.
  defp build_signed_tx(tx, tx_hash, r_bin, s_bin, private_key, chain_id) do
    s_int = :binary.decode_unsigned(s_bin)
    {s_norm, s_flipped?} = normalize_s(s_int)

    # Derive recovery id by trying both candidates against the known public key.
    r_int = :binary.decode_unsigned(r_bin)
    pubkey_64 = Meth.Secp256k1.derive_pubkey(private_key)
    base_rid = Meth.Secp256k1.recovery_id(tx_hash, r_int, s_int, pubkey_64)

    # If s was flipped for EIP-2, the recovery id flips too.
    rid = if s_flipped?, do: 1 - base_rid, else: base_rid

    v = chain_id * 2 + 35 + rid
    r_padded = pad_to_32(r_bin)
    s_padded = pad_to_32(:binary.encode_unsigned(s_norm))

    signed = rlp_encode_signed(tx, r_padded, s_padded, v)
    {:ok, "0x" <> Base.encode16(signed, case: :lower)}
  end

  # --- Input Validation ---

  defp validate_build_params(params) do
    with :ok <- validate_rpc_url(params[:rpc_url]),
         :ok <- validate_address(params[:from], :from),
         :ok <- validate_address(params[:contract], :contract),
         :ok <- validate_address(params[:to], :to) do
      validate_amount(params[:amount])
    end
  end

  # RPC endpoints are URLs, not addresses — presence only.
  defp validate_rpc_url(val) when is_binary(val) and byte_size(val) > 0, do: :ok
  defp validate_rpc_url(_val), do: {:error, {:missing_param, :rpc_url}}

  defp validate_address(val, field) when is_binary(val) do
    if Regex.match?(@address_re, val), do: :ok, else: {:error, {:invalid_param, field}}
  end

  defp validate_address(_val, field), do: {:error, {:missing_param, field}}

  defp validate_amount(val) when is_integer(val) and val >= 0, do: :ok
  defp validate_amount(_val), do: {:error, {:invalid_amount, "must be non-negative integer"}}

  # --- DER Signature Decoding ---

  # Erlang :crypto.sign returns DER-encoded ECDSA signatures.
  # Format: 0x30 <total_len> 0x02 <r_len> <r_bytes> 0x02 <s_len> <s_bytes>
  defp decode_der_signature(<<0x30, _total_len, 0x02, r_len, rest::binary>>)
       when r_len > 0 and r_len <= 33 do
    case rest do
      <<r_bytes::binary-size(r_len), 0x02, s_len, s_rest::binary>>
      when s_len > 0 and s_len <= 33 ->
        <<s_bytes::binary-size(s_len), _trail::binary>> = s_rest
        {:ok, strip_leading_zeros(r_bytes), strip_leading_zeros(s_bytes)}

      _other ->
        :error
    end
  end

  defp decode_der_signature(_other), do: :error

  defp strip_leading_zeros(<<0, rest::binary>>), do: strip_leading_zeros(rest)
  defp strip_leading_zeros(bin), do: bin

  # --- EIP-2 s-value normalization ---

  defp normalize_s(s_int) do
    if s_int > @secp256k1_half_n do
      {@secp256k1_n - s_int, true}
    else
      {s_int, false}
    end
  end

  defp pad_to_32(bin) when byte_size(bin) >= 32, do: binary_part(bin, byte_size(bin) - 32, 32)

  defp pad_to_32(bin) do
    pad_size = 32 - byte_size(bin)
    <<0::size(pad_size * 8)>> <> bin
  end

  # --- RLP Encoding ---

  defp rlp_encode_for_signing(tx, chain_id) do
    rlp_encode_list([
      encode_integer(tx.nonce),
      encode_integer(tx.gas_price),
      encode_integer(tx.gas_limit),
      decode_hex(tx.to),
      encode_integer(tx.value),
      decode_hex(tx.data),
      encode_integer(chain_id),
      <<>>,
      <<>>
    ])
  end

  defp rlp_encode_signed(tx, r_bin, s_bin, v) do
    rlp_encode_list([
      encode_integer(tx.nonce),
      encode_integer(tx.gas_price),
      encode_integer(tx.gas_limit),
      decode_hex(tx.to),
      encode_integer(tx.value),
      decode_hex(tx.data),
      encode_integer(v),
      r_bin,
      s_bin
    ])
  end

  defp encode_integer(0), do: <<>>
  defp encode_integer(n) when is_integer(n) and n > 0, do: :binary.encode_unsigned(n)

  defp decode_hex("0x" <> hex), do: Base.decode16!(hex, case: :mixed)
  defp decode_hex(hex) when is_binary(hex), do: Base.decode16!(hex, case: :mixed)

  # Minimal RLP encoding
  defp rlp_encode_list(items) do
    encoded = Enum.map_join(items, &rlp_encode_item/1)
    length_prefix(encoded, 0xC0)
  end

  defp rlp_encode_item(<<byte>> = data) when byte < 0x80, do: data
  defp rlp_encode_item(<<>>), do: <<0x80>>
  defp rlp_encode_item(data) when is_binary(data), do: length_prefix(data, 0x80)

  defp length_prefix(data, offset) do
    len = byte_size(data)

    if len <= 55 do
      <<offset + len>> <> data
    else
      len_bytes = :binary.encode_unsigned(len)
      <<offset + 55 + byte_size(len_bytes)>> <> len_bytes <> data
    end
  end
end
