defmodule Meth.Client do
  @moduledoc """
  Ethereum JSON-RPC client.

  Thin wrapper over HTTP POST to a geth/erigon/etc. node.
  All methods return `{:ok, result}` or `{:error, reason}`.
  """

  require Logger

  @type rpc_url :: String.t()
  @type address :: String.t()

  @doc """
  Make a raw JSON-RPC call.
  """
  @spec rpc(rpc_url(), String.t(), list()) :: {:ok, term()} | {:error, term()}
  def rpc(url, method, params \\ []) do
    body =
      Jason.encode!(%{
        jsonrpc: "2.0",
        method: method,
        params: params,
        id: System.unique_integer([:positive])
      })

    headers = [{"content-type", "application/json"}]
    request = Finch.build(:post, url, headers, body)

    case Finch.request(request, finch_name(), receive_timeout: 10_000) do
      {:ok, %Finch.Response{status: 200, body: resp_body}} ->
        case Jason.decode(resp_body) do
          {:ok, %{"result" => result}} -> {:ok, result}
          {:ok, %{"error" => error}} -> {:error, {:rpc_error, error}}
          {:error, reason} -> {:error, {:json_decode, reason}}
        end

      {:ok, %Finch.Response{status: status}} ->
        {:error, {:http_error, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Get ETH balance for an address (returns wei as integer)."
  @spec get_balance(rpc_url(), address()) :: {:ok, non_neg_integer()} | {:error, term()}
  def get_balance(url, address) do
    case rpc(url, "eth_getBalance", [address, "latest"]) do
      {:ok, hex} -> {:ok, hex_to_integer(hex)}
      error -> error
    end
  end

  @doc "Get the current block number."
  @spec block_number(rpc_url()) :: {:ok, non_neg_integer()} | {:error, term()}
  def block_number(url) do
    case rpc(url, "eth_blockNumber") do
      {:ok, hex} -> {:ok, hex_to_integer(hex)}
      error -> error
    end
  end

  @doc "Get transaction receipt."
  @spec get_transaction_receipt(rpc_url(), String.t()) :: {:ok, map() | nil} | {:error, term()}
  def get_transaction_receipt(url, tx_hash) do
    rpc(url, "eth_getTransactionReceipt", [tx_hash])
  end

  @doc "Send a signed raw transaction."
  @spec send_raw_transaction(rpc_url(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def send_raw_transaction(url, signed_tx_hex) do
    rpc(url, "eth_sendRawTransaction", [signed_tx_hex])
  end

  @doc "Get logs matching a filter."
  @spec get_logs(rpc_url(), map()) :: {:ok, [map()]} | {:error, term()}
  def get_logs(url, filter) do
    rpc(url, "eth_getLogs", [filter])
  end

  @doc "Estimate gas for a transaction."
  @spec estimate_gas(rpc_url(), map()) :: {:ok, non_neg_integer()} | {:error, term()}
  def estimate_gas(url, tx) do
    case rpc(url, "eth_estimateGas", [tx]) do
      {:ok, hex} -> {:ok, hex_to_integer(hex)}
      error -> error
    end
  end

  @doc "Get current gas price in wei."
  @spec gas_price(rpc_url()) :: {:ok, non_neg_integer()} | {:error, term()}
  def gas_price(url) do
    case rpc(url, "eth_gasPrice") do
      {:ok, hex} -> {:ok, hex_to_integer(hex)}
      error -> error
    end
  end

  @doc "Get transaction count (nonce) for an address."
  @spec get_transaction_count(rpc_url(), address()) :: {:ok, non_neg_integer()} | {:error, term()}
  def get_transaction_count(url, address) do
    case rpc(url, "eth_getTransactionCount", [address, "latest"]) do
      {:ok, hex} -> {:ok, hex_to_integer(hex)}
      error -> error
    end
  end

  @doc "Make an eth_call (read-only contract call)."
  @spec eth_call(rpc_url(), map()) :: {:ok, String.t()} | {:error, term()}
  def eth_call(url, call_object) do
    rpc(url, "eth_call", [call_object, "latest"])
  end

  # --- Helpers ---

  defp hex_to_integer("0x" <> hex), do: String.to_integer(hex, 16)
  defp hex_to_integer(hex) when is_binary(hex), do: String.to_integer(hex, 16)
  defp hex_to_integer(nil), do: 0

  defp finch_name do
    Application.get_env(:meth, :finch_name, Meth.Finch)
  end
end
