defmodule Meth.GasTest do
  use ExUnit.Case, async: true

  alias Meth.Gas

  describe "erc20_transfer_gas/0" do
    test "returns 65_000" do
      assert Gas.erc20_transfer_gas() == 65_000
    end
  end

  describe "wei_to_gwei/1" do
    test "converts 1 gwei in wei" do
      assert Gas.wei_to_gwei(1_000_000_000) == 1.0
    end

    test "converts zero" do
      assert Gas.wei_to_gwei(0) == 0.0
    end

    test "converts 20 gwei" do
      assert Gas.wei_to_gwei(20_000_000_000) == 20.0
    end

    test "converts fractional gwei" do
      assert Gas.wei_to_gwei(1_500_000_000) == 1.5
    end

    test "converts 1 wei" do
      assert Gas.wei_to_gwei(1) == 1.0e-9
    end
  end

  describe "gwei_to_wei/1" do
    test "converts 1 gwei" do
      assert Gas.gwei_to_wei(1) == 1_000_000_000
    end

    test "converts zero" do
      assert Gas.gwei_to_wei(0) == 0
    end

    test "converts 20 gwei" do
      assert Gas.gwei_to_wei(20) == 20_000_000_000
    end

    test "converts fractional gwei" do
      assert Gas.gwei_to_wei(1.5) == 1_500_000_000
    end

    test "converts float gwei" do
      assert Gas.gwei_to_wei(0.1) == 100_000_000
    end
  end

  describe "roundtrip conversions" do
    test "wei -> gwei -> wei preserves value" do
      original = 25_000_000_000
      assert Gas.gwei_to_wei(Gas.wei_to_gwei(original)) == original
    end

    test "gwei -> wei -> gwei preserves value" do
      original = 30.0
      assert Gas.wei_to_gwei(Gas.gwei_to_wei(original)) == original
    end

    test "roundtrip with integer gwei" do
      original = 50
      result = Gas.wei_to_gwei(Gas.gwei_to_wei(original))
      assert result == 50.0
    end
  end
end
