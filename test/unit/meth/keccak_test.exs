defmodule Meth.KeccakTest do
  use ExUnit.Case, async: true

  alias Meth.Keccak

  describe "hash_256/1 known-answer tests" do
    test "empty input matches the canonical Keccak-256 vector" do
      assert Keccak.hex_256("") ==
               "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
    end

    test "abc matches the canonical Keccak-256 vector" do
      assert Keccak.hex_256("abc") ==
               "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"
    end

    test "keccak-256 is NOT sha3-256 (padding differs)" do
      refute Keccak.hex_256("abc") ==
               "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532"
    end

    test "a multi-block input (longer than the 136-byte rate)" do
      # Crosses the sponge rate boundary — pins multi-block absorb.
      # Anchored by the canonical empty/abc vectors above.
      input = String.duplicate("a", 200)

      assert Keccak.hex_256(input) ==
               "96ea54061def936c4be90b518992fdc6f12f535068a256229aca54267b4d084d"
    end
  end

  describe "Ethereum selector derivations" do
    test "transfer(address,uint256)" do
      assert String.slice(Keccak.hex_256("transfer(address,uint256)"), 0, 8) == "a9059cbb"
    end

    test "balanceOf(address)" do
      assert String.slice(Keccak.hex_256("balanceOf(address)"), 0, 8) == "70a08231"
    end

    test "isBlackListed(address) — the USDt freeze check" do
      assert String.slice(Keccak.hex_256("isBlackListed(address)"), 0, 8) == "e47d6060"
    end

    test "Transfer(address,address,uint256) event topic" do
      assert Keccak.hex_256("Transfer(address,address,uint256)") ==
               "ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
    end
  end
end
