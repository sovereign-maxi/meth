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

  @doc """
  Build an ERC-20 transfer transaction.

  Required params: `:rpc_url`, `:from`, `:contract`, `:to`, `:amount`.
  Returns a map with all transaction fields ready for signing.
  """
  @spec build_erc20_transfer(map()) :: {:ok, map()} | {:error, term()}
  def build_erc20_transfer(params) do
    with :ok <- validate_build_params(params),
         {:ok, nonce} <- Meth.Client.get_transaction_count(params.rpc_url, params.from),
         {:ok, gas_price} <- Meth.Client.gas_price(params.rpc_url) do
      calldata = Meth.ERC20.encode_transfer(params.to, params.amount)

      tx = %{
        nonce: nonce,
        gas_price: gas_price,
        gas_limit: Meth.Gas.erc20_transfer_gas(),
        to: params.contract,
        value: 0,
        data: calldata,
        from: params.from
      }

      {:ok, tx}
    end
  end

  @doc """
  Sign a transaction with a private key using secp256k1.

  Returns the hex-encoded signed transaction ready for broadcast.
  The private key should be a 32-byte binary.
  """
  @spec sign_transaction(map(), binary()) :: {:ok, String.t()} | {:error, term()}
  def sign_transaction(tx, private_key)
      when is_binary(private_key) and byte_size(private_key) == 32 do
    chain_id = Application.get_env(:meth, :chain_id, 1)

    rlp_data = rlp_encode_for_signing(tx, chain_id)
    tx_hash = :crypto.hash(:keccak_256, rlp_data)

    # Sign with :none digest — tx_hash is already keccak-256 hashed.
    case :crypto.sign(:ecdsa, :none, {:digest, tx_hash}, [private_key, :secp256k1]) do
      der_sig when is_binary(der_sig) ->
        {r, s} = decode_der_signature(der_sig)

        # EIP-2: enforce low-s to prevent signature malleability.
        {s_norm, v_adjust} = normalize_s(s)

        v = chain_id * 2 + 35 + v_adjust
        r_bin = pad_to_32(r)
        s_bin = pad_to_32(:binary.encode_unsigned(s_norm))

        signed = rlp_encode_signed(tx, r_bin, s_bin, v)
        {:ok, "0x" <> Base.encode16(signed, case: :lower)}

      _other ->
        {:error, :signing_failed}
    end
  rescue
    _error ->
      Logger.error("TxBuilder: signing failed")
      {:error, :signing_failed}
  end

  def sign_transaction(_tx, _private_key), do: {:error, :invalid_private_key}

  # --- Input Validation ---

  defp validate_build_params(params) do
    with :ok <- validate_address(params[:rpc_url], :rpc_url),
         :ok <- validate_address(params[:from], :from),
         :ok <- validate_address(params[:contract], :contract),
         :ok <- validate_address(params[:to], :to) do
      validate_amount(params[:amount])
    end
  end

  defp validate_address(val, _field) when is_binary(val) and byte_size(val) > 0, do: :ok
  defp validate_address(_val, field), do: {:error, {:missing_param, field}}

  defp validate_amount(val) when is_integer(val) and val >= 0, do: :ok
  defp validate_amount(_val), do: {:error, {:invalid_amount, "must be non-negative integer"}}

  # --- DER Signature Decoding ---

  # Erlang :crypto.sign returns DER-encoded ECDSA signatures.
  # Format: 0x30 <total_len> 0x02 <r_len> <r_bytes> 0x02 <s_len> <s_bytes>
  defp decode_der_signature(<<0x30, _total_len, 0x02, r_len, rest::binary>>) do
    <<r_bytes::binary-size(r_len), 0x02, s_len, s_rest::binary>> = rest
    <<s_bytes::binary-size(s_len), _trail::binary>> = s_rest
    {strip_leading_zeros(r_bytes), strip_leading_zeros(s_bytes)}
  end

  defp strip_leading_zeros(<<0, rest::binary>>), do: strip_leading_zeros(rest)
  defp strip_leading_zeros(bin), do: bin

  # --- EIP-2 s-value normalization ---

  defp normalize_s(s_bin) when is_binary(s_bin) do
    s_int = :binary.decode_unsigned(s_bin)

    if s_int > @secp256k1_half_n do
      {@secp256k1_n - s_int, 1}
    else
      {s_int, 0}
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
