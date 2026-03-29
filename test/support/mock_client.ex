defmodule Meth.MockClient do
  @moduledoc """
  Mock Ethereum JSON-RPC client for testing.

  Returns configurable responses stored in a shared ETS table so mock
  responses set in the test process are visible to GenServer processes.
  Falls back to sensible defaults when no override is set.
  """

  @mock_table :meth_mock_responses

  # --- Setup ---

  @doc "Ensure the mock ETS table exists. Called automatically on first use."
  @spec ensure_table() :: :ok
  def ensure_table do
    case :ets.whereis(@mock_table) do
      :undefined ->
        :ets.new(@mock_table, [:set, :public, :named_table, read_concurrency: true])
        :ok

      _ref ->
        :ok
    end
  end

  # --- Mock Configuration ---

  @doc "Set a mock response for a given RPC method."
  @spec set_response(atom() | tuple(), term()) :: :ok
  def set_response(method, response) do
    ensure_table()
    :ets.insert(@mock_table, {method, response})
    :ok
  end

  @doc "Clear all mock responses."
  @spec clear_responses() :: :ok
  def clear_responses do
    ensure_table()
    :ets.delete_all_objects(@mock_table)
    :ok
  end

  # --- Public API (mirrors Meth.Client) ---

  @doc false
  @spec rpc(String.t(), String.t(), list()) :: {:ok, term()} | {:error, term()}
  def rpc(_url, method, params \\ []) do
    case get_response({:rpc, method, params}, :no_override) do
      :no_override -> get_response({:rpc, method}, {:ok, "0x0"})
      result -> result
    end
  end

  @doc false
  @spec get_balance(String.t(), String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def get_balance(_url, _address) do
    get_response(:get_balance, {:ok, 1_000_000_000_000_000_000})
  end

  @doc false
  @spec block_number(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def block_number(_url) do
    get_response(:block_number, {:ok, 20_000_000})
  end

  @doc false
  @spec get_transaction_receipt(String.t(), String.t()) :: {:ok, map() | nil} | {:error, term()}
  def get_transaction_receipt(_url, tx_hash) do
    case get_response({:get_transaction_receipt, tx_hash}, :no_override) do
      :no_override ->
        get_response(
          :get_transaction_receipt,
          {:ok, %{"status" => "0x1", "transactionHash" => tx_hash}}
        )

      result ->
        result
    end
  end

  @doc false
  @spec send_raw_transaction(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def send_raw_transaction(_url, _signed_tx_hex) do
    get_response(:send_raw_transaction, {:ok, "0xmock_tx_hash"})
  end

  @doc false
  @spec get_logs(String.t(), map()) :: {:ok, [map()]} | {:error, term()}
  def get_logs(_url, _filter) do
    get_response(:get_logs, {:ok, []})
  end

  @doc false
  @spec estimate_gas(String.t(), map()) :: {:ok, non_neg_integer()} | {:error, term()}
  def estimate_gas(_url, _tx) do
    get_response(:estimate_gas, {:ok, 65_000})
  end

  @doc false
  @spec gas_price(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def gas_price(_url) do
    get_response(:gas_price, {:ok, 20_000_000_000})
  end

  @doc false
  @spec get_transaction_count(String.t(), String.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def get_transaction_count(_url, _address) do
    get_response(:get_transaction_count, {:ok, 5})
  end

  @doc false
  @spec eth_call(String.t(), map()) :: {:ok, String.t()} | {:error, term()}
  def eth_call(_url, _call_object) do
    get_response(:eth_call, {:ok, "0x" <> String.duplicate("0", 64)})
  end

  # --- Private Helpers ---

  defp get_response(method, default) do
    ensure_table()

    case :ets.lookup(@mock_table, method) do
      [{^method, response}] -> response
      [] -> default
    end
  end
end
