defmodule Meth.ERC20.USDTTest do
  use ExUnit.Case, async: true

  alias Meth.ERC20.USDT

  describe "contract_address/0" do
    test "returns mainnet USDt contract address" do
      assert USDT.contract_address() == "0xdAC17F958D2ee523a2206206994597C13D831ec7"
    end

    test "starts with 0x" do
      assert "0x" <> _rest = USDT.contract_address()
    end

    test "is 42 characters (0x + 40 hex)" do
      assert byte_size(USDT.contract_address()) == 42
    end
  end

  describe "decimals/0" do
    test "returns 6" do
      assert USDT.decimals() == 6
    end
  end

  describe "format/1" do
    test "formats zero" do
      assert USDT.format(0) == "0.000000"
    end

    test "formats 1.50 USDT" do
      assert USDT.format(1_500_000) == "1.500000"
    end

    test "formats 100 USDT" do
      assert USDT.format(100_000_000) == "100.000000"
    end

    test "formats small amount (0.01 USDT)" do
      assert USDT.format(10_000) == "0.010000"
    end

    test "formats amount with non-zero cents" do
      assert USDT.format(5_750_000) == "5.750000"
    end

    test "formats large amount" do
      assert USDT.format(1_000_000_000_000) == "1000000.000000"
    end

    test "preserves full precision" do
      assert USDT.format(1_234_567) == "1.234567"
    end
  end

  describe "to_raw/1" do
    test "converts 1.50 to raw" do
      assert USDT.to_raw("1.50") == 1_500_000
    end

    test "converts 0.01 to raw" do
      assert USDT.to_raw("0.01") == 10_000
    end

    test "converts whole number" do
      assert USDT.to_raw("100.00") == 100_000_000
    end

    test "converts zero" do
      assert USDT.to_raw("0.00") == 0
    end

    test "converts number without decimal" do
      assert USDT.to_raw("50") == 50_000_000
    end

    test "converts string with trailing zeros" do
      assert USDT.to_raw("1.10") == 1_100_000
    end

    test "converts 0.29 without floating-point error" do
      assert USDT.to_raw("0.29") == 290_000
    end
  end
end
