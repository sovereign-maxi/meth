defmodule Meth.ClientTest do
  use ExUnit.Case, async: true

  alias Meth.Client

  # Ensure the module is loaded so function_exported? works
  Code.ensure_loaded!(Client)

  describe "public API exists" do
    test "rpc/3" do
      assert function_exported?(Client, :rpc, 3)
    end

    test "rpc/2 (default params)" do
      assert function_exported?(Client, :rpc, 2)
    end

    test "get_balance/2" do
      assert function_exported?(Client, :get_balance, 2)
    end

    test "block_number/1" do
      assert function_exported?(Client, :block_number, 1)
    end

    test "get_transaction_receipt/2" do
      assert function_exported?(Client, :get_transaction_receipt, 2)
    end

    test "send_raw_transaction/2" do
      assert function_exported?(Client, :send_raw_transaction, 2)
    end

    test "get_logs/2" do
      assert function_exported?(Client, :get_logs, 2)
    end

    test "estimate_gas/2" do
      assert function_exported?(Client, :estimate_gas, 2)
    end

    test "gas_price/1" do
      assert function_exported?(Client, :gas_price, 1)
    end

    test "get_transaction_count/2" do
      assert function_exported?(Client, :get_transaction_count, 2)
    end

    test "eth_call/2" do
      assert function_exported?(Client, :eth_call, 2)
    end
  end
end
