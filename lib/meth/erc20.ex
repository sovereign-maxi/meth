defmodule Meth.ERC20 do
  @moduledoc """
  ERC-20 token operations.

  Encode/decode ERC-20 function calls, parse Transfer event logs,
  and query token balances.
  """

  # ERC-20 Transfer event topic (keccak256 of "Transfer(address,address,uint256)")
  @transfer_topic "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"

  @doc "Returns the Transfer event topic hash."
  @spec transfer_topic() :: String.t()
  def transfer_topic, do: @transfer_topic

  @doc """
  Encode a `balanceOf(address)` call.

  Returns the hex-encoded calldata for an eth_call.
  """
  @spec encode_balance_of(String.t()) :: String.t()
  def encode_balance_of(address) do
    # balanceOf(address) selector = 0x70a08231
    padded = pad_address(address)
    "0x70a08231" <> padded
  end

  @doc """
  Encode a `transfer(address,uint256)` call.

  Returns the hex-encoded calldata for a transaction.
  """
  @spec encode_transfer(String.t(), non_neg_integer()) :: String.t()
  def encode_transfer(to_address, amount) do
    # transfer(address,uint256) selector = 0xa9059cbb
    padded_to = pad_address(to_address)
    padded_amount = pad_uint256(amount)
    "0xa9059cbb" <> padded_to <> padded_amount
  end

  @doc """
  Parse ERC-20 Transfer events from log entries.

  Returns a list of `%{from: address, to: address, amount: integer}` maps.
  """
  @spec parse_transfer_logs([map()]) :: [map()]
  def parse_transfer_logs(logs) do
    logs
    |> Enum.filter(&transfer_log?/1)
    |> Enum.map(&parse_transfer_log/1)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Query the balance of an ERC-20 token for an address.
  """
  @spec balance_of(String.t(), String.t(), String.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def balance_of(rpc_url, contract, address) do
    calldata = encode_balance_of(address)

    case Meth.Client.eth_call(rpc_url, %{"to" => contract, "data" => calldata}) do
      {:ok, "0x" <> hex} when byte_size(hex) >= 64 ->
        {:ok, String.to_integer(String.slice(hex, 0, 64), 16)}

      {:ok, _other} ->
        {:ok, 0}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Build a filter for Transfer events to specific addresses.
  """
  @spec transfer_filter(String.t(), [String.t()], non_neg_integer(), non_neg_integer()) :: map()
  def transfer_filter(contract, to_addresses, from_block, to_block) do
    to_topics = Enum.map(to_addresses, fn addr -> "0x" <> pad_address(addr) end)

    %{
      "address" => contract,
      "fromBlock" => "0x" <> Integer.to_string(from_block, 16),
      "toBlock" => "0x" <> Integer.to_string(to_block, 16),
      "topics" => [@transfer_topic, nil, to_topics]
    }
  end

  # --- Private ---

  defp transfer_log?(%{"topics" => [topic | _rest]}) do
    topic == @transfer_topic
  end

  defp transfer_log?(_other), do: false

  defp parse_transfer_log(%{"topics" => [_topic, from_raw, to_raw], "data" => data} = log) do
    %{
      from: decode_address(from_raw),
      to: decode_address(to_raw),
      amount: decode_uint256(data),
      tx_hash: log["transactionHash"],
      block_number: hex_to_integer(log["blockNumber"]),
      log_index: hex_to_integer(log["logIndex"])
    }
  end

  defp parse_transfer_log(_other), do: nil

  defp pad_address("0x" <> hex) do
    hex
    |> String.downcase()
    |> String.pad_leading(64, "0")
  end

  defp pad_address(hex) do
    hex
    |> String.downcase()
    |> String.pad_leading(64, "0")
  end

  defp pad_uint256(amount) do
    amount
    |> Integer.to_string(16)
    |> String.downcase()
    |> String.pad_leading(64, "0")
  end

  defp decode_address("0x" <> hex) do
    "0x" <> String.slice(hex, -40, 40)
  end

  defp decode_uint256("0x" <> hex) do
    String.to_integer(hex, 16)
  end

  defp decode_uint256(_other), do: 0

  defp hex_to_integer("0x" <> hex), do: String.to_integer(hex, 16)
  defp hex_to_integer(nil), do: 0
end
