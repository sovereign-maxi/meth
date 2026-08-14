defmodule Meth.ERC20Test do
  use ExUnit.Case, async: true

  alias Meth.ERC20

  describe "transfer_topic/0" do
    test "returns keccak256 of Transfer(address,address,uint256)" do
      topic = ERC20.transfer_topic()
      assert topic == "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
    end

    test "starts with 0x prefix" do
      assert "0x" <> _rest = ERC20.transfer_topic()
    end

    test "is 66 characters (0x + 64 hex chars)" do
      assert byte_size(ERC20.transfer_topic()) == 66
    end
  end

  describe "encode_balance_of/1" do
    test "uses correct function selector" do
      {:ok, result} = ERC20.encode_balance_of("0xabcdef1234567890abcdef1234567890abcdef12")
      assert String.starts_with?(result, "0x70a08231")
    end

    test "pads address to 32 bytes (64 hex chars)" do
      {:ok, result} = ERC20.encode_balance_of("0xabcdef1234567890abcdef1234567890abcdef12")
      # selector (10 chars) + padded address (64 chars) = 74 chars
      assert byte_size(result) == 74
    end

    test "strips 0x prefix from address before padding" do
      {:ok, result} = ERC20.encode_balance_of("0xabcdef1234567890abcdef1234567890abcdef12")
      <<_selector::binary-10, padded::binary>> = result
      assert String.starts_with?(padded, String.duplicate("0", 24))
      assert String.ends_with?(padded, "abcdef1234567890abcdef1234567890abcdef12")
    end

    test "handles address without 0x prefix" do
      {:ok, result} = ERC20.encode_balance_of("abcdef1234567890abcdef1234567890abcdef12")
      assert String.starts_with?(result, "0x70a08231")
      assert byte_size(result) == 74
    end

    test "returns error for non-hex address" do
      assert {:error, :invalid_hex} = ERC20.encode_balance_of("0xZZZZZZ")
    end
  end

  describe "encode_transfer/2" do
    test "uses correct function selector" do
      {:ok, result} =
        ERC20.encode_transfer("0xabcdef1234567890abcdef1234567890abcdef12", 1_000_000)

      assert String.starts_with?(result, "0xa9059cbb")
    end

    test "pads address and amount to 32 bytes each" do
      {:ok, result} =
        ERC20.encode_transfer("0xabcdef1234567890abcdef1234567890abcdef12", 1_000_000)

      # selector (10) + padded address (64) + padded amount (64) = 138
      assert byte_size(result) == 138
    end

    test "encodes amount correctly" do
      {:ok, result} = ERC20.encode_transfer("0xabcdef1234567890abcdef1234567890abcdef12", 255)
      # 255 = 0xff
      <<_selector::binary-10, _address::binary-64, amount_hex::binary>> = result
      assert amount_hex == String.duplicate("0", 62) <> "ff"
    end

    test "encodes zero amount" do
      {:ok, result} = ERC20.encode_transfer("0xabcdef1234567890abcdef1234567890abcdef12", 0)
      <<_selector::binary-10, _address::binary-64, amount_hex::binary>> = result
      assert amount_hex == String.duplicate("0", 64)
    end

    test "returns error for negative amount" do
      assert {:error, :invalid_amount} = ERC20.encode_transfer("0xaabb", -1)
    end

    test "returns error for non-hex address" do
      assert {:error, :invalid_hex} = ERC20.encode_transfer("0xZZZZ", 100)
    end

    test "returns error for a short (non-20-byte) address" do
      # Pre-fix this zero-padded "0xabcd" into a burn address.
      assert {:error, :invalid_address} = ERC20.encode_transfer("0xabcd", 100)
    end

    test "returns error for an over-long address" do
      long = "0x" <> String.duplicate("ab", 21)
      assert {:error, :invalid_address} = ERC20.encode_transfer(long, 100)
    end
  end

  describe "parse_transfer_logs/1" do
    @transfer_topic "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"

    test "parses valid transfer log" do
      from_addr = "0x" <> String.duplicate("0", 24) <> "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      to_addr = "0x" <> String.duplicate("0", 24) <> "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

      logs = [
        %{
          "topics" => [@transfer_topic, from_addr, to_addr],
          "data" => "0x" <> String.duplicate("0", 58) <> "0f4240",
          "transactionHash" => "0xtxhash123",
          "blockNumber" => "0x1312d00",
          "logIndex" => "0x0"
        }
      ]

      [transfer] = ERC20.parse_transfer_logs(logs)
      assert transfer.from == "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      assert transfer.to == "0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
      assert transfer.amount == 1_000_000
      assert transfer.tx_hash == "0xtxhash123"
      assert transfer.block_number == 20_000_000
      assert transfer.log_index == 0
    end

    test "returns empty list for empty logs" do
      assert ERC20.parse_transfer_logs([]) == []
    end

    test "drops a log missing blockNumber or logIndex" do
      from_addr = "0x" <> String.duplicate("0", 24) <> "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      to_addr = "0x" <> String.duplicate("0", 24) <> "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

      log = %{
        "topics" => [@transfer_topic, from_addr, to_addr],
        "data" => "0x64",
        "transactionHash" => "0xtxhash123"
      }

      # A missing blockNumber used to parse as block 0 — which the
      # poller would then confirm instantly, with zero confirmations.
      assert ERC20.parse_transfer_logs([log]) == []
    end

    test "filters out non-transfer logs" do
      non_transfer_logs = [
        %{
          "topics" => ["0xdeadbeef" <> String.duplicate("0", 56)],
          "data" => "0x00",
          "transactionHash" => "0xtx",
          "blockNumber" => "0x1",
          "logIndex" => "0x0"
        }
      ]

      assert ERC20.parse_transfer_logs(non_transfer_logs) == []
    end

    test "handles multiple logs with mixed types" do
      from_addr = "0x" <> String.duplicate("0", 24) <> "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      to_addr = "0x" <> String.duplicate("0", 24) <> "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

      logs = [
        %{
          "topics" => ["0xother_topic" <> String.duplicate("0", 50)],
          "data" => "0x00"
        },
        %{
          "topics" => [@transfer_topic, from_addr, to_addr],
          "data" => "0x" <> String.duplicate("0", 62) <> "01",
          "transactionHash" => "0xtx1",
          "blockNumber" => "0x1",
          "logIndex" => "0x0"
        }
      ]

      result = ERC20.parse_transfer_logs(logs)
      assert length(result) == 1
      assert hd(result).amount == 1
    end

    test "handles log with wrong number of topics" do
      logs = [
        %{
          "topics" => [@transfer_topic],
          "data" => "0x00",
          "transactionHash" => "0xtx",
          "blockNumber" => "0x1",
          "logIndex" => "0x0"
        }
      ]

      assert ERC20.parse_transfer_logs(logs) == []
    end
  end

  describe "transfer_filter/4" do
    test "builds correct filter structure" do
      contract = "0xdAC17F958D2ee523a2206206994597C13D831ec7"
      addresses = ["0xabc123def456abc123def456abc123def456abc1"]
      from_block = 100
      to_block = 200

      filter = ERC20.transfer_filter(contract, addresses, from_block, to_block)

      assert filter["address"] == contract
      assert String.downcase(filter["fromBlock"]) == "0x64"
      assert String.downcase(filter["toBlock"]) == "0xc8"
      assert is_list(filter["topics"])
      assert length(filter["topics"]) == 3
    end

    test "includes transfer topic as first topic" do
      contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"
      filter = ERC20.transfer_filter(contract, ["0xaabbccdd"], 1, 10)
      [first_topic | _rest] = filter["topics"]
      assert first_topic == ERC20.transfer_topic()
    end

    test "sets second topic to nil (any sender)" do
      contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"
      filter = ERC20.transfer_filter(contract, ["0xaabbccdd"], 1, 10)
      [_transfer, sender, _receiver] = filter["topics"]
      assert is_nil(sender)
    end

    test "pads to_addresses as third topic" do
      contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"
      address = "0xabcdef1234567890abcdef1234567890abcdef12"
      filter = ERC20.transfer_filter(contract, [address], 1, 10)
      [_transfer, _sender, to_topics] = filter["topics"]

      assert is_list(to_topics)
      assert length(to_topics) == 1
      [padded] = to_topics
      assert String.starts_with?(padded, "0x")
      assert byte_size(padded) == 66
    end

    test "handles multiple to_addresses" do
      contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"

      addresses = [
        "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
      ]

      filter = ERC20.transfer_filter(contract, addresses, 1, 10)
      [_transfer, _sender, to_topics] = filter["topics"]
      assert length(to_topics) == 2
    end

    test "returns error for invalid block range" do
      contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"
      assert {:error, :invalid_block_range} = ERC20.transfer_filter(contract, [], 200, 100)
    end
  end
end
