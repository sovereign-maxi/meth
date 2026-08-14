defmodule Meth.TxBuilderTest do
  use ExUnit.Case, async: true

  alias Meth.TxBuilder

  # Ensure the module is loaded so function_exported? works
  Code.ensure_loaded!(TxBuilder)

  @valid_addr "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

  describe "public API exists" do
    test "build_erc20_transfer/1" do
      assert function_exported?(TxBuilder, :build_erc20_transfer, 1)
    end

    test "sign_transaction/3" do
      assert function_exported?(TxBuilder, :sign_transaction, 3)
    end
  end

  describe "build_erc20_transfer/1" do
    test "returns error for missing params" do
      assert {:error, {:missing_param, _field}} = TxBuilder.build_erc20_transfer(%{})
    end

    test "returns error for missing rpc_url" do
      params = %{from: "0xabc", contract: "0xdef", to: "0x123", amount: 100}
      assert {:error, {:missing_param, :rpc_url}} = TxBuilder.build_erc20_transfer(params)
    end

    test "returns error for invalid amount" do
      params = %{
        rpc_url: "http://localhost",
        from: @valid_addr,
        contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
        to: @valid_addr,
        amount: -1
      }

      assert {:error, {:invalid_amount, _msg}} = TxBuilder.build_erc20_transfer(params)
    end

    test "returns error for a short (non-20-byte) address" do
      params = %{
        rpc_url: "http://localhost",
        from: @valid_addr,
        contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
        to: "0xabcd",
        amount: 100
      }

      assert {:error, {:invalid_param, :to}} = TxBuilder.build_erc20_transfer(params)
    end
  end

  describe "sign_transaction/3" do
    test "returns error tuple on invalid key" do
      tx = %{
        nonce: 0,
        gas_price: 20_000_000_000,
        gas_limit: 65_000,
        to: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
        value: 0,
        data: "0xa9059cbb" <> String.duplicate("0", 128),
        from: @valid_addr
      }

      # Invalid private key should produce an error
      result = TxBuilder.sign_transaction(tx, <<0::256>>, 1)
      assert match?({:error, _reason}, result)
    end

    test "rejects non-32-byte private key" do
      tx = %{
        nonce: 0,
        gas_price: 1,
        gas_limit: 1,
        to: "0x" <> String.duplicate("a", 40),
        value: 0,
        data: "0x"
      }

      assert {:error, :invalid_private_key} = TxBuilder.sign_transaction(tx, <<1, 2, 3>>, 1)
    end

    test "rejects non-binary private key" do
      tx = %{
        nonce: 0,
        gas_price: 1,
        gas_limit: 1,
        to: "0x" <> String.duplicate("a", 40),
        value: 0,
        data: "0x"
      }

      assert {:error, :invalid_private_key} = TxBuilder.sign_transaction(tx, 12_345, 1)
    end

    test "rejects an invalid chain id" do
      tx = %{
        nonce: 0,
        gas_price: 1,
        gas_limit: 1,
        to: "0x" <> String.duplicate("a", 40),
        value: 0,
        data: "0x"
      }

      assert {:error, :invalid_chain_id} =
               TxBuilder.sign_transaction(tx, :crypto.strong_rand_bytes(32), 0)
    end

    test "signs the canonical EIP-155 example transaction" do
      # The test vector from the EIP-155 specification itself.
      tx = %{
        nonce: 9,
        gas_price: 20_000_000_000,
        gas_limit: 21_000,
        to: "0x3535353535353535353535353535353535353535",
        value: 1_000_000_000_000_000_000,
        data: "0x",
        from: "0x9d8a62f656a8d1615c1294fd71e9cfb3e4855a4f"
      }

      key =
        Base.decode16!("4646464646464646464646464646464646464646464646464646464646464646",
          case: :lower
        )

      # The signing hash is deterministic — pin the exact bytes.
      z = TxBuilder.signing_hash(tx, 1)

      assert Base.encode16(z, case: :lower) ==
               "daf5a779ae972f972197303d7b574746c7ef83eadac0f2791ad23db92e4c8e53"

      # The EIP's own published signature must verify against our z —
      # that pins RLP + keccak against the specification document.
      r = 0x28EF61340BD939BC2195FE537567866003E1A15D3C71FF63E1590620AA636276
      s = 0x67CBE9D8997F761AECB703304B3800CCF555C9F3DC64214B297FB1966A3B6D83
      {pub, _priv} = :crypto.generate_key(:ecdh, :secp256k1, key)

      assert :crypto.verify(:ecdsa, :sha256, {:digest, z}, der_encode(r, s), [pub, :secp256k1])
    end

    test "derives the EIP-155 example address from the example key" do
      key =
        Base.decode16!("4646464646464646464646464646464646464646464646464646464646464646",
          case: :lower
        )

      addr =
        key
        |> Meth.Secp256k1.derive_pubkey()
        |> Meth.Keccak.hex_256()
        |> String.slice(-40, 40)
        |> then(&("0x" <> &1))

      assert addr == "0x9d8a62f656a8d1615c1294fd71e9cfb3e4855a4f"
    end

    test "signed output verifies via OpenSSL and carries a valid v/r/s" do
      tx = %{
        nonce: 9,
        gas_price: 20_000_000_000,
        gas_limit: 21_000,
        to: "0x3535353535353535353535353535353535353535",
        value: 1_000_000_000_000_000_000,
        data: "0x",
        from: "0x9d8a62f656a8d1615c1294fd71e9cfb3e4855a4f"
      }

      key =
        Base.decode16!("4646464646464646464646464646464646464646464646464646464646464646",
          case: :lower
        )

      assert {:ok, blob} = TxBuilder.sign_transaction(tx, key, 1)
      [v_bin, r_bin, s_bin] = extract_sig(blob)

      v = :binary.decode_unsigned(v_bin)
      r = :binary.decode_unsigned(r_bin)
      s = :binary.decode_unsigned(s_bin)

      # EIP-155 on chain 1: v is 37 or 38; EIP-2: s is low.
      assert v in [37, 38]
      assert s <= 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0

      {pub, _priv} = :crypto.generate_key(:ecdh, :secp256k1, key)
      z = TxBuilder.signing_hash(tx, 1)

      assert :crypto.verify(:ecdsa, :sha256, {:digest, z}, der_encode(r, s), [pub, :secp256k1])

      # The embedded recovery id recovers the signer's public key.
      assert Meth.Secp256k1.recovery_id(z, r, s, Meth.Secp256k1.derive_pubkey(key)) == v - 37
    end
  end

  # DER-encode an (r, s) pair as OpenSSL expects.
  defp der_encode(r, s) do
    r_bin = der_int(:binary.encode_unsigned(r))
    s_bin = der_int(:binary.encode_unsigned(s))
    body = <<0x02, byte_size(r_bin)>> <> r_bin <> <<0x02, byte_size(s_bin)>> <> s_bin
    <<0x30, byte_size(body)>> <> body
  end

  defp der_int(bin) do
    case bin do
      <<1::1, _rest::bitstring>> -> <<0>> <> bin
      _other -> bin
    end
  end

  # Extract [v, r, s] from the flat 9-item signed-tx RLP list.
  defp extract_sig("0x" <> hex) do
    blob = Base.decode16!(hex, case: :lower)
    <<0xF8, _len, rest::binary>> = blob
    items = rlp_items(rest, [])
    Enum.take(items, -3)
  end

  defp rlp_items(<<>>, acc), do: Enum.reverse(acc)
  defp rlp_items(<<0x80, rest::binary>>, acc), do: rlp_items(rest, [<<>> | acc])
  defp rlp_items(<<b, rest::binary>>, acc) when b < 0x80, do: rlp_items(rest, [<<b>> | acc])

  defp rlp_items(<<p, rest::binary>>, acc) when p >= 0x81 and p <= 0xB7 do
    len = p - 0x80
    <<item::binary-size(len), rest2::binary>> = rest
    rlp_items(rest2, [item | acc])
  end
end
