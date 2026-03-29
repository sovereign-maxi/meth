defmodule Meth.TxBuilderTest do
  use ExUnit.Case, async: true

  alias Meth.TxBuilder

  # Ensure the module is loaded so function_exported? works
  Code.ensure_loaded!(TxBuilder)

  describe "public API exists" do
    test "build_erc20_transfer/1" do
      assert function_exported?(TxBuilder, :build_erc20_transfer, 1)
    end

    test "sign_transaction/2" do
      assert function_exported?(TxBuilder, :sign_transaction, 2)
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
        from: "0xabc",
        contract: "0xdef",
        to: "0x123",
        amount: -1
      }

      assert {:error, {:invalid_amount, _msg}} = TxBuilder.build_erc20_transfer(params)
    end
  end

  describe "sign_transaction/2" do
    test "returns error tuple on invalid key" do
      tx = %{
        nonce: 0,
        gas_price: 20_000_000_000,
        gas_limit: 65_000,
        to: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
        value: 0,
        data: "0xa9059cbb" <> String.duplicate("0", 128),
        from: "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      }

      # Invalid private key should produce an error
      result = TxBuilder.sign_transaction(tx, <<0::256>>)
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

      assert {:error, :invalid_private_key} = TxBuilder.sign_transaction(tx, <<1, 2, 3>>)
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

      assert {:error, :invalid_private_key} = TxBuilder.sign_transaction(tx, 12_345)
    end
  end
end
