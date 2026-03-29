defmodule Meth.ERC20.USDT do
  @moduledoc """
  USDt-specific ERC-20 operations.

  Provides the contract address, decimal precision, and freeze detection
  for Tether (USDT) on Ethereum mainnet.
  """

  @mainnet_contract "0xdAC17F958D2ee523a2206206994597C13D831ec7"
  @decimals 6

  @doc "Returns the USDt contract address on Ethereum mainnet."
  @spec contract_address() :: String.t()
  def contract_address do
    Application.get_env(:meth, :usdt_contract, @mainnet_contract)
  end

  @doc "Returns the number of decimals for USDt (6)."
  @spec decimals() :: non_neg_integer()
  def decimals, do: @decimals

  @doc """
  Convert a raw USDt amount (6 decimals) to a human-readable string.

  ## Examples

      iex> Meth.ERC20.USDT.format(1_500_000)
      "1.50"
  """
  @spec format(non_neg_integer()) :: String.t()
  def format(raw_amount) do
    dollars = div(raw_amount, 1_000_000)
    cents = div(rem(raw_amount, 1_000_000), 10_000)
    "#{dollars}.#{String.pad_leading(Integer.to_string(cents), 2, "0")}"
  end

  @doc """
  Convert a human-readable dollar amount to raw USDt units.

  ## Examples

      iex> Meth.ERC20.USDT.to_raw("1.50")
      1_500_000
  """
  @spec to_raw(String.t()) :: non_neg_integer()
  def to_raw(dollar_string) do
    {float, _rest} = Float.parse(dollar_string)
    round(float * 1_000_000)
  end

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
    # isBlackListed(address) selector = 0xe47d6060 (Tether-specific)
    padded =
      address |> String.replace("0x", "") |> String.downcase() |> String.pad_leading(64, "0")

    calldata = "0xe47d6060" <> padded

    case Meth.Client.eth_call(rpc_url, %{"to" => contract_address(), "data" => calldata}) do
      {:ok, "0x" <> hex} ->
        # Non-zero = frozen
        {:ok, String.to_integer(hex, 16) != 0}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Build a Transfer event filter for USDt deposits to watched addresses.
  """
  @spec deposit_filter([String.t()], non_neg_integer(), non_neg_integer()) :: map()
  def deposit_filter(to_addresses, from_block, to_block) do
    Meth.ERC20.transfer_filter(contract_address(), to_addresses, from_block, to_block)
  end
end
