defmodule Meth.Poller do
  @moduledoc """
  Watches for ERC-20 deposits to a set of addresses.

  Polls the Ethereum node for Transfer event logs at a configurable
  interval. When a deposit is confirmed (enough block confirmations),
  invokes the callback function.

  ## Options

  - `:rpc_url` — Ethereum JSON-RPC endpoint (required)
  - `:contract` — ERC-20 contract address to watch (required)
  - `:watched_addresses` — list of deposit addresses (required)
  - `:on_deposit` — callback `fn transfer -> :ok end` (required)
  - `:confirmations` — blocks to wait before confirming (default: 12)
  - `:poll_interval_ms` — polling interval (default: 15_000)
  - `:name` — GenServer name (default: __MODULE__)
  """

  use GenServer

  require Logger

  @default_confirmations 12
  @default_poll_interval 15_000

  # --- Public API ---

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Add an address to the watch list."
  @spec watch_address(GenServer.server(), String.t()) :: :ok
  def watch_address(server \\ __MODULE__, address) do
    GenServer.cast(server, {:watch, address})
  end

  @doc "Remove an address from the watch list."
  @spec unwatch_address(GenServer.server(), String.t()) :: :ok
  def unwatch_address(server \\ __MODULE__, address) do
    GenServer.cast(server, {:unwatch, address})
  end

  # --- GenServer Callbacks ---

  @impl GenServer
  def init(opts) do
    rpc_url = Keyword.fetch!(opts, :rpc_url)
    contract = Keyword.fetch!(opts, :contract)
    watched = MapSet.new(Keyword.get(opts, :watched_addresses, []))
    on_deposit = Keyword.fetch!(opts, :on_deposit)
    confirmations = Keyword.get(opts, :confirmations, @default_confirmations)
    interval = Keyword.get(opts, :poll_interval_ms, @default_poll_interval)

    state = %{
      rpc_url: rpc_url,
      contract: contract,
      watched: watched,
      on_deposit: on_deposit,
      confirmations: confirmations,
      interval: interval,
      last_block: 0,
      pending: %{}
    }

    # Get initial block number
    case Meth.Client.block_number(rpc_url) do
      {:ok, block} ->
        schedule_poll(interval)
        {:ok, %{state | last_block: block}}

      {:error, reason} ->
        Logger.warning("Meth.Poller: failed to get initial block: #{inspect(reason)}")
        schedule_poll(interval)
        {:ok, state}
    end
  end

  @impl GenServer
  def handle_cast({:watch, address}, state) do
    {:noreply, %{state | watched: MapSet.put(state.watched, address)}}
  end

  @impl GenServer
  def handle_cast({:unwatch, address}, state) do
    {:noreply, %{state | watched: MapSet.delete(state.watched, address)}}
  end

  @impl GenServer
  def handle_info(:poll, state) do
    state1 = poll_for_deposits(state)
    state2 = check_confirmations(state1)
    schedule_poll(state2.interval)
    {:noreply, state2}
  end

  # --- Private ---

  defp poll_for_deposits(%{watched: watched} = state) when map_size(watched) == 0 do
    state
  end

  defp poll_for_deposits(state) do
    case Meth.Client.block_number(state.rpc_url) do
      {:ok, current_block} when current_block > state.last_block ->
        addresses = MapSet.to_list(state.watched)

        filter =
          Meth.ERC20.transfer_filter(
            state.contract,
            addresses,
            state.last_block + 1,
            current_block
          )

        case Meth.Client.get_logs(state.rpc_url, filter) do
          {:ok, logs} when is_list(logs) ->
            transfers = Meth.ERC20.parse_transfer_logs(logs)

            pending =
              Enum.reduce(transfers, state.pending, fn transfer, acc ->
                key = "#{transfer.tx_hash}:#{transfer.log_index}"

                if Map.has_key?(acc, key) do
                  acc
                else
                  Logger.info(
                    "Meth.Poller: deposit detected — #{transfer.amount} to #{transfer.to} (tx: #{transfer.tx_hash})"
                  )

                  Map.put(acc, key, %{
                    transfer: transfer,
                    detected_at: current_block,
                    confirmed: false
                  })
                end
              end)

            %{state | last_block: current_block, pending: pending}

          {:error, reason} ->
            Logger.warning("Meth.Poller: get_logs failed: #{inspect(reason)}")
            %{state | last_block: current_block}
        end

      {:ok, _same_block} ->
        state

      {:error, reason} ->
        Logger.warning("Meth.Poller: block_number failed: #{inspect(reason)}")
        state
    end
  end

  defp check_confirmations(state) do
    case Meth.Client.block_number(state.rpc_url) do
      {:ok, current_block} ->
        {confirmed, _still_pending} =
          Enum.split_with(state.pending, fn {_key, entry} ->
            !entry.confirmed and
              current_block - entry.transfer.block_number >= state.confirmations
          end)

        Enum.each(confirmed, fn {_key, entry} ->
          Logger.info(
            "Meth.Poller: deposit confirmed — #{entry.transfer.amount} to #{entry.transfer.to}"
          )

          try do
            state.on_deposit.(entry.transfer)
          rescue
            error -> Logger.error("Meth.Poller: on_deposit callback failed: #{inspect(error)}")
          end
        end)

        confirmed_keys = Enum.map(confirmed, fn {key, _entry} -> key end)
        pending = Map.drop(state.pending, confirmed_keys)
        %{state | pending: pending}

      {:error, _reason} ->
        state
    end
  end

  defp schedule_poll(interval) do
    Process.send_after(self(), :poll, interval)
  end
end
