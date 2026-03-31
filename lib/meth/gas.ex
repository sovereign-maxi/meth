defmodule Meth.Gas do
  @moduledoc """
  Gas estimation and fee calculation for Ethereum transactions.
  """

  @erc20_transfer_gas 65_000

  @doc "Returns the standard gas limit for an ERC-20 transfer."
  @spec erc20_transfer_gas() :: non_neg_integer()
  def erc20_transfer_gas, do: @erc20_transfer_gas

  @doc """
  Estimate the total fee in wei for an ERC-20 transfer.

  Queries the current gas price and multiplies by the standard ERC-20
  transfer gas limit.
  """
  @spec estimate_transfer_fee(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def estimate_transfer_fee(rpc_url) do
    case Meth.Client.gas_price(rpc_url) do
      {:ok, gas_price} ->
        {:ok, gas_price * @erc20_transfer_gas}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Convert wei to gwei for display.

  Returns a float for sub-gwei precision. For transaction construction,
  use integer wei directly — never convert through float.
  """
  @spec wei_to_gwei(non_neg_integer()) :: float()
  def wei_to_gwei(wei) when is_integer(wei), do: wei / 1_000_000_000

  @doc """
  Convert gwei to wei.

  Accepts integer or float gwei. Uses `round/1` for float inputs.
  For transaction construction, prefer integer gwei to avoid
  floating-point precision loss.
  """
  @spec gwei_to_wei(number()) :: non_neg_integer()
  def gwei_to_wei(gwei) when is_integer(gwei), do: gwei * 1_000_000_000
  def gwei_to_wei(gwei) when is_float(gwei), do: round(gwei * 1_000_000_000)
end
