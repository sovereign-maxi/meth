defmodule Meth.ERC20.USDT do
  @moduledoc """
  USDt-specific ERC-20 operations.

  Provides the contract address, decimal precision, and freeze detection
  for Tether (USDT) on Ethereum mainnet.
  """

  @mainnet_contract "0xdAC17F958D2ee523a2206206994597C13D831ec7"
  @decimals 6
  @hex_re ~r/\A[0-9a-fA-F]*\z/
  @digits_re ~r/\A[0-9]+\z/

  @doc "Returns the USDt contract address on Ethereum mainnet."
  @spec contract_address() :: String.t()
  def contract_address, do: @mainnet_contract

  @doc "Returns the number of decimals for USDt (6)."
  @spec decimals() :: non_neg_integer()
  def decimals, do: @decimals

  @doc """
  Convert a raw USDt amount (6 decimals) to a human-readable string.

  Preserves full 6-decimal precision.

  ## Examples

      iex> Meth.ERC20.USDT.format(1_500_000)
      "1.500000"

      iex> Meth.ERC20.USDT.format(1_234_567)
      "1.234567"
  """
  @spec format(non_neg_integer()) :: String.t()
  def format(raw_amount) when is_integer(raw_amount) and raw_amount >= 0 do
    dollars = div(raw_amount, 1_000_000)
    micros = rem(raw_amount, 1_000_000)
    "#{dollars}.#{String.pad_leading(Integer.to_string(micros), 6, "0")}"
  end

  @doc """
  Convert a human-readable dollar amount to raw USDt units.

  Uses integer arithmetic to avoid floating-point precision loss.
  Returns `{:error, :invalid_format}` for unparseable input.

  ## Examples

      iex> Meth.ERC20.USDT.to_raw("1.50")
      {:ok, 1_500_000}

      iex> Meth.ERC20.USDT.to_raw("0.29")
      {:ok, 290_000}
  """
  @spec to_raw(String.t()) :: {:ok, non_neg_integer()} | {:error, :invalid_format}
  def to_raw(dollar_string) when is_binary(dollar_string) do
    case String.split(dollar_string, ".") do
      [whole] ->
        case parse_int(whole) do
          {:ok, w} when w >= 0 -> {:ok, w * 1_000_000}
          _other -> {:error, :invalid_format}
        end

      [whole, frac] ->
        with {:ok, w} when w >= 0 <- parse_int(whole),
             true <- Regex.match?(@digits_re, frac),
             # Reject rather than truncate — a money parser must not
             # silently drop sub-unit precision.
             true <- byte_size(frac) <= 6 do
          padded = String.pad_trailing(frac, 6, "0")
          {:ok, w * 1_000_000 + String.to_integer(padded)}
        else
          _other -> {:error, :invalid_format}
        end

      _other ->
        {:error, :invalid_format}
    end
  end

  def to_raw(_other), do: {:error, :invalid_format}

  @doc "Query USDt balance for an address."
  @spec balance_of(String.t(), String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def balance_of(rpc_url, address) do
    Meth.ERC20.balance_of(rpc_url, contract_address(), address)
  end

  @doc """
  Check if an address is frozen by Tether.

  Tether can freeze addresses via `isBlackListed(address)`.
  Returns `true` if the address is frozen.
  """
  @spec frozen?(String.t(), String.t()) :: {:ok, boolean()} | {:error, term()}
  def frozen?(rpc_url, address) do
    bare =
      case address do
        "0x" <> rest -> rest
        other -> other
      end

    if Regex.match?(@hex_re, bare) and byte_size(bare) == 40 do
      padded = bare |> String.downcase() |> String.pad_leading(64, "0")
      calldata = "0xe47d6060" <> padded

      case Meth.Client.eth_call(rpc_url, %{"to" => contract_address(), "data" => calldata}) do
        {:ok, "0x" <> hex} when byte_size(hex) > 0 ->
          parse_frozen_result(hex)

        {:ok, _other} ->
          {:error, :unexpected_response}

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, :invalid_address}
    end
  end

  @doc """
  Build a Transfer event filter for USDt deposits to watched addresses.
  """
  @spec deposit_filter([String.t()], non_neg_integer(), non_neg_integer()) :: map()
  def deposit_filter(to_addresses, from_block, to_block) do
    Meth.ERC20.transfer_filter(contract_address(), to_addresses, from_block, to_block)
  end

  # --- Private ---

  defp parse_int(str) do
    {:ok, String.to_integer(str)}
  rescue
    ArgumentError -> :error
  end

  defp parse_frozen_result(hex) do
    {:ok, String.to_integer(hex, 16) != 0}
  rescue
    ArgumentError -> {:error, :invalid_response}
  end
end
