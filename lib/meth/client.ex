defmodule Meth.Client do
  @moduledoc """
  Ethereum JSON-RPC client.

  Thin wrapper over HTTP POST to a geth/erigon/etc. node.
  All methods return `{:ok, result}` or `{:error, reason}`.

  Only standard Ethereum JSON-RPC methods are exposed. The raw `rpc/4`
  function is available for custom calls but callers are responsible
  for method safety — do not expose it to untrusted input.
  """

  require Logger

  @type rpc_url :: String.t()
  @type address :: String.t()

  @default_timeout_ms 10_000

  @doc """
  Make a raw JSON-RPC call.

  The `timeout_ms` option controls the receive timeout (default: 10_000ms).
  Callers are responsible for ensuring `method` is a safe RPC method —
  this function does not restrict which methods can be invoked.
  """
  @spec rpc(rpc_url(), String.t(), list(), keyword()) :: {:ok, term()} | {:error, term()}
  def rpc(url, method, params \\ [], opts \\ []) do
    timeout = Keyword.get(opts, :timeout_ms, @default_timeout_ms)

    payload = %{
      jsonrpc: "2.0",
      method: method,
      params: params,
      id: System.unique_integer([:positive])
    }

    case Jason.encode(payload) do
      {:ok, body} ->
        headers = [{"content-type", "application/json"}]
        request = Finch.build(:post, url, headers, body)

        case Finch.request(request, finch_name(), receive_timeout: timeout) do
          {:ok, %Finch.Response{status: 200, body: resp_body}} ->
            parse_rpc_response(resp_body)

          {:ok, %Finch.Response{status: status}} ->
            {:error, {:http_error, status}}

          {:error, reason} ->
            {:error, reason}
        end

      {:error, reason} ->
        {:error, {:json_encode, reason}}
    end
  end

  @doc "Get ETH balance for an address (returns wei as integer)."
  @spec get_balance(rpc_url(), address()) :: {:ok, non_neg_integer()} | {:error, term()}
  def get_balance(url, address) do
    case rpc(url, "eth_getBalance", [address, "latest"]) do
      {:ok, hex} -> parse_hex_result(hex)
      error -> error
    end
  end

  @doc "Get the current block number."
  @spec block_number(rpc_url()) :: {:ok, non_neg_integer()} | {:error, term()}
  def block_number(url) do
    case rpc(url, "eth_blockNumber") do
      {:ok, hex} -> parse_hex_result(hex)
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

  @doc """
  Get logs matching a filter.

  Uses a longer timeout (30s) since large block ranges can be slow.
  """
  @spec get_logs(rpc_url(), map()) :: {:ok, [map()]} | {:error, term()}
  def get_logs(url, filter) do
    rpc(url, "eth_getLogs", [filter], timeout_ms: 30_000)
  end

  @doc "Estimate gas for a transaction."
  @spec estimate_gas(rpc_url(), map()) :: {:ok, non_neg_integer()} | {:error, term()}
  def estimate_gas(url, tx) do
    case rpc(url, "eth_estimateGas", [tx]) do
      {:ok, hex} -> parse_hex_result(hex)
      error -> error
    end
  end

  @doc "Get current gas price in wei."
  @spec gas_price(rpc_url()) :: {:ok, non_neg_integer()} | {:error, term()}
  def gas_price(url) do
    case rpc(url, "eth_gasPrice") do
      {:ok, hex} -> parse_hex_result(hex)
      error -> error
    end
  end

  @doc """
  Get transaction count (nonce) for an address.

  The `block` parameter defaults to `"latest"`. Use `"pending"` to
  account for unconfirmed transactions in the mempool.
  """
  @spec get_transaction_count(rpc_url(), address(), String.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def get_transaction_count(url, address, block \\ "latest") do
    case rpc(url, "eth_getTransactionCount", [address, block]) do
      {:ok, hex} -> parse_hex_result(hex)
      error -> error
    end
  end

  @doc "Make an eth_call (read-only contract call)."
  @spec eth_call(rpc_url(), map()) :: {:ok, String.t()} | {:error, term()}
  def eth_call(url, call_object) do
    rpc(url, "eth_call", [call_object, "latest"])
  end

  # --- Helpers ---

  defp parse_rpc_response(resp_body) do
    case Jason.decode(resp_body) do
      {:ok, %{"error" => error}} when error != nil ->
        {:error, {:rpc_error, error}}

      {:ok, %{"result" => nil}} ->
        {:ok, nil}

      {:ok, %{"result" => result}} ->
        {:ok, result}

      {:ok, _other} ->
        {:error, :unexpected_response}

      {:error, reason} ->
        {:error, {:json_decode, reason}}
    end
  end

  # Parse a hex string from RPC into an integer.
  # Returns an error for nil (which indicates the RPC returned no value).
  defp parse_hex_result(nil), do: {:error, :null_result}
  defp parse_hex_result("0x"), do: {:ok, 0}
  defp parse_hex_result("0x0"), do: {:ok, 0}

  defp parse_hex_result("0x" <> hex) when byte_size(hex) > 0 do
    {:ok, String.to_integer(hex, 16)}
  rescue
    ArgumentError -> {:error, :invalid_hex}
  end

  defp parse_hex_result(hex) when is_binary(hex) and byte_size(hex) > 0 do
    {:ok, String.to_integer(hex, 16)}
  rescue
    ArgumentError -> {:error, :invalid_hex}
  end

  defp parse_hex_result(_other), do: {:error, :invalid_hex}

  defp finch_name do
    Application.get_env(:meth, :finch_name, Meth.Finch)
  end
end
