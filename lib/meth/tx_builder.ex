defmodule Meth.TxBuilder do
  @moduledoc """
  Build ERC-20 transfer transactions for withdrawals.

  Constructs, signs (via provided private key), and RLP-encodes
  Ethereum transactions for ERC-20 token transfers.
  """

  require Logger

  @doc """
  Build an ERC-20 transfer transaction.

  Returns a map with all transaction fields ready for signing.
  """
  @spec build_erc20_transfer(map()) :: {:ok, map()} | {:error, term()}
  def build_erc20_transfer(params) do
    rpc_url = params.rpc_url
    from = params.from
    contract = params.contract
    to = params.to
    amount = params.amount

    with {:ok, nonce} <- Meth.Client.get_transaction_count(rpc_url, from),
         {:ok, gas_price} <- Meth.Client.gas_price(rpc_url) do
      calldata = Meth.ERC20.encode_transfer(to, amount)

      tx = %{
        nonce: nonce,
        gas_price: gas_price,
        gas_limit: Meth.Gas.erc20_transfer_gas(),
        to: contract,
        value: 0,
        data: calldata,
        from: from
      }

      {:ok, tx}
    end
  end

  @doc """
  Sign a transaction with a private key using secp256k1.

  Returns the hex-encoded signed transaction ready for broadcast.
  """
  @spec sign_transaction(map(), binary()) :: {:ok, String.t()} | {:error, term()}
  def sign_transaction(tx, private_key) do
    # RLP encode the transaction for signing
    chain_id = Application.get_env(:meth, :chain_id, 1)

    rlp_data = rlp_encode_for_signing(tx, chain_id)
    tx_hash = :crypto.hash(:keccak_256, rlp_data)

    case :crypto.sign(:ecdsa, :sha256, {:digest, tx_hash}, [private_key, :secp256k1]) do
      signature when is_binary(signature) ->
        signed = rlp_encode_signed(tx, signature, chain_id)
        {:ok, "0x" <> Base.encode16(signed, case: :lower)}

      _error ->
        {:error, :signing_failed}
    end
  rescue
    error ->
      Logger.error("TxBuilder: signing failed — #{inspect(error)}")
      {:error, {:signing_error, error}}
  end

  # --- RLP Encoding (simplified) ---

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

  defp rlp_encode_signed(tx, signature, chain_id) do
    {r, s, v} = decode_signature(signature, chain_id)

    rlp_encode_list([
      encode_integer(tx.nonce),
      encode_integer(tx.gas_price),
      encode_integer(tx.gas_limit),
      decode_hex(tx.to),
      encode_integer(tx.value),
      decode_hex(tx.data),
      encode_integer(v),
      r,
      s
    ])
  end

  defp decode_signature(<<r::binary-32, s::binary-32, v::8>>, chain_id) do
    {r, s, v + chain_id * 2 + 35}
  end

  defp decode_signature(<<r::binary-32, s::binary-32>>, chain_id) do
    {r, s, chain_id * 2 + 35}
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
