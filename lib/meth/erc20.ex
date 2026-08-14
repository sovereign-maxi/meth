defmodule Meth.ERC20 do
  @moduledoc """
  ERC-20 token operations.

  Encode/decode ERC-20 function calls, parse Transfer event logs,
  and query token balances.
  """

  # ERC-20 Transfer event topic (keccak256 of "Transfer(address,address,uint256)")
  @transfer_topic "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"

  # Pre-compiled regex for hex validation
  @hex_re ~r/\A[0-9a-f]*\z/

  @doc "Returns the Transfer event topic hash."
  @spec transfer_topic() :: String.t()
  def transfer_topic, do: @transfer_topic

  @doc """
  Encode a `balanceOf(address)` call.

  Returns the hex-encoded calldata for an eth_call.
  Returns `{:error, :invalid_hex}` if the address contains non-hex characters.
  """
  @spec encode_balance_of(String.t()) :: {:ok, String.t()} | {:error, :invalid_hex}
  def encode_balance_of(address) do
    case pad_address(address) do
      {:ok, padded} -> {:ok, "0x70a08231" <> padded}
      error -> error
    end
  end

  @doc """
  Encode a `transfer(address,uint256)` call.

  Returns the hex-encoded calldata for a transaction.
  The amount must be a non-negative integer.
  Returns `{:error, :invalid_hex}` if the address is invalid,
  or `{:error, :invalid_amount}` for non-integer/negative amounts.
  """
  @spec encode_transfer(String.t(), non_neg_integer()) ::
          {:ok, String.t()} | {:error, :invalid_hex | :invalid_address | :invalid_amount}
  def encode_transfer(to_address, amount) when is_integer(amount) and amount >= 0 do
    case pad_address(to_address) do
      {:ok, padded_to} ->
        padded_amount = pad_uint256(amount)
        {:ok, "0xa9059cbb" <> padded_to <> padded_amount}

      error ->
        error
    end
  end

  def encode_transfer(_to_address, _amount), do: {:error, :invalid_amount}

  @doc """
  Parse ERC-20 Transfer events from log entries.

  Returns a list of `%{from: address, to: address, amount: integer}` maps.
  Malformed logs are skipped.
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

  Returns `{:error, :no_data}` if the contract returns empty or
  insufficient data (e.g., contract doesn't implement balanceOf).
  """
  @spec balance_of(String.t(), String.t(), String.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def balance_of(rpc_url, contract, address) do
    case encode_balance_of(address) do
      {:ok, calldata} ->
        case Meth.Client.eth_call(rpc_url, %{"to" => contract, "data" => calldata}) do
          {:ok, "0x" <> hex} when byte_size(hex) >= 64 ->
            parse_balance_hex(hex)

          {:ok, "0x"} ->
            {:error, :no_data}

          {:ok, "0x" <> _short} ->
            {:error, :no_data}

          {:error, reason} ->
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Build a filter for Transfer events to specific addresses.

  Returns `{:error, :invalid_block_range}` if `from_block > to_block`.
  """
  @spec transfer_filter(String.t(), [String.t()], non_neg_integer(), non_neg_integer()) ::
          map() | {:error, :invalid_block_range}
  def transfer_filter(contract, to_addresses, from_block, to_block)
      when from_block <= to_block do
    to_topics =
      to_addresses
      |> Enum.map(fn addr ->
        case pad_address(addr) do
          {:ok, padded} -> "0x" <> padded
          {:error, _reason} -> nil
        end
      end)
      |> Enum.reject(&is_nil/1)

    %{
      "address" => contract,
      "fromBlock" => "0x" <> Integer.to_string(from_block, 16),
      "toBlock" => "0x" <> Integer.to_string(to_block, 16),
      "topics" => [@transfer_topic, nil, to_topics]
    }
  end

  def transfer_filter(_contract, _to_addresses, _from_block, _to_block) do
    {:error, :invalid_block_range}
  end

  # --- Private ---

  defp transfer_log?(%{"topics" => [topic | _rest]}) do
    topic == @transfer_topic
  end

  defp transfer_log?(_other), do: false

  defp parse_transfer_log(%{"topics" => [_topic, from_raw, to_raw], "data" => data} = log)
       when is_binary(from_raw) and is_binary(to_raw) and is_binary(data) do
    with {:ok, from} <- decode_address(from_raw),
         {:ok, to} <- decode_address(to_raw),
         {:ok, amount} <- decode_uint256(data),
         {:ok, block_number} <- parse_required_hex(log["blockNumber"]),
         {:ok, log_index} <- parse_required_hex(log["logIndex"]),
         {:ok, tx_hash} <- fetch_binary(log, "transactionHash") do
      %{
        from: from,
        to: to,
        amount: amount,
        tx_hash: tx_hash,
        block_number: block_number,
        log_index: log_index
      }
    else
      _error -> nil
    end
  end

  defp parse_transfer_log(_other), do: nil

  # An address is exactly 40 hex chars (20 bytes), with or without the
  # 0x prefix. Anything else would silently zero-pad into a different
  # (likely burn) address in calldata.
  defp pad_address("0x" <> hex), do: pad_address(hex)

  defp pad_address(hex) when is_binary(hex) do
    validated = String.downcase(hex)

    cond do
      not valid_hex?(validated) -> {:error, :invalid_hex}
      byte_size(validated) != 40 -> {:error, :invalid_address}
      true -> {:ok, String.pad_leading(validated, 64, "0")}
    end
  end

  defp pad_address(_other), do: {:error, :invalid_hex}

  defp pad_uint256(amount) do
    amount
    |> Integer.to_string(16)
    |> String.downcase()
    |> String.pad_leading(64, "0")
  end

  defp parse_balance_hex(hex) do
    {:ok, String.to_integer(String.slice(hex, 0, 64), 16)}
  rescue
    ArgumentError -> {:error, :invalid_balance_data}
  end

  # Validate that a topic is properly formatted hex and extract the address.
  defp decode_address("0x" <> hex) when byte_size(hex) >= 40 do
    addr = String.slice(hex, -40, 40)

    if valid_hex?(String.downcase(addr)) do
      {:ok, "0x" <> String.downcase(addr)}
    else
      {:error, :invalid_address_topic}
    end
  end

  defp decode_address(_other), do: {:error, :invalid_address_topic}

  defp decode_uint256("0x" <> hex) when byte_size(hex) > 0 do
    {:ok, String.to_integer(hex, 16)}
  rescue
    ArgumentError -> {:error, :invalid_uint256}
  end

  defp decode_uint256(_other), do: {:error, :invalid_uint256}

  # Confirmation-tracking fields are required: a log without them
  # can't be placed on the chain — fail closed rather than fabricate
  # block 0 (which would confirm instantly downstream).
  defp parse_required_hex("0x" <> hex) when byte_size(hex) > 0 do
    {:ok, String.to_integer(hex, 16)}
  rescue
    ArgumentError -> :error
  end

  defp parse_required_hex(_other), do: :error

  defp fetch_binary(map, key) do
    case Map.get(map, key) do
      value when is_binary(value) -> {:ok, value}
      _other -> :error
    end
  end

  defp valid_hex?(""), do: true
  defp valid_hex?(str), do: Regex.match?(@hex_re, str)
end
